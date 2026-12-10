import { expect, test, vi } from "vite-plus/test";
import type { ExecutorDependencies } from "../../executor/execute.js";
import { tokenHash } from "../../executor/guest_boot.js";
import { guestEvent, recordingUploadRequest } from "../../executor/guest_events.js";
import { signPatrolRecordingUpload } from "../../executor/patrol_recording_upload.js";

vi.mock("../../executor/patrol_recording_upload.js", () => ({
  signPatrolRecordingUpload: vi
    .fn()
    .mockResolvedValue({ url: "signed-url", previewUrl: "read-url" }),
}));

const token = "a".repeat(64);
const dispatchId = "abcdef01-0000-0000-0000-000000000001";
const request = { dispatchId, jobId: "job", size: 1234 };

function workflow(overrides = {}) {
  const dispatch = {
    id: dispatchId,
    jobId: "job",
    activeJobId: "job",
    runId: "run",
    teamId: "team",
    executorId: "executor",
    cloudRunJob: "orchard-guest",
    executionName: "orchard-guest/" + dispatchId,
    state: "running",
    guestPhase: "run_workflow",
    guestCheckout: "{}",
    deadlineAt: new Date(Date.now() + 60000).toISOString(),
    guestCommentHash: "recording:" + tokenHash(token),
    ...overrides,
  };
  return {
    store: {
      read: async () => ({
        dispatch,
        job: { teamId: "team", latestRunId: "run", status: "IN_PROGRESS" },
        run: { runNumber: 1 },
      }),
    },
  } as unknown as ExecutorDependencies;
}

test.each(["", "recording:"])(
  "issues a URL for the authenticated workflow (%s)",
  async (prefix) => {
    const deps = workflow({ guestCommentHash: prefix + tokenHash(token) });
    const auth = "Bearer " + token;
    const signer = vi.mocked(signPatrolRecordingUpload);
    signer.mockClear();
    for (let i = 0; i < 2; i++) {
      expect(await recordingUploadRequest(request, auth, deps)).toEqual({
        status: 200,
        body: { url: "signed-url", previewUrl: "read-url" },
      });
    }
    const paths = signer.mock.calls.map(([path, size]) => {
      expect(size).toBe(1234);
      expect(path).toMatch(/^patrol-recordings\/am9i\/cnVu\/[a-f0-9-]+\.mp4$/);
      return path;
    });
    expect(new Set(paths).size).toBe(2);
  },
);

test("checks the bearer, run and size before signing", async () => {
  const auth = "Bearer " + token;
  vi.mocked(signPatrolRecordingUpload).mockClear();
  expect((await recordingUploadRequest(request, undefined, workflow())).status).toBe(401);
  expect(
    (await recordingUploadRequest(request, "Bearer " + "b".repeat(64), workflow())).status,
  ).toBe(403);
  expect((await recordingUploadRequest(request, auth, workflow({ runId: "old" }))).status).toBe(
    410,
  );
  expect(
    (
      await recordingUploadRequest(
        request,
        auth,
        workflow({ finishedAt: new Date().toISOString() }),
      )
    ).status,
  ).toBe(410);
  expect((await recordingUploadRequest({ ...request, size: 0 }, auth, workflow())).status).toBe(
    400,
  );
  expect((await guestEvent({ ...request, event: "comment" }, auth, workflow())).status).toBe(403);
  expect((await guestEvent({ ...request, event: "finish" }, auth, workflow())).status).toBe(403);
  expect(
    (await guestEvent({ ...request, event: "recording-upload" }, auth, workflow())).status,
  ).toBe(400);
  expect(signPatrolRecordingUpload).not.toHaveBeenCalled();
});
