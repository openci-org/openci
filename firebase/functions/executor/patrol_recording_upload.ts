import { getStorage } from "firebase-admin/storage";

export async function signPatrolRecordingUpload(objectName: string, size: number): Promise<string> {
  if (!Number.isSafeInteger(size) || size <= 0) throw new Error("Invalid recording size");
  const file = getStorage().bucket().file(objectName);
  const [url] = await file.getSignedUrl({
    version: "v4",
    action: "write",
    expires: Date.now() + 10 * 60_000,
    contentType: "video/mp4",
    extensionHeaders: { "content-length": String(size), "x-goog-if-generation-match": "0" },
  });
  return url;
}
