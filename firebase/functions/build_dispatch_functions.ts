import { randomUUID } from "node:crypto";
import { getFunctions } from "firebase-admin/functions";
import { onMutationExecuted } from "firebase-functions/dataconnect";
import { error, info } from "firebase-functions/logger";
import { defineInt, defineSecret, defineString } from "firebase-functions/params";
import { onTaskDispatched } from "firebase-functions/v2/tasks";
import { orchardTailnetTransport } from "./orchard_tailnet.js";
import {
  createdBuildJobIds,
  dispatchBuildJob as executeDispatch,
  dispatchTaskId,
  dispatchCompletionTaskId,
  dispatchRetryTaskId,
  dispatchContinuationTaskId,
  dispatchFailureReason,
  DispatchRetry,
  type BuildDispatch,
  validJobId,
} from "./build_dispatch.js";
import { DataConnectDispatchStore, getDispatchDataConnect } from "./dispatch_store.js";
import { OrchardCapacityClient } from "./orchard_capacity.js";
import { launchCloudRunJob } from "./cloud_run_job.js";
import { guestBackend } from "./executor/guest_boot.js";
import { orchardNetworkOptions } from "./orchard_network.js";
import { dispatchServiceAccount } from "./function_identity.js";
import { dataConnectServiceId } from "./data_connect_config.js";
import { queuedChecks } from "./queued_checks.js";
import { isWorkerMachine } from "./worker_machine.js";
import { BuildQueueEnqueueError, buildQueueFailureReason } from "./build_queue_error.js";

const orchardUrl = defineString("ORCHARD_API_URL");
const orchardAccount = defineString("ORCHARD_SERVICE_ACCOUNT_NAME");
const orchardToken = defineSecret("ORCHARD_SERVICE_ACCOUNT_TOKEN");
const githubPrivateKey = defineSecret("GITHUB_APP_PRIVATE_KEY");
const orchardCa = defineString("ORCHARD_CA_CERT", { default: "" });
const vmCpu = defineInt("ORCHARD_VM_CPU", { default: 4 });
const vmMemory = defineInt("ORCHARD_VM_MEMORY_MIB", { default: 4096 });
const vmImage = defineString("BASE_VM_NAME", { default: "base-macos" });

async function launchExecutor(dispatch: BuildDispatch): Promise<string> {
  if (dispatch.cloudRunJob !== guestBackend) return launchCloudRunJob(dispatch);
  const taskId = "guest-" + dispatch.id;
  try {
    await getFunctions()
      .taskQueue("locations/asia-northeast1/functions/startBuildGuest")
      .enqueue(
        { jobId: dispatch.jobId, dispatchId: dispatch.id },
        { id: taskId, dispatchDeadlineSeconds: 540 },
      );
  } catch (failure) {
    if (
      !failure ||
      typeof failure !== "object" ||
      !("code" in failure) ||
      failure.code !== "functions/task-already-exists"
    )
      throw failure;
  }
  return taskId;
}

export async function enqueue(
  notification: { jobId: string } | { dispatch: true },
  taskId: string,
  scheduleTime?: Date,
): Promise<void> {
  try {
    await getFunctions()
      .taskQueue("locations/asia-northeast1/functions/dispatchBuildJob")
      .enqueue(notification, { id: taskId, scheduleTime, dispatchDeadlineSeconds: 120 });
  } catch (failure) {
    if (
      failure &&
      typeof failure === "object" &&
      "code" in failure &&
      failure.code === "functions/task-already-exists"
    )
      return;
    throw new BuildQueueEnqueueError(failure);
  }
}

export const queueBuildJobs = onMutationExecuted(
  {
    serviceAccount: dispatchServiceAccount,
    region: "asia-northeast1",
    service: dataConnectServiceId(),
    connector: "webhooks",
    operation: "CompleteWebhookTask",
    memory: "256MiB",
    cpu: 1,
    concurrency: 1,
    minInstances: 0,
    timeoutSeconds: 540,
    secrets: [githubPrivateKey],
    retry: true,
  },
  async (event) => {
    let stage = "principal";
    let jobId: string | undefined;
    try {
      if (event.authType !== "admin") throw new Error("Unexpected mutation principal");
      stage = "payload";
      for (const id of createdBuildJobIds(event.data.payload)) {
        jobId = id;
        stage = "queued_check_sync";
        let checkDeferred = false;
        try {
          await queuedChecks(getDispatchDataConnect()).sync(id);
        } catch (failure) {
          if (!(failure instanceof DispatchRetry) || failure.reason !== "check_publication_busy")
            throw failure;
          checkDeferred = true;
        }
        stage = "dispatch_enqueue";
        await enqueue({ jobId: id }, dispatchTaskId(id));
        if (checkDeferred)
          info("Queued Check publication deferred", {
            eventId: event.id,
            jobId: id,
            reason: "check_publication_busy",
          });
      }
      jobId = undefined;
      stage = "cancellation_payload";
      const { data, variables, errors } = event.data.payload;
      // Older deployed connectors have no cancellation result. Redelivery of a
      // successful cancellation pages the durable source again with stable IDs.
      if (!errors?.length && data && typeof data === "object" && "cancelled" in data) {
        if (!Number.isSafeInteger(data.cancelled) || Number(data.cancelled) < 0)
          throw new Error("Invalid cancellation count");
        if (Number(data.cancelled) > 0) {
          if (
            !variables ||
            typeof variables !== "object" ||
            !("id" in variables) ||
            !validJobId(variables.id)
          )
            throw new Error("Invalid cancellation source");
          const taskId = variables.id;
          stage = "cancellation_lookup";
          const store = new DataConnectDispatchStore(getDispatchDataConnect());
          let afterId = "";
          for (;;) {
            jobId = undefined;
            stage = "cancellation_lookup";
            const jobs = await store.superseded(taskId, afterId);
            for (const job of jobs) {
              jobId = job.id;
              stage = "cancellation_enqueue";
              await enqueue({ jobId: job.id }, dispatchTaskId(job.id, `superseded-${taskId}`));
            }
            if (jobs.length < 100) break;
            afterId = jobs.at(-1)!.id;
          }
        }
      }
    } catch (failure) {
      error("Build dispatch enqueue failed", {
        eventId: event.id,
        jobId,
        stage,
        reason: buildQueueFailureReason(failure),
      });
      throw new Error("Build dispatch enqueue failed; retry required");
    }
  },
);

export const queueBuildDispatchOnCompletion = onMutationExecuted(
  {
    serviceAccount: dispatchServiceAccount,
    region: "asia-northeast1",
    service: dataConnectServiceId(),
    connector: "dispatch",
    operation: "CompleteBuildExecution",
    memory: "256MiB",
    cpu: 1,
    concurrency: 1,
    minInstances: 0,
    timeoutSeconds: 60,
    retry: true,
  },
  async (event) => {
    try {
      if (event.authType !== "admin") throw new Error("Unexpected mutation principal");
      const { data, variables, errors } = event.data.payload;
      if (errors?.length) return;
      if (
        !data ||
        typeof data !== "object" ||
        !("buildJobDispatch_updateMany" in data) ||
        data.buildJobDispatch_updateMany !== 1 ||
        !variables ||
        typeof variables !== "object" ||
        !("jobId" in variables) ||
        !validJobId(variables.jobId) ||
        !("id" in variables) ||
        !validJobId(variables.id)
      )
        throw new Error("Invalid completed build execution");
      // The original recovery task may still be scheduled at the startup
      // deadline. Completion needs its own task ID to wake the queue now.
      await enqueue(
        { jobId: variables.jobId },
        dispatchCompletionTaskId(variables.jobId, variables.id),
      );
    } catch {
      error("Build completion dispatch enqueue failed", { eventId: event.id });
      throw new Error("Build completion dispatch enqueue failed; retry required");
    }
  },
);

const buildMutationOptions = {
  serviceAccount: dispatchServiceAccount,
  region: "asia-northeast1",
  service: dataConnectServiceId(),
  connector: "builds",
  memory: "256MiB",
  cpu: 1,
  concurrency: 1,
  minInstances: 0,
  timeoutSeconds: 60,
  retry: true,
} as const;

function buildMutationJob(data: object) {
  if (
    !("result" in data) ||
    !data.result ||
    typeof data.result !== "object" ||
    !("job" in data.result) ||
    !data.result.job ||
    typeof data.result.job !== "object"
  )
    throw new Error("Missing build mutation result");
  const job = data.result.job;
  if (
    !("id" in job) ||
    !validJobId(job.id) ||
    !("status" in job) ||
    !("retryCount" in job) ||
    typeof job.retryCount !== "number" ||
    !Number.isSafeInteger(job.retryCount) ||
    job.retryCount < 0
  )
    throw new Error("Invalid build attempt");
  return {
    id: job.id,
    status: job.status,
    retryCount: job.retryCount,
    cancellationSyncPending:
      "cancellationSyncPending" in job ? job.cancellationSyncPending : undefined,
  };
}

export const queueCancelledBuildJob = onMutationExecuted(
  { ...buildMutationOptions, operation: "CancelBuildJob" },
  async (event) => {
    try {
      if (event.authType !== "app_user" && event.authType !== "admin")
        throw new Error("Unexpected cancellation principal");
      const { data, errors } = event.data.payload;
      if (errors?.length) return;
      if (
        !data ||
        typeof data !== "object" ||
        !("cancelled" in data) ||
        (data.cancelled !== 0 && data.cancelled !== 1)
      )
        throw new Error("Missing cancellation result");
      const job = buildMutationJob(data);
      if (
        job.status !== "CANCELLED" ||
        typeof job.cancellationSyncPending !== "boolean" ||
        (!job.cancellationSyncPending && data.cancelled === 1)
      )
        throw new Error("Invalid cancelled job");
      if (!job.cancellationSyncPending) return;
      // Replays can recover a pending cancellation and share one task per attempt.
      await enqueue({ jobId: job.id }, dispatchTaskId(job.id, `manual-cancel-${job.retryCount}`));
    } catch (failure) {
      error("Build cancellation enqueue failed", {
        eventId: event.id,
        reason: buildQueueFailureReason(failure),
      });
      throw new Error("Build cancellation enqueue failed; retry required");
    }
  },
);

export const queueRetriedBuildJob = onMutationExecuted(
  { ...buildMutationOptions, operation: "RetryBuildJob" },
  async (event) => {
    try {
      if (event.authType !== "app_user" && event.authType !== "admin")
        throw new Error("Unexpected retry principal");
      const { data, errors } = event.data.payload;
      if (errors?.length) return;
      if (!data || typeof data !== "object" || !("retried" in data) || data.retried !== 1)
        throw new Error("Invalid retried build job");
      const job = buildMutationJob(data);
      if (job.status !== "QUEUED" || job.retryCount < 1) throw new Error("Invalid retry identity");
      // Each accepted retry has its own task; redelivery reuses that identity.
      // The dispatcher publishes its queued Check before reserving execution.
      await enqueue({ jobId: job.id }, dispatchRetryTaskId(job.id, job.retryCount));
    } catch (failure) {
      error("Build retry enqueue failed", {
        eventId: event.id,
        reason: buildQueueFailureReason(failure),
      });
      throw new Error("Build retry enqueue failed; retry required");
    }
  },
);

export const dispatchBuildJob = onTaskDispatched<unknown>(
  {
    ...orchardNetworkOptions,
    serviceAccount: dispatchServiceAccount,
    region: "asia-northeast1",
    // Keep the scoped IAM bindings from deployment. Setting "private" here
    // makes Firebase CLI clear both Run invokers and Cloud Tasks enqueuers.
    memory: "256MiB",
    cpu: 1,
    concurrency: 1,
    minInstances: 0,
    timeoutSeconds: 60,
    secrets: [orchardToken, githubPrivateKey],
    retryConfig: {
      maxAttempts: -1,
      maxRetrySeconds: 0,
      minBackoffSeconds: 30,
      maxBackoffSeconds: 60,
      maxDoublings: 1,
    },
    rateLimits: { maxConcurrentDispatches: 5, maxDispatchesPerSecond: 5 },
  },
  async (request) => {
    const input = request.data;
    if (!input || typeof input !== "object" || Object.keys(input).length !== 1) {
      error("Invalid build dispatch task");
      return;
    }
    const jobId = "jobId" in input && validJobId(input.jobId) ? input.jobId : undefined;
    const sharedNotification = "dispatch" in input && input.dispatch === true;
    if (!jobId && !sharedNotification) {
      error("Invalid build dispatch task");
      return;
    }
    try {
      const continuationId = dispatchContinuationTaskId(request.id);
      const dc = getDispatchDataConnect();
      const store = new DataConnectDispatchStore(dc);
      let awaitingJobId: string | undefined;
      if (jobId) {
        const { job } = await store.read(jobId);
        if (job?.status === "CANCELLED") await store.cancelUnstarted(jobId);
        if (job?.status === "QUEUED" && isWorkerMachine(job.runsOn)) awaitingJobId = jobId;
        // Also handles legacy per-job retries already queued before deployment.
        try {
          await queuedChecks(dc).sync(jobId);
          if (job?.cancellationSyncPending)
            await store.acknowledgeCancellation(jobId, job.retryCount);
        } catch (failure) {
          if (!(failure instanceof DispatchRetry) || failure.reason !== "check_publication_busy")
            throw failure;
          // Keep a job-specific successor: cancellation can need Check cleanup
          // even when there are no queued jobs for the shared capacity retry.
          await enqueue(
            { jobId },
            dispatchContinuationTaskId(request.id, jobId),
            new Date(Date.now() + 60_000),
          );
          info("Build dispatch deferred", { jobId, reason: failure.reason });
          return;
        }
      } else {
        // Continue even if already consumed: this delivery may be recovering a
        // crash after clearing the reservation but before creating its successor.
        await store.consumeRetry(request.id);
      }
      const orchard = new OrchardCapacityClient({
        url: orchardUrl.value(),
        connect: orchardTailnetTransport(orchardUrl.value(), "dispatch", process.env),
        account: orchardAccount.value(),
        token: orchardToken.value(),
        ca: orchardCa.value(),
        allowLocalHttp:
          process.env.FUNCTIONS_EMULATOR === "true" &&
          (process.env.GCLOUD_PROJECT ?? "").startsWith("demo-"),
      });
      let launched = false;
      let deferred: DispatchRetry | undefined;
      try {
        launched = await executeDispatch({
          store,
          snapshot: () => orchard.snapshot(),
          configuration: {
            cpu: vmCpu.value(),
            memoryMiB: vmMemory.value(),
            image: vmImage.value(),
            cloudRunJob: guestBackend,
          },
          syncQueuedCheck: (selectedJobId) => queuedChecks(dc).sync(selectedJobId),
          enqueueRecovery: (dispatch) =>
            enqueue(
              { jobId: dispatch.jobId },
              dispatchTaskId(dispatch.jobId, dispatch.id),
              new Date(Date.parse(dispatch.startDeadline) + 1000),
            ),
          launch: launchExecutor,
        });
      } catch (failure) {
        if (!(failure instanceof DispatchRetry)) throw failure;
        deferred = failure;
      }

      const { queuedJob, changedJob } = await store.pendingWork();
      if (changedJob) {
        if (changedJob.status === "CANCELLED") {
          await enqueue(
            { jobId: changedJob.id },
            dispatchContinuationTaskId(request.id, changedJob.id),
          );
        }
        await store.completeRetryJob(changedJob.id);
      }
      if (launched || changedJob) {
        // Fill other free slots and drain status changes without waiting a minute.
        await enqueue({ dispatch: true }, continuationId);
      }
      if (deferred || queuedJob || awaitingJobId) {
        try {
          // Register a queued source even if it just left the queue. Cancellation
          // can race its check sync; the shared retry must inherit that notification.
          const retry = await store.reserveRetry(`capacity-${randomUUID()}`, awaitingJobId);
          await enqueue({ dispatch: true }, retry.taskId, retry.scheduleTime);
        } catch {
          throw new Error("Build dispatch retry could not be queued");
        }
      }
      if (deferred) info("Build dispatch deferred", { jobId, reason: deferred.reason });
    } catch (failure) {
      // Never include SDK/HTTP exception objects: they can contain credentials.
      error("Build dispatch failed", { jobId, reason: dispatchFailureReason(failure) });
      throw new Error("Build dispatch failed; retry required");
    }
  },
);
