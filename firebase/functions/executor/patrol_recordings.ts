import { randomUUID, timingSafeEqual } from "node:crypto";
import { getStorage, type Storage } from "firebase-admin/storage";
import { identity, type Dispatch } from "./model.js";
import type { ExecutionStore } from "./store.js";

export type Recording = { slot: number; fileName: string; size: number; md5: string };
export type RecordingEvent = "recording-upload" | "recording-saved";

type Bucket = ReturnType<Storage["bucket"]>;
const shareIdPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/u;
const retentionMs = 72 * 60 * 60_000;

export function recordingBucket(project: string) {
  return getStorage().bucket(project + "-openci-patrol-recordings");
}

export function recordingFile(input: Record<string, unknown>): Recording | null {
  const { slot, fileName, size, md5 } = input;
  if (
    typeof slot !== "number" ||
    !Number.isInteger(slot) ||
    slot < 0 ||
    slot >= 128 ||
    typeof size !== "number" ||
    !Number.isInteger(size) ||
    size < 1 ||
    size > 512 * 1024 * 1024 ||
    typeof fileName !== "string" ||
    !/^patrol_[A-Za-z0-9_-]{1,244}\.mp4$/u.test(fileName) ||
    typeof md5 !== "string" ||
    !/^[A-Za-z0-9+/]{22}==$/u.test(md5)
  )
    return null;
  return { slot, fileName, size, md5 };
}

export async function transferRecording(
  bucket: Bucket,
  store: Pick<ExecutionStore, "saveRecording">,
  dispatch: Dispatch,
  event: RecordingEvent,
  recording: Recording,
  project: string,
) {
  const { jobId, runId, teamId } = identity(dispatch);
  const { slot, size, md5, fileName } = recording;
  const key = [teamId, jobId, runId].map(encodeURIComponent).join("/") + "/" + slot + ".mp4";
  const object = bucket.file(key);
  if (event === "recording-upload") {
    const playbackId = randomUUID();
    const [url] = await object.getSignedUrl({
      version: "v4",
      action: "write",
      expires: Date.now() + 10 * 60_000,
      contentType: "video/mp4",
      contentMd5: md5,
      extensionHeaders: {
        "cache-control": "private, no-store",
        "content-length": String(size),
        "x-goog-if-generation-match": "0",
        "x-goog-meta-file-name": fileName,
        "x-goog-meta-playback-id": playbackId,
      },
    });
    return { url, playbackId };
  }

  // A retry after a lost PUT response must refer to the same immutable object.
  const [metadata] = await object.getMetadata();
  const playbackId = metadata.metadata?.["playback-id"];
  if (
    typeof playbackId !== "string" ||
    !shareIdPattern.test(playbackId) ||
    metadata.contentType !== "video/mp4" ||
    Number(metadata.size) !== size ||
    metadata.md5Hash !== md5 ||
    metadata.metadata?.["file-name"] !== fileName ||
    !metadata.timeCreated
  )
    throw new Error("Patrol recording does not match its upload");
  const expires = Date.parse(metadata.timeCreated) + retentionMs;
  if (!Number.isFinite(expires) || expires <= Date.now())
    throw new Error("Patrol recording expired");
  const playbackUrl = new URL(
    `https://asia-northeast1-${project}.cloudfunctions.net/playPatrolRecording`,
  );
  playbackUrl.searchParams.set("file", key);
  playbackUrl.searchParams.set("id", playbackId);
  await store.saveRecording({
    dispatchId: dispatch.id,
    jobId,
    runId,
    slot,
    fileName,
    sizeBytes: size,
    createdAt: metadata.timeCreated,
    expiresAt: new Date(expires).toISOString(),
    playbackUrl: playbackUrl.href,
  });
}

// A PR keeps the same link for three days. IAM signBlob keys are guaranteed
// for only 12 hours, so sign the Storage GET when the viewer opens that link.
export async function openRecording(bucket: Bucket, key: unknown, id: unknown) {
  if (
    typeof id !== "string" ||
    !shareIdPattern.test(id) ||
    typeof key !== "string" ||
    key.length > 1024 ||
    !/^[^/\s]+\/[^/\s]+\/run-[a-zA-Z0-9-]+\/(?:0|[1-9][0-9]{0,2})\.mp4$/u.test(key)
  )
    return null;
  const file = bucket.file(key);
  const [metadata] = await file.getMetadata().catch((error: unknown) => {
    if (error instanceof Error && "code" in error && Number(error.code) === 404) return [null];
    throw error;
  });
  const stored = metadata?.metadata?.["playback-id"];
  if (
    !metadata?.timeCreated ||
    typeof stored !== "string" ||
    !shareIdPattern.test(stored) ||
    !timingSafeEqual(Buffer.from(id), Buffer.from(stored))
  )
    return null;
  const expires = Date.parse(metadata.timeCreated) + retentionMs;
  const now = Date.now();
  if (!Number.isFinite(expires) || expires <= now) return null;
  const [url] = await file.getSignedUrl({
    version: "v4",
    action: "read",
    expires: Math.min(expires, now + 60 * 60_000),
    responseDisposition: "inline",
  });
  return url;
}
