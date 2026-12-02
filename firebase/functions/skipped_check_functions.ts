import { onMutationExecuted } from "firebase-functions/dataconnect";
import { warn } from "firebase-functions/logger";
import { defineSecret, defineString } from "firebase-functions/params";
import { dataConnectServiceId } from "./data_connect_config.js";
import { apiServiceAccount } from "./function_identity.js";
import { ExecutionGitHub, githubOptions } from "./executor/github.js";
import { DataConnectSkippedCheckStore } from "./skipped_check_store.js";
import { createdSkippedCheckIds, reportSkippedChecks } from "./skipped_checks.js";

const githubPrivateKey = defineSecret("GITHUB_APP_PRIVATE_KEY");
const githubAppId = defineString("GITHUB_APP_ID");
const githubApiBaseUrl = defineString("GITHUB_API_BASE_URL", { default: "https://api.github.com" });
const githubBaseUrl = defineString("GITHUB_BASE_URL", { default: "https://github.com" });

function dependencies() {
  const github = new ExecutionGitHub(
    githubOptions({
      appId: githubAppId.value(),
      privateKey: githubPrivateKey.value(),
      apiBaseUrl: githubApiBaseUrl.value(),
      baseUrl: githubBaseUrl.value(),
    }),
  );
  return {
    store: new DataConnectSkippedCheckStore(),
    report: github.skippedCheck.bind(github),
  };
}

export const reportSkippedWorkflowChecks = onMutationExecuted(
  {
    serviceAccount: apiServiceAccount,
    region: "asia-northeast1",
    memory: "256MiB",
    cpu: 1,
    concurrency: 1,
    minInstances: 0,
    timeoutSeconds: 540,
    secrets: [githubPrivateKey],
    service: dataConnectServiceId(),
    connector: "webhooks",
    operation: "CompleteWebhookTask",
    retry: false,
  },
  async (event) => {
    let stage = "principal";
    try {
      if (event.authType !== "admin") throw new Error("Unexpected mutation principal");
      stage = "payload";
      const ids = createdSkippedCheckIds(event.data.payload);
      if (!ids.length) return;
      stage = "dependencies";
      const deps = dependencies();
      stage = "report";
      await reportSkippedChecks(ids, deps, (id) =>
        warn("Skipped Check publication failed", { eventId: event.id, id }),
      );
    } catch {
      warn("Skipped Check batch could not be processed", {
        eventId: event.id,
        stage,
        adminPrincipal: event.authType === "admin",
      });
    }
  },
);
