import { error, warn } from "firebase-functions/logger";
import { defineSecret, defineString } from "firebase-functions/params";
import { onRequest } from "firebase-functions/v2/https";
import { onTaskDispatched } from "firebase-functions/v2/tasks";
import { validJobId } from "./build_dispatch.js";
import { executeBuild } from "./executor/execute.js";
import { guestExecutionName, guestUuid } from "./executor/guest_boot.js";
import { guestEvent } from "./executor/guest_events.js";
import { openRecording, recordingBucket } from "./executor/patrol_recordings.js";
import { runtime } from "./executor/runtime.js";
import { orchardNetworkOptions } from "./orchard_network.js";

const options = {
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
function dependencies() {
  return runtime(process.env, (reason, dispatchId, checkout) =>
    warn("Build guest execution", { reason, dispatchId, checkout }),
  );
}

export const startBuildGuest = onTaskDispatched(
  {
    ...options,
    timeoutSeconds: 540,
    concurrency: 1,
    retryConfig: { maxAttempts: 4, minBackoffSeconds: 5, maxBackoffSeconds: 30 },
  },
  async ({ data }) => {
    if (!data || !validJobId(data.jobId) || !guestUuid(data.dispatchId)) return;
    try {
      await executeBuild(
        {
          jobId: data.jobId,
          dispatchId: data.dispatchId,
          executionName: guestExecutionName(data.dispatchId),
        },
        dependencies(),
      );
    } catch {
      throw new Error("Guest preparation failed");
    }
  },
);

export const buildGuestEvent = onRequest(
  {
    ...options,
    invoker: "public",
    timeoutSeconds: 120,
    concurrency: 8,
  },
  async (request, response) => {
    response.set("Cache-Control", "no-store");
    if (request.method !== "POST" || !request.is("application/json")) {
      response.sendStatus(request.method === "POST" ? 415 : 405);
      return;
    }
    if (request.rawBody.length > 256 * 1024) {
      response.sendStatus(413);
      return;
    }
    try {
      const input =
        request.query.event === "comment"
          ? {
              event: "comment",
              dispatchId: request.query.dispatchId,
              jobId: request.query.jobId,
              body: request.body?.body,
              updateExisting: request.body?.updateExisting,
            }
          : request.body;
      const reply = await guestEvent(input, request.get("authorization"), dependencies());
      if (reply.body !== undefined) response.status(reply.status).json(reply.body);
      else response.status(reply.status).end();
    } catch {
      // Never log request bodies, headers, credentials, scripts or SDK errors.
      error("Build guest event could not be persisted");
      response.status(503).end();
    }
  },
);

export const playPatrolRecording = onRequest(
  {
    region: options.region,
    serviceAccount: options.serviceAccount,
    invoker: "public",
    timeoutSeconds: 30,
  },
  async (request, response) => {
    response.set("Cache-Control", "private, no-store");
    response.set("Referrer-Policy", "no-referrer");
    if (request.method !== "GET" && request.method !== "HEAD") {
      response.set("Allow", "GET, HEAD").sendStatus(405);
      return;
    }
    try {
      const project = process.env.GCLOUD_PROJECT ?? process.env.GOOGLE_CLOUD_PROJECT;
      if (!project) throw new Error("Missing project");
      const url = await openRecording(
        recordingBucket(project),
        request.query.file,
        request.query.id,
      );
      if (!url) response.sendStatus(404);
      else if (request.method === "HEAD") response.type("video/mp4").end();
      else response.redirect(302, url);
    } catch {
      error("Patrol recording playback temporarily unavailable");
      response.sendStatus(503);
    }
  },
);
