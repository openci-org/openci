import { createHash } from "node:crypto";
import { getStorage } from "firebase-admin/storage";
import { defineString } from "firebase-functions/params";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import * as sdk from "@openci/dispatch-admin";
import { getDispatchDataConnect } from "./dispatch_store.js";
import { dispatchServiceAccount } from "./function_identity.js";
import { dispatchTaskId } from "./build_dispatch.js";
import { enqueue } from "./build_dispatch_functions.js";
import { goldenBucketName, sourceObject, resultObject } from "./golden_storage.js";

const hashPattern = /^[a-f0-9]{64}$/;
const commitPattern = /^[a-f0-9]{40}$/;
const inputLimit = 129 * 1024 * 1024;
const goldenRepository = defineString("OPENCI_LINUX_PILOT_REPOSITORY_ID", { default: "" });

async function requireGoldenCard(project: string, teamId: string, authorization?: string) {
  if (!authorization) throw new HttpsError("unauthenticated", "Sign in to update goldens");
  // The billing callable verifies the caller and the team's current Stripe card.
  // Keep the caller's token within this project's Functions endpoint.
  const billing = await fetch(`https://asia-northeast1-${project}.cloudfunctions.net/teamBilling`, {
    method: "POST",
    headers: { authorization, "content-type": "application/json" },
    body: JSON.stringify({ data: { action: "status", teamId } }),
    redirect: "error",
    signal: AbortSignal.timeout(25000),
  });
  if (!billing.ok) throw new Error("Billing status unavailable");
  const { result } = (await billing.json()) as {
    result?: { canStartCi?: unknown; cardSetupStatus?: unknown };
  };
  if (typeof result?.canStartCi !== "boolean") throw new Error("Invalid billing status");
  if (result.cardSetupStatus !== "registered" || !result.canStartCi)
    throw new HttpsError("failed-precondition", "A verified billing card is required", {
      reason: "card_required",
    });
}

export function goldenConnection(data: sdk.GetGoldenAccessData, team: string, name: string) {
  if (!data.member) return null;
  const repo = data.repository;
  if (repo) {
    if (
      repo.teamId !== team ||
      repo.status !== "active" ||
      (repo.accountLogin + "/" + repo.repositoryName).toLowerCase() !== name.toLowerCase()
    )
      return null;
    return { id: repo.id, owner: repo.accountLogin, repo: repo.repositoryName! };
  }
  const prior = data.recent;
  if (!prior || (prior.owner + "/" + prior.repo).toLowerCase() !== name.toLowerCase()) return null;
  const legacy = data.legacy.find(
    (c) =>
      c.installationId === prior.installationId &&
      c.accountLogin.toLowerCase() === prior.owner.toLowerCase(),
  );
  return legacy ? { id: legacy.id, owner: prior.owner, repo: prior.repo } : null;
}

function validPackage(path: unknown): path is string {
  return (
    typeof path === "string" &&
    path.length <= 1024 &&
    (path === "." ||
      (!/[\\:]/.test(path) &&
        !Array.from(path).some(
          (c) => c.charCodeAt(0) < 32 || (c.charCodeAt(0) >= 127 && c.charCodeAt(0) <= 159),
        ) &&
        path.split("/").every((p) => p && p !== "." && p !== ".." && p.toLowerCase() !== ".git")))
  );
}

export const goldenUpdates = onCall(
  {
    serviceAccount: dispatchServiceAccount,
    region: "asia-northeast1",
    memory: "256MiB",
    timeoutSeconds: 60,
  },
  async (request) => {
    if (!request.auth || request.auth.token.firebase?.sign_in_provider === "anonymous")
      throw new HttpsError("unauthenticated", "Sign in to update goldens");
    const uid = request.auth.uid;
    const data = request.data;
    if (
      !data ||
      typeof data.teamId !== "string" ||
      !data.teamId ||
      typeof data.repository !== "string" ||
      !/^[\w.-]+\/[\w.-]+$/.test(data.repository) ||
      !["prepare", "upload", "start", "status"].includes(data.action)
    )
      throw new HttpsError("invalid-argument", "Invalid golden request");
    const appId = process.env.GITHUB_APP_ID;
    const project = process.env.GCLOUD_PROJECT ?? process.env.GOOGLE_CLOUD_PROJECT;
    if (!appId || !project || !/^[a-z][a-z0-9-]+$/.test(project))
      throw new HttpsError("failed-precondition", "Linux golden updates are not enabled");
    try {
      const dc = getDispatchDataConnect();
      const [owner, repo] = data.repository.split("/");
      const { candidate } = (
        await sdk.resolveGoldenRepository(dc, {
          teamId: data.teamId,
          uid,
          appId,
          owner,
          repo,
        })
      ).data;
      if (
        !candidate ||
        typeof candidate !== "object" ||
        !("repositoryId" in candidate) ||
        typeof candidate.repositoryId !== "string"
      )
        throw new HttpsError("permission-denied", "Repository is not enabled for this team");
      const repositoryId = candidate.repositoryId;
      const access = (
        await sdk.getGoldenAccess(dc, { teamId: data.teamId, uid, repositoryId, appId })
      ).data;
      const connection = goldenConnection(access, data.teamId, data.repository);
      if (!connection)
        throw new HttpsError("permission-denied", "Repository is not enabled for this team");
      if (data.action !== "status" && repositoryId !== goldenRepository.value()) {
        await requireGoldenCard(project, data.teamId, request.rawRequest.headers.authorization);
      }
      if (data.action === "prepare") return { uid, base: access.recent?.commitSha ?? null };
      if (typeof data.requestId !== "string" || !/^[a-f0-9]{32}$/.test(data.requestId))
        throw new HttpsError("invalid-argument", "Invalid request ID");
      const id = createHash("sha256")
        .update(JSON.stringify(["goldens", uid, data.teamId, repositoryId, data.requestId]))
        .digest("hex");
      const bucket = getStorage().bucket(goldenBucketName(project));
      const find = async () => (await sdk.getGoldenJob(dc, { id })).data;
      const expires = Date.now() + 10 * 60 * 1000;
      if (data.action === "status") {
        const { job, cardWait } = await find();
        if (!job?.goldenSourceHash || job.teamId !== data.teamId)
          throw new HttpsError("not-found", "Unknown golden request");
        if (Array.isArray(cardWait) && cardWait.length) return { id, status: "CARD_REQUIRED" };
        if (job.status !== "SUCCESS" || !job.latestRunId) return { id, status: job.status };
        const file = bucket.file(resultObject(id, job.latestRunId));
        const [exists] = await file.exists();
        if (!exists) return { id, status: "EXPIRED" };
        const [metadata] = await file.getMetadata();
        if (Number(metadata.size) > 64 * 1024 * 1024)
          throw new HttpsError("resource-exhausted", "Golden result too large");
        const [url] = await file.getSignedUrl({ version: "v4", action: "read", expires });
        return { id, status: job.status, url };
      }
      if (
        typeof data.sha !== "string" ||
        !hashPattern.test(data.sha) ||
        !Number.isSafeInteger(data.size) ||
        data.size <= 0 ||
        data.size > inputLimit ||
        !validPackage(data.package) ||
        (data.base != null && (typeof data.base !== "string" || !commitPattern.test(data.base))) ||
        (data.flutter != null &&
          (typeof data.flutter !== "string" ||
            !/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(data.flutter)))
      )
        throw new HttpsError("invalid-argument", "Invalid golden snapshot");
      const file = bucket.file(sourceObject(id, data.sha));
      if (data.action === "upload") {
        const [url] = await file.getSignedUrl({
          version: "v4",
          action: "write",
          expires,
          extensionHeaders: {
            "content-length": String(data.size),
            "x-goog-if-generation-match": "0",
          },
        });
        return { id, url };
      }
      const [metadata] = await file.getMetadata();
      if (Number(metadata.size) !== data.size)
        throw new HttpsError("failed-precondition", "Incomplete golden snapshot");
      const matches = (job: sdk.GetGoldenJobData["job"]) =>
        job?.teamId === data.teamId &&
        job?.goldenSourceHash === data.sha &&
        job?.goldenPackage === data.package &&
        (job?.commitSha ?? null) === (data.base ?? null) &&
        (job?.flutterVersion ?? null) === (data.flutter ?? null);
      let job = (await find()).job;
      if (!job) {
        try {
          await sdk.createGoldenJob(dc, {
            id,
            uid,
            teamId: data.teamId,
            connectionId: connection.id,
            owner: connection.owner,
            repo: connection.repo,
            repositoryId,
            sha: data.sha,
            package: data.package,
            base: data.base,
            flutter: data.flutter,
          });
        } catch (error) {
          job = (await find()).job;
          if (!job) throw error;
        }
      }
      if (job && !matches(job))
        throw new HttpsError("already-exists", "Request ID belongs to another snapshot");
      await enqueue({ jobId: id }, dispatchTaskId(id));
      return { id };
    } catch (error) {
      if (error instanceof HttpsError) throw error;
      // Storage errors may include a signed URL or private object metadata.
      throw new HttpsError("unavailable", "Golden request unavailable. Retry the request.");
    }
  },
);
