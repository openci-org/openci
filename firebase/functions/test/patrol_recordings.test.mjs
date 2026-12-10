import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { test } from "node:test";
import { cert, deleteApp, initializeApp } from "firebase-admin/app";
import { getStorage } from "firebase-admin/storage";
import {
  openRecording,
  transferRecording,
} from "../../lib/functions/executor/patrol_recordings.js";

test("V4 upload is immutable and the same three-day link mints short-lived playback URLs", async (t) => {
  const projectId = "demo-openci";
  const privateKey = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    publicKeyEncoding: { type: "spki", format: "pem" },
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
  }).privateKey;
  const app = initializeApp(
    {
      projectId,
      credential: cert({
        projectId,
        clientEmail: "recorder@demo-openci.iam.gserviceaccount.com",
        privateKey,
      }),
    },
    "recording-test",
  );
  t.after(() => deleteApp(app));
  const bucket = getStorage(app).bucket("demo-openci-openci-patrol-recordings");
  const attempt = { id: "attempt", jobId: "job", teamId: "team", runId: "run-attempt" };
  const file = { slot: 0, fileName: "patrol_case.mp4", size: 32, md5: "RjmbYIA6zBG9nexjeDFKjQ==" };
  const saved = [];
  const store = { saveRecording: async (row) => saved.push(row) };
  const issued = await transferRecording(
    bucket,
    store,
    attempt,
    "recording-upload",
    file,
    projectId,
  );
  const upload = new URL(issued.url);
  assert.match(upload.pathname, /\/team\/job\/run-attempt\/0\.mp4$/u);
  const headers = upload.searchParams.get("X-Goog-SignedHeaders").split(";");
  for (const field of [
    "content-md5",
    "content-type",
    "content-length",
    "cache-control",
    "x-goog-if-generation-match",
    "x-goog-meta-file-name",
    "x-goog-meta-playback-id",
  ])
    assert.ok(headers.includes(field));
  const key = "team/job/run-attempt/0.mp4";
  const object = bucket.file(key);
  t.mock.method(bucket, "file", () => object);
  const now = new Date("2026-01-10T10:00:00Z");
  t.mock.timers.enable({ apis: ["Date"], now });
  const timeCreated = now.toISOString();
  t.mock.method(object, "getMetadata", async () => [
    {
      size: 32,
      contentType: "video/mp4",
      md5Hash: file.md5,
      metadata: { "file-name": file.fileName, "playback-id": issued.playbackId },
      timeCreated,
    },
  ]);
  for (let i = 0; i < 2; i++)
    await transferRecording(bucket, store, attempt, "recording-saved", file, projectId);
  assert.deepEqual(saved[0], saved[1]);
  const link = new URL(saved[0].playbackUrl);
  assert.equal(link.hostname, "asia-northeast1-demo-openci.cloudfunctions.net");
  assert.equal(link.pathname, "/playPatrolRecording");
  assert.equal(link.searchParams.get("file"), key);
  assert.equal(link.searchParams.get("id"), issued.playbackId);
  const until = Date.parse(saved[0].expiresAt);
  assert.equal(until - now.getTime(), 72 * 3600000);
  assert.equal(await openRecording(bucket, key, "bogus"), null);
  assert.equal(await openRecording(bucket, "../other", issued.playbackId), null);
  assert.equal(await openRecording(bucket, key, "00000000-0000-4000-8000-000000000000"), null);
  for (const [when, seconds] of [
    [now.getTime() + 48 * 3600000, 3600],
    [until - 120000, 120],
  ]) {
    t.mock.timers.setTime(when);
    const url = new URL(await openRecording(bucket, key, issued.playbackId));
    assert.equal(url.pathname, upload.pathname);
    assert.equal(url.searchParams.get("response-content-disposition"), "inline");
    assert.equal(url.searchParams.get("X-Goog-SignedHeaders"), "host");
    assert.equal(Number(url.searchParams.get("X-Goog-Expires")), seconds);
  }
  t.mock.timers.setTime(until);
  assert.equal(await openRecording(bucket, key, issued.playbackId), null);
  object.getMetadata.mock.mockImplementation(async () => {
    throw Object.assign(new Error("Recording removed"), { code: 404 });
  });
  assert.equal(await openRecording(bucket, key, issued.playbackId), null);
});
