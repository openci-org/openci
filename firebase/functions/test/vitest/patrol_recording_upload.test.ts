import { expect, test, vi } from "vite-plus/test";
import { signPatrolRecordingUpload } from "../../executor/patrol_recording_upload.js";

const { file, getSignedUrl } = vi.hoisted(() => {
  const getSignedUrl = vi.fn().mockResolvedValue(["signed-url"]);
  return { file: vi.fn(() => ({ getSignedUrl })), getSignedUrl };
});
vi.mock("firebase-admin/storage", () => ({ getStorage: () => ({ bucket: () => ({ file }) }) }));

test("requests a ten-minute PUT URL for the recording", async ({ onTestFinished }) => {
  const clock = vi.spyOn(Date, "now").mockReturnValue(1000);
  onTestFinished(() => clock.mockRestore());
  getSignedUrl.mockResolvedValueOnce(["put"]).mockResolvedValueOnce(["get"]);
  expect(await signPatrolRecordingUpload("recording.mp4", 1234)).toEqual({
    url: "put",
    previewUrl: "get",
  });
  expect(getSignedUrl).toHaveBeenCalledWith({
    version: "v4",
    action: "read",
    expires: 1000 + 3 * 24 * 60 * 60_000,
  });
  expect(file).toHaveBeenCalledWith("recording.mp4");
  expect(getSignedUrl).toHaveBeenCalledWith({
    version: "v4",
    action: "write",
    expires: 1000 + 10 * 60_000,
    contentType: "video/mp4",
    extensionHeaders: { "content-length": "1234", "x-goog-if-generation-match": "0" },
  });
});

test.each([0, -1, 0.5, Number.MAX_SAFE_INTEGER + 1])("rejects recording size %s", async (size) => {
  await expect(signPatrolRecordingUpload("test.mp4", size)).rejects.toThrow(
    "Invalid recording size",
  );
});
