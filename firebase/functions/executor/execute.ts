import { randomUUID } from "node:crypto";
import { bootGuest, guestBackend, guestExecutionName } from "./guest_boot.js";
import { setTimeout as delay } from "node:timers/promises";
import { PullRequestCheckoutError, type MergeReadinessDiagnostics } from "./checkout_error.js";
import {
  qrPublicationFailure,
  readPullRequestQrCodes,
  type PullRequestQrCode,
} from "./pull_request_qr.js";
import {
  checkoutScript,
  localMergeConflictExitCode,
  prQrOutputReady,
  ExecutionStopped,
  identity,
  validateJob,
  workflowScript,
  type Dispatch,
  type Job,
  type Outcome,
  type ResolvedCheckout,
} from "./model.js";
import type { ExecutionStore } from "./store.js";
import type { ExecutionBilling } from "./billing.js";
import type { ExecutionGitHub } from "./github.js";
import type { ExecutionLogs } from "./logs.js";
import type { OrchardExecutor } from "./orchard.js";
import { isDispatchEnabled, isLinuxMachine } from "../worker_machine.js";

export interface ExecutorDependencies {
  store: Pick<ExecutionStore, keyof ExecutionStore>;
  billing: Pick<ExecutionBilling, "period" | "admit" | "start" | "heartbeat" | "close">;
  verifyCard: (teamId: string, livemode: boolean) => Promise<string | null>;
  github: Pick<
    ExecutionGitHub,
    "options" | "resolveCheckout" | "checkout" | "check" | "postPullRequestQrCodes"
  >;
  orchard: Pick<OrchardExecutor, "create" | "ready" | "remove" | "exec" | "vmNames">;
  logs: (
    dispatch: Dispatch,
    lastSequence?: string,
  ) => Pick<ExecutionLogs, "start" | "finish" | "output" | "append" | "step">;
  secrets: (
    job: Job,
    checkout: ResolvedCheckout,
    signal: AbortSignal,
  ) => Promise<Record<string, string>>;
  goldenInput: (job: Job) => Promise<{ script: string; masks: string[]; resultPath: string }>;
  goldenUpload: (
    job: Job,
    dispatch: Dispatch,
    size: number,
  ) => Promise<{ script: string; masks: string[] }>;
  updateGoldens: (
    job: Job,
    dispatch: Dispatch,
    accountId: string,
    write: (stream: "stdout" | "stderr", data: Buffer) => Promise<void>,
    signal: AbortSignal,
  ) => Promise<void>;
  stopExecution: (dispatch: Dispatch) => Promise<void>;
  configuration: {
    cloudRunJob: string;
    guestApiUrl?: string;
    timeoutSeconds: number;
    livemode: boolean;
    complimentary: Set<string>;
    linuxPostpaidPilotJobId?: string;
    linuxPostpaidPilotTeamId?: string;
    linuxPilotRepositoryId?: string;
    selfHosted?: boolean;
  };
  report: (reason: string, dispatchId: string, checkout?: MergeReadinessDiagnostics) => void;
}

export async function cleanupExecution(
  id: string,
  jobId: string,
  dependencies: ExecutorDependencies,
  recovery = true,
): Promise<void> {
  const { store, orchard, billing, github } = dependencies;
  const owner = randomUUID();
  if (!(await store.acquireCleanup(id, owner))) return;
  const state = await store.read(id, jobId);
  const dispatch = state.dispatch;
  if (!dispatch || dispatch.cleanupOwner !== owner || dispatch.jobId !== jobId)
    throw new Error("Cleanup ownership lost");
  identity(dispatch);
  if (
    recovery &&
    !(dispatch.cloudRunJob === guestBackend && dispatch.executionName === guestExecutionName(id))
  )
    await dependencies.stopExecution(dispatch);
  // Card rejection precedes even the VM request. Other paths must confirm GET 404.
  if (dispatch.outcome !== "card_required" || dispatch.vmRequestedAt)
    await orchard.remove(dispatch.vmName);
  await store.vmDeleted(id, owner);
  const current =
    state.job?.latestRunId === dispatch.runId ||
    (!state.job?.latestRunId &&
      (!state.job?.workerHost || state.job.workerHost === identity(dispatch).workerHost));
  if (current && state.job?.status === "CANCELLED") dispatch.outcome = "cancelled";
  await billing.close(dispatch);
  if (
    state.job &&
    !state.job.goldenSourceHash &&
    (state.run || dispatch.checkRunId || dispatch.outcome === "card_required") &&
    (dispatch.outcome !== "blocked" || state.run?.runNumber)
  ) {
    validateJob(state.job, dispatch);
    const connection =
      state.job.pullRequestNumber &&
      !dispatch.pullRequestMergeSha &&
      (dispatch.pullRequestBaseSha || dispatch.outcome === "card_required")
        ? (
            await store.context(
              state.job.teamId!,
              state.job.installationId!,
              github.options.appId,
              github.options.apiBaseUrl,
              state.job.repositoryId,
            )
          ).connection
        : undefined;
    const checkRunId = await github.check(
      state.job,
      dispatch,
      dispatch.outcome as Outcome,
      connection ? { accountId: connection.accountId } : undefined,
    );
    if (checkRunId || dispatch.checkRunId) await store.check(id, checkRunId, dispatch.checkRunId);
  }
  await store.complete(id, jobId, owner);
}

/** Claim one reservation. Guest launches hand off after boot; legacy Jobs run to completion. */
export async function executeBuild(
  input: { dispatchId: string; jobId: string; executionName: string },
  dependencies: ExecutorDependencies,
  shutdown?: AbortSignal,
): Promise<void> {
  const { store, billing, github, orchard, configuration } = dependencies;
  const initial = await store.read(input.dispatchId, input.jobId);
  if (!initial.dispatch || initial.dispatch.finishedAt || initial.dispatch.executorId) return;
  // Older reservations expire unclaimed and are replaced with team identity.
  if (!initial.dispatch.teamId) return;
  const guest = initial.dispatch.cloudRunJob === guestBackend;
  if (
    initial.dispatch.jobId !== input.jobId ||
    (guest
      ? input.executionName !== guestExecutionName(input.dispatchId) || !configuration.guestApiUrl
      : initial.dispatch.cloudRunJob !== configuration.cloudRunJob ||
        !input.executionName.startsWith(`${configuration.cloudRunJob}/executions/`))
  )
    throw new Error("Execution does not match reservation");
  if (!initial.job || initial.job.status !== "QUEUED") return;
  const executorId = randomUUID();
  // Even a lost successful claim response exits. Recovery owns that attempt;
  // it must never be resumed by a second process with a different executor ID.
  if (
    !(await store.claim(
      input.dispatchId,
      executorId,
      input.executionName,
      configuration.timeoutSeconds,
    ))
  )
    return;
  const state = await store.read(input.dispatchId, input.jobId);
  const dispatch = state.dispatch!;
  const job = state.job!;
  if (dispatch.executorId !== executorId) throw new Error("Execution claim lost");
  const controller = new AbortController();
  const signal = controller.signal;
  const stopHeartbeat = new AbortController();
  const shutdownListener = () => controller.abort(new ExecutionStopped("cancelled"));
  shutdown?.addEventListener("abort", shutdownListener, { once: true });
  if (shutdown?.aborted) shutdownListener();
  const timeout = setTimeout(
    () => controller.abort(new ExecutionStopped("timed_out")),
    Math.max(0, Date.parse(dispatch.deadlineAt!) - Date.now()),
  );
  let billingStarted = false;
  const heartbeat = (async () => {
    while (!stopHeartbeat.signal.aborted) {
      try {
        await delay(15000, undefined, { signal: stopHeartbeat.signal });
        const current = await store.read(dispatch.id, dispatch.jobId);
        if (current.job?.status === "CANCELLED") throw new ExecutionStopped("cancelled");
        if (!(await store.heartbeat(dispatch.id, executorId)))
          throw new ExecutionStopped("failure");
        if (billingStarted) await billing.heartbeat(dispatch);
      } catch (error) {
        if (!stopHeartbeat.signal.aborted)
          controller.abort(
            error instanceof ExecutionStopped ? error : new ExecutionStopped("failure"),
          );
        return;
      }
    }
  })();
  let outcome: Outcome = "failure";
  let failureSummary: string | null = null;
  try {
    signal.throwIfAborted();
    validateJob(job, dispatch);
    const linuxPilot = isLinuxMachine(dispatch.runsOn);
    if (linuxPilot && !configuration.selfHosted && !configuration.complimentary.has(job.teamId!)) {
      const approvedFirstRun =
        configuration.linuxPostpaidPilotJobId === job.id &&
        job.retryCount === 0 &&
        job.runCount === "0";
      const approvedTeamRepository =
        job.teamId === configuration.linuxPostpaidPilotTeamId &&
        isDispatchEnabled(job, configuration.linuxPilotRepositoryId ?? "");
      if (!approvedFirstRun && !approvedTeamRepository)
        throw new Error("Linux pilot job is not authorized");
    }
    const context = await store.context(
      job.teamId!,
      job.installationId!,
      github.options.appId,
      github.options.apiBaseUrl,
      job.repositoryId,
    );
    if (!context.team || !context.connection) throw new Error("GitHub connection is not active");
    // Guard existing/queued/rerun jobs as well as newly planned ones. A failed
    // check is terminal (not the billing "blocked" outcome, which requeues).
    const checkoutPlan = job.goldenSourceHash
      ? undefined
      : await github.resolveCheckout(job, context.connection.accountId, signal);
    signal.throwIfAborted();
    if (checkoutPlan?.checkoutSha === null)
      dependencies.report(
        "pull_request_checkout_local_merge_selected",
        dispatch.id,
        checkoutPlan.fallback,
      );
    if (configuration.selfHosted) {
      if (context.customer || context.stripe) {
        throw new Error("Self-hosted execution requires a deployment without Stripe accounts");
      }
    } else {
      const period = await billing.period(
        context,
        job.teamId!,
        configuration.livemode,
        configuration.complimentary,
        dependencies.verifyCard,
      );
      signal.throwIfAborted();
      await billing.admit(dispatch, period);
    }
    const runNumber = await store.configure(
      dispatch,
      executorId,
      configuration.selfHosted,
      checkoutPlan,
    );
    if (!configuration.selfHosted) {
      await billing.start(dispatch);
      billingStarted = true;
    }
    if (checkoutPlan) {
      const checkRunId = await github.check(job, dispatch, undefined, {
        accountId: context.connection.accountId,
        checkout: checkoutPlan,
        signal,
      });
      if (checkRunId || dispatch.checkRunId)
        await store.check(dispatch.id, checkRunId, dispatch.checkRunId);
    }
    const logs = dependencies.logs(dispatch);
    const step = async (id: string, order: number, work: () => Promise<void>) => {
      signal.throwIfAborted();
      const started = Date.now();
      await logs.start(id, id, order);
      try {
        await work();
        signal.throwIfAborted();
        await logs.finish(id, "SUCCESS", Date.now() - started);
      } catch (error) {
        const stopped =
          signal.aborted && signal.reason instanceof ExecutionStopped ? signal.reason : error;
        const status =
          stopped instanceof ExecutionStopped ? stopped.outcome.toUpperCase() : "FAILURE";
        await logs.finish(id, status, Date.now() - started);
        throw error;
      }
    };
    await step("prepare_vm", 0, async () => {
      await store.vmRequested(dispatch.id, executorId);
      signal.throwIfAborted();
      await orchard.create(dispatch, signal);
      await orchard.ready(dispatch.vmName, signal);
    });
    if (guest) {
      await bootGuest(
        dependencies,
        dispatch,
        job,
        checkoutPlan,
        context.connection.accountId,
        signal,
      );
      return;
    }
    if (checkoutPlan) {
      let resolvedCheckout = checkoutPlan;
      await step("checkout", 1, async () => {
        const checkout = await github.checkout(job, context.connection!.accountId);
        const output = logs.output("checkout", [
          checkout.token,
          Buffer.from(`x-access-token:${checkout.token}`).toString("base64"),
        ]);
        let checkoutOutput = "";
        try {
          signal.throwIfAborted();
          const code = await orchard.exec(
            dispatch.vmName,
            checkoutScript(
              resolvedCheckout.checkoutSha === null
                ? resolvedCheckout.headSha
                : resolvedCheckout.checkoutSha,
              checkout.cloneUrl,
              checkout.token,
              resolvedCheckout.checkoutSha === null ? resolvedCheckout.baseSha : undefined,
              dispatch.runsOn,
            ),
            async (stream, data) => {
              if (stream === "stdout")
                checkoutOutput = (checkoutOutput + data.toString()).slice(-256);
              await output.write(stream, data);
            },
            signal,
          );
          if (resolvedCheckout.checkoutSha === null && code === localMergeConflictExitCode)
            throw new PullRequestCheckoutError("conflicts");
          if (code !== 0) throw new ExecutionStopped("failure");
          if (resolvedCheckout.checkoutSha === null) {
            const checkoutSha = checkoutOutput.trim().split(/\r?\n/).at(-1) ?? "";
            if (!/^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(checkoutSha))
              throw new Error("Local merge did not return a checkout SHA");
            const { fallback, ...context } = resolvedCheckout;
            resolvedCheckout = { ...context, checkoutSha };
            dependencies.report("pull_request_checkout_local_merge_completed", dispatch.id, {
              ...fallback,
              checkoutSha,
            });
          }
        } finally {
          try {
            await output.flush();
          } finally {
            await checkout.revoke();
          }
        }
      });
      let qrCodes: PullRequestQrCode[] = [];
      await step("run_workflow", 2, async () => {
        if (resolvedCheckout.checkoutSha === null) throw new Error("Unresolved PR merge checkout");
        const secrets = await dependencies.secrets(job, resolvedCheckout, signal);
        signal.throwIfAborted();
        const output = logs.output("run_workflow", Object.values(secrets));
        try {
          const code = await orchard.exec(
            dispatch.vmName,
            workflowScript(job, dispatch, runNumber, secrets, resolvedCheckout),
            output.write,
            signal,
          );
          if (job.pullRequestNumber && code === prQrOutputReady) {
            qrCodes = await readPullRequestQrCodes(orchard, dispatch.vmName, signal);
            if (!qrCodes.length) throw new Error("Pull request QR output is missing");
          } else if (code !== 0) {
            throw new ExecutionStopped("failure");
          }
        } finally {
          await output.flush();
        }
      });
      if (qrCodes.length) {
        await step("publish_pr_qr", 3, async () => {
          try {
            await github.postPullRequestQrCodes(
              job,
              context.connection!.accountId,
              runNumber,
              qrCodes,
              signal,
              (key, work) => store.withPullRequestCommentLease(key, signal, work),
            );
          } catch (error) {
            failureSummary = qrPublicationFailure;
            throw error;
          }
        });
      }
    } else {
      await step("update_goldens", 1, async () => {
        const output = logs.output("update_goldens", []);
        try {
          await dependencies.updateGoldens(
            job,
            dispatch,
            context.connection!.accountId,
            output.write,
            signal,
          );
        } finally {
          await output.flush();
        }
      });
    }
    outcome = "success";
  } catch (error) {
    const stopped = signal.aborted ? signal.reason : error;
    outcome = stopped instanceof ExecutionStopped ? stopped.outcome : "failure";
    if (stopped instanceof PullRequestCheckoutError) {
      failureSummary = stopped.message;
      dependencies.report(
        `pull_request_checkout_${stopped.reason}`,
        dispatch.id,
        stopped.diagnostics,
      );
    }
    dependencies.report(`execution_${outcome}`, dispatch.id);
  } finally {
    stopHeartbeat.abort();
    await heartbeat;
    clearTimeout(timeout);
    shutdown?.removeEventListener("abort", shutdownListener);
  }
  if (signal.aborted && signal.reason instanceof ExecutionStopped) outcome = signal.reason.outcome;
  if (
    await store.result(
      dispatch.id,
      executorId,
      outcome,
      outcome === "failure" ? failureSummary : null,
    )
  )
    await cleanupExecution(dispatch.id, dispatch.jobId, dependencies, false);
}

export async function recoverExecutions(
  dependencies: ExecutorDependencies,
  budgetMs = 40000,
): Promise<void> {
  const started = Date.now();
  // A timed-out POST can be committed by the controller after cleanup saw 404.
  // Only closed attempts with matching stable VM names are eligible here.
  try {
    const names = (await dependencies.orchard.vmNames()).filter((name) =>
      /^openci-[a-f0-9-]{36}$/.test(name),
    );
    const orphanBudget = Math.min(30000, budgetMs / 3);
    for (
      let offset = 0;
      offset < names.length && Date.now() - started < orphanBudget;
      offset += 100
    ) {
      for (const stale of await dependencies.store.finishedForVms(
        names.slice(offset, offset + 100),
      )) {
        if (Date.now() - started >= orphanBudget) break;
        try {
          await dependencies.orchard.remove(stale.vmName);
        } catch {
          dependencies.report("orphan_vm_cleanup_pending", stale.id);
        }
      }
    }
  } catch {
    dependencies.report("orphan_vm_scan_failed", "");
  }
  for (const dispatch of await dependencies.store.recoverable()) {
    if (Date.now() - started > budgetMs) break;
    try {
      await cleanupExecution(dispatch.id, dispatch.jobId, dependencies);
    } catch {
      dependencies.report("execution_cleanup_pending", dispatch.id);
    }
  }
}
