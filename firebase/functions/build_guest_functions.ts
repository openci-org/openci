import { error } from "firebase-functions/logger";
import { defineSecret } from "firebase-functions/params";
import { onRequest } from "firebase-functions/v2/https";
import { onTaskDispatched } from "firebase-functions/v2/tasks";
import { validJobId } from "./build_dispatch.js";
import { guestDependencies, guestOptions } from "./build_guest_runtime.js";
import { executeBuild } from "./executor/execute.js";
import { guestExecutionName, guestUuid } from "./executor/guest_boot.js";
import { guestEvent } from "./executor/guest_events.js";

export const startBuildGuest = onTaskDispatched(
  {
    ...guestOptions,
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
        guestDependencies(),
      );
    } catch {
      throw new Error("Guest preparation failed");
    }
  },
);

export const buildGuestEvent = onRequest(
  {
    ...guestOptions,
    secrets: [
      ...guestOptions.secrets,
      ...(process.env.OPENCI_CACHE_ENABLED === "true"
        ? [defineSecret("OPENCI_CACHE_R2_CREDENTIALS")]
        : []),
    ],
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
      const { event, dispatchId, jobId, scope } = request.query;
      let input: unknown = request.body;
      if (event === "cache") {
        input = { event, dispatchId, jobId, scope, request: request.body };
      } else if (event === "comment") {
        input = {
          event,
          dispatchId,
          jobId,
          body: request.body?.body,
          updateExisting: request.body?.updateExisting,
        };
      }
      const reply = await guestEvent(input, request.get("authorization"), guestDependencies());
      if (reply.body !== undefined) response.status(reply.status).json(reply.body);
      else response.status(reply.status).end();
    } catch {
      error("Build guest event could not be persisted");
      response.status(503).end();
    }
  },
);
