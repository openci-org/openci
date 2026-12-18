import { createHmac } from "node:crypto";
import type { Dispatch, Job } from "./model.js";

type Config = {
  accountId: string;
  bucket: string;
  accessKeyId: string;
  secretAccessKey: string;
  tokenKey: string;
};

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

  return { token };
}
