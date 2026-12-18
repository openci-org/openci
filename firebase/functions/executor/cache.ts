import { createHmac } from "node:crypto";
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
  const prefix = (scope: string) => `/${config.bucket}/v1/${scope}/`;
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
    // resolveCheckout verified the head and base repository IDs before checkout.
    if (
      checkout.event !== "pull_request" ||
      String(checkout.number) !== job.pullRequestNumber ||
      checkout.headSha !== job.commitSha?.toLowerCase() ||
      !job.teamId ||
      !job.installationId ||
      !job.repositoryId ||
      !/^[1-9][0-9]*$/.test(job.repositoryId) ||
      job.goldenSourceHash
    )
      return;
    // Use the exact versions loaded for this workflow. A concurrent rotation
    // must not move the running job to a new generation.
    const versions = references
      .map(({ name, secretVersionPath }) => [name, secretVersionPath])
      .sort();
    const scope = sign([
      "scope-v1",
      project,
      job.teamId,
      job.githubBaseUrl ?? "https://github.com",
      job.installationId,
      job.repositoryId,
      "pull_request",
      checkout.number,
      versions,
    ]);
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
      redactPrefix: `https://${host}${prefix(scope)}`,
    };
  }

  return { session, token };
}
