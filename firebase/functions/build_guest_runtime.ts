import { warn } from "firebase-functions/logger";
import { defineSecret, defineString } from "firebase-functions/params";
import { runtime } from "./executor/runtime.js";
import { orchardNetworkOptions } from "./orchard_network.js";

export const guestOptions = {
  ...orchardNetworkOptions,
  region: "asia-northeast1",
  serviceAccount: defineString("OPENCI_EXECUTOR_SERVICE_ACCOUNT", {
    default: "openci-executor@openci-b1b91.iam.gserviceaccount.com",
  }),
  memory: "256MiB" as const,
  cpu: 1,
  minInstances: 0,
  secrets: [defineSecret("ORCHARD_SERVICE_ACCOUNT_TOKEN"), defineSecret("GITHUB_APP_PRIVATE_KEY")],
};

export function guestDependencies() {
  return runtime(process.env, (reason, dispatchId, checkout) =>
    warn("Build guest execution", { reason, dispatchId, checkout }),
  );
}
