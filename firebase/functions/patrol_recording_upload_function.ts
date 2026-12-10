import { error } from "firebase-functions/logger";
import { onRequest } from "firebase-functions/v2/https";
import { guestDependencies, guestOptions } from "./build_guest_runtime.js";
import { recordingUploadRequest } from "./executor/guest_events.js";

export const getPatrolRecordingUploadUrl = onRequest(
  { ...guestOptions, invoker: "public", timeoutSeconds: 120, concurrency: 8 },
  async (request, response) => {
    response.set("Cache-Control", "no-store");
    if (request.method !== "POST") {
      response.sendStatus(405);
      return;
    }
    if (!request.is("application/json")) {
      response.sendStatus(415);
      return;
    }
    if (request.rawBody.length > 256 * 1024) {
      response.sendStatus(413);
      return;
    }
    try {
      const reply = await recordingUploadRequest(
        {
          dispatchId: request.query.dispatchId,
          jobId: request.query.jobId,
          size: request.body?.size,
        },
        request.get("authorization"),
        guestDependencies(),
      );
      if (reply.body) response.status(reply.status).json(reply.body);
      else response.sendStatus(reply.status);
    } catch {
      error("Could not issue Patrol recording upload URL");
      response.sendStatus(503);
    }
  },
);
