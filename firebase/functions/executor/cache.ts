import { createHash, createHmac } from "node:crypto";
import { sign as signRequest } from "aws4";
import { isLinuxMachine } from "../worker_machine.js";
import type { Dispatch, Job, ResolvedCheckout } from "./model.js";

type Config = {
  accountId: string;
  bucket: string;
  accessKeyId: string;
  secretAccessKey: string;
  tokenKey: string;
};

export type SecretReference = { name: string; secretVersionPath: string };

const digest = /^[a-f0-9]{64}$/;
const debugBaseKey = /^apksim-android-x64-debug-v1-[a-f0-9]{64}$/;
const releaseBaseKey = /^release-apk-v1-[a-f0-9]{64}$/;
const iosBaseKey = /^ios-archive-v1-[a-f0-9]{64}$/;
const maxSize = 256 * 1024 * 1024;
const hash = (fields: unknown[]) =>
  createHash("sha256").update(JSON.stringify(fields)).digest("hex");

// PR sessions use <pr>, <pr>.<apk> or <pr>.ios-<archive>.
// Only Android debug bases have a push namespace.
export const validCacheScope = (value: unknown): value is string =>
  typeof value === "string" &&
  (/^[a-f0-9]{64}(?:\.(?:ios-)?[a-f0-9]{64})?$/.test(value) || /^push\.[a-f0-9]{64}$/.test(value));

// Only buildGuestEvent binds this secret. Missing or malformed optional
// configuration must not prevent a workflow from running without a cache.
export function workflowCache(project: string, raw?: string) {
  if (!raw) return;
  let config: Config;
  try {
    config = JSON.parse(raw);
  } catch {
    return;
  }
  if (
    !config ||
    typeof config.accountId !== "string" ||
    !/^[a-f0-9]{32}$/.test(config.accountId) ||
    typeof config.bucket !== "string" ||
    !/^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$/.test(config.bucket) ||
    typeof config.accessKeyId !== "string" ||
    !/^[a-f0-9]{32}$/.test(config.accessKeyId) ||
    typeof config.secretAccessKey !== "string" ||
    !digest.test(config.secretAccessKey) ||
    typeof config.tokenKey !== "string" ||
    !digest.test(config.tokenKey) ||
    config.tokenKey === config.secretAccessKey
  )
    return;

  const host = `${config.accountId}.r2.cloudflarestorage.com`;
  const prefix = `/${config.bucket}/v1/`;
  const sign = (fields: unknown[]) =>
    createHmac("sha256", Buffer.from(config.tokenKey, "hex"))
      .update(JSON.stringify(fields))
      .digest("hex");

  // The opaque scope is stable across commits. Its bearer is valid for a
  // single dispatch, and cannot be used for logs, comments or control events.
  function token(dispatch: Dispatch, job: Job, scope: string) {
    return sign([
      "cache-v1",
      project,
      dispatch.id,
      dispatch.executorId,
      dispatch.runId,
      job.id,
      job.teamId,
      job.installationId,
      job.repositoryId,
      job.githubBaseUrl,
      job.pullRequestNumber,
      job.commitSha,
      ...(job.pullRequestNumber === null ? [job.branch, job.workflowFileName, job.tagName] : []),
      scope,
    ]);
  }

  function session(
    url: string,
    dispatch: Dispatch,
    job: Job,
    checkout: ResolvedCheckout,
    references: SecretReference[],
  ) {
    if (
      !job.teamId ||
      !job.installationId ||
      !job.repositoryId ||
      !/^[1-9][0-9]*$/.test(job.repositoryId) ||
      job.goldenSourceHash ||
      job.isForkPullRequest
    )
      return;
    // Use the exact versions loaded for this workflow. A concurrent rotation
    // must not move the running job to a new generation.
    const versions = references
      .map(({ name, secretVersionPath }) => [name, secretVersionPath])
      .sort();
    const repository = [
      project,
      job.teamId,
      job.githubBaseUrl ?? "https://github.com",
      job.installationId,
      job.repositoryId,
    ];
    const branch = checkout.event === "pull_request" ? checkout.baseBranch : checkout.branch;
    const apk =
      isLinuxMachine(job.runsOn) && job.workflowFileName && branch
        ? sign(["android-base-v1", ...repository, branch, job.workflowFileName, versions])
        : undefined;
    let scope: string;
    if (checkout.event === "pull_request") {
      // resolveCheckout verified both repository IDs. Preserve existing PR paths.
      if (
        String(checkout.number) !== job.pullRequestNumber ||
        checkout.headSha !== job.commitSha?.toLowerCase()
      )
        return;
      const pr = sign(["scope-v1", ...repository, "pull_request", checkout.number, versions]);
      if (job.runsOn === "macos-latest" && job.workflowFileName && branch) {
        const ios = sign(["ios-base-v1", ...repository, branch, job.workflowFileName, versions]);
        scope = `${pr}.ios-${ios}`;
      } else {
        scope = apk ? `${pr}.${apk}` : pr;
      }
    } else {
      // The guest reports only its checkout SHA. The saved plan supplies the
      // repository default, which can be absent for jobs started before rollout.
      if (
        checkout.event !== "push" ||
        !apk ||
        job.pullRequestNumber !== null ||
        job.tagName != null ||
        branch !== job.branch ||
        branch !== checkout.defaultBranch ||
        branch.startsWith("refs/") ||
        checkout.commitSha !== job.commitSha?.toLowerCase() ||
        checkout.checkoutSha !== checkout.commitSha
      )
        return;
      scope = `push.${apk}`;
    }
    const target = new URL(url);
    target.search = new URLSearchParams({
      event: "cache",
      dispatchId: dispatch.id,
      jobId: job.id,
      scope,
    }).toString();
    return {
      url: target.href,
      token: token(dispatch, job, scope),
      redactPrefix: `https://${host}${prefix}`,
    };
  }

  function transfer(scope: string, request: Record<string, unknown>, deadline: number) {
    const { operation, key, size, sha256 } = request;
    if (
      typeof key !== "string" ||
      !/^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,255}$/.test(key) ||
      (operation !== "restore" && operation !== "save")
    )
      return { status: 400 };
    const [pr, base] = scope.split(".");
    let namespace = pr;
    if (base?.startsWith("ios-")) {
      if (pr !== "push" && iosBaseKey.test(key)) namespace = base.slice(4);
    } else if (base && (debugBaseKey.test(key) || (pr !== "push" && releaseBaseKey.test(key)))) {
      namespace = base;
    }
    if (namespace === "push") return { status: 403 };
    const headers: Record<string, string> = {};
    if (operation === "save") {
      if (
        typeof size !== "number" ||
        !Number.isSafeInteger(size) ||
        size < 1 ||
        size > maxSize ||
        typeof sha256 !== "string" ||
        !digest.test(sha256)
      )
        return { status: 400 };
      headers["content-length"] = String(size);
      headers["if-none-match"] = "*";
      headers["x-amz-meta-sha256"] = sha256;
    }
    const expires = Math.min(120, Math.floor((deadline - Date.now()) / 1000));
    if (expires < 1) return { status: 410 };
    // A single conditional PUT publishes the file and metadata atomically.
    // GET returns 404 on a miss, avoiding an extra HEAD round trip.
    const method = operation === "save" ? "PUT" : "GET";
    const path = `${prefix}${namespace}/${hash(["file", key])}?X-Amz-Expires=${expires}`;
    const signed = signRequest(
      {
        service: "s3",
        region: "auto",
        host,
        method,
        path,
        headers: { ...headers },
        signQuery: true,
      },
      { accessKeyId: config.accessKeyId, secretAccessKey: config.secretAccessKey },
    );
    return { status: 200, body: { method, url: `https://${host}${signed.path}`, headers } };
  }

  return { session, token, transfer };
}
