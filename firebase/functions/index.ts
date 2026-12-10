import { initializeApp } from "firebase-admin/app";
import { getDataConnect } from "firebase-admin/data-connect";
import { error } from "firebase-functions/logger";
import { defineSecret, defineString } from "firebase-functions/params";
import { onMutationExecuted } from "firebase-functions/dataconnect";
import { onRequest } from "firebase-functions/v2/https";
import { connectorConfig } from "@openci/webhooks-admin";
import { receiveGitHubWebhook } from "./github_webhook.js";
import { enqueueWebhook } from "./webhook_queue.js";
import { invokeProcessWebhookTask, requestedWebhookTaskId } from "./build_job_planning.js";
import { apiServiceAccount } from "./function_identity.js";
import { configuredConnector, dataConnectServiceId } from "./data_connect_config.js";

initializeApp();
export { goldenUpdates } from "./golden_updates.js";
const githubWebhookSecret = defineSecret("GITHUB_WEBHOOK_SECRET");
const processWebhookTaskUrl = defineString("PROCESS_WEBHOOK_TASK_URL");

export {
  queueBuildJobs,
  queueBuildDispatchOnCompletion,
  queueCancelledBuildJob,
  queueRetriedBuildJob,
  dispatchBuildJob,
} from "./build_dispatch_functions.js";
export { startBuildGuest, buildGuestEvent } from "./build_guest_functions.js";
export { getPatrolRecordingUploadUrl } from "./patrol_recording_upload_function.js";
export { recoverBuildExecutions } from "./build_recovery_functions.js";
export { reportPullRequestBuildResult } from "./pull_request_result_function.js";
export { reportSkippedWorkflowChecks } from "./skipped_check_functions.js";
export { expireBuildLogs } from "./log_retention_functions.js";
export { notifyAuthUserCreated } from "./auth_signup_functions.js";
export { requireGoogleSignup } from "./auth_signup_policy.js";

export const githubWebhookFsc = onRequest(
  {
    serviceAccount: apiServiceAccount,
    region: "asia-northeast1",
    invoker: "public",
    memory: "256MiB",
    cpu: 1,
    // Restacking emits a burst of independent deliveries. Persist them without
    // requiring a new cold instance for every request; build capacity is separate.
    concurrency: 20,
    minInstances: 0,
    timeoutSeconds: 60,
    secrets: [githubWebhookSecret],
  },
  async (request, response) => {
    const status = await receiveGitHubWebhook(request, {
      secret: githubWebhookSecret.value(),
      enqueue: (delivery) =>
        enqueueWebhook(getDataConnect(configuredConnector(connectorConfig)), delivery),
      reportError: (context) => error("GitHub webhook could not be persisted", context),
    });
    response.sendStatus(status);
  },
);

export const createBuildJobs = onMutationExecuted(
  {
    serviceAccount: apiServiceAccount,
    region: "asia-northeast1",
    service: dataConnectServiceId(),
    connector: "webhooks",
    operation: "RequestWebhookTaskPlanning",
    memory: "256MiB",
    cpu: 1,
    concurrency: 1,
    minInstances: 0,
    timeoutSeconds: 540,
    retry: true,
  },
  async (event) => {
    let taskId: string | null = null;
    try {
      if (event.authType !== "admin") throw new Error("Unexpected webhook task principal");
      taskId = requestedWebhookTaskId(event.data.payload);
      if (!taskId) return;
      await invokeProcessWebhookTask(processWebhookTaskUrl.value(), taskId);
    } catch {
      // SDK and HTTP errors can include tokens, private source and variables.
      error("Build job planning failed", { taskId, eventId: event.id });
      throw new Error("Build job planning failed; retry required");
    }
  },
);

export { teamSecrets, cleanSecretVersions } from "./secret_functions.js";
export { teamManagement } from "./team_functions.js";
export {
  teamBilling,
  ciCardEligibility,
  stripeWebhook,
  cleanDeletedTeamCredentials,
} from "./billing_functions.js";
export {
  githubConnection,
  githubConnectionCallback,
  cleanGitHubConnectionCredentials,
} from "./github_connection_functions.js";
