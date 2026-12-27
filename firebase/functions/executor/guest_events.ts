import { timingSafeEqual } from "node:crypto";
import { validJobId } from "../build_dispatch.js";
import { validCacheScope } from "./cache.js";
import { PullRequestCheckoutError } from "./checkout_error.js";
import { cleanupExecution, type ExecutorDependencies } from "./execute.js";
import { guestBackend, guestExecutionName, guestUuid, tokenHash } from "./guest_boot.js";
import {
  canPublishPrOutput,
  localMergeConflictExitCode,
  prQrOutputReady,
  workflowScript,
  type CheckoutPlan,
  type Dispatch,
  type Job,
  type ResolvedCheckout,
  type Stream,
} from "./model.js";
import { qrPublicationFailure, readPullRequestQrCodes } from "./pull_request_qr.js";

const digest = /^[0-9a-f]{64}$/;
const step = (value: unknown) =>
  value === "checkout" || value === "run_workflow" || value === "update_goldens";
type Fields = Record<string, unknown>;
const record = (value: unknown): value is Fields =>
  !!value && typeof value === "object" && !Array.isArray(value);
type Entry = { id: string; stream: Stream; message: string };

function validEntries(entries: unknown): entries is Entry[] {
  return (
    Array.isArray(entries) &&
    entries.length > 0 &&
    entries.length <= 16 &&
    entries.every(
      (e: unknown) =>
        record(e) &&
        guestUuid(e.id) &&
        (e.stream === "stdout" || e.stream === "stderr") &&
        typeof e.message === "string" &&
        !e.message.includes("\0") &&
        Buffer.byteLength(e.message) <= 8192,
    )
  );
}

function resolvedPlan(plan: CheckoutPlan, sha: unknown): ResolvedCheckout | undefined {
  if (typeof sha !== "string" || !/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(sha)) return;
  if (plan.checkoutSha !== null) return plan.checkoutSha === sha ? plan : undefined;
  if (sha === plan.baseSha || sha === plan.headSha) return;
  const { fallback: _fallback, ...refs } = plan;
  return { ...refs, checkoutSha: sha };
}

async function publishQr(
  deps: ExecutorDependencies,
  dispatch: Dispatch,
  job: Job,
  runNumber: number,
  signal: AbortSignal,
) {
  const logs = deps.logs(dispatch);
  const id = "publish_pr_qr";
  const existing = await logs.step(id);
  if (existing?.status === "SUCCESS") return true;
  if (existing?.status === "FAILURE") return false;
  const started = existing ? Date.parse(existing.createdAt) : Date.now();
  await logs.start(id, id, 3);
  try {
    const codes = await readPullRequestQrCodes(deps.orchard, dispatch.vmName, signal);
    if (!codes.length) throw new Error("Missing QR output");
    const { connection } = await deps.store.context(
      job.teamId!,
      job.installationId!,
      deps.github.options.appId,
      deps.github.options.apiBaseUrl,
      job.repositoryId,
    );
    if (!connection) throw new Error("GitHub connection is inactive");
    await deps.github.postPullRequestQrCodes(
      job,
      connection.accountId,
      runNumber,
      codes,
      signal,
      (key, work) => deps.store.withPullRequestCommentLease(key, signal, work),
    );
  } catch {
    await logs.finish(id, "FAILURE", Date.now() - started);
    return false;
  }
  await logs.finish(id, "SUCCESS", Date.now() - started);
  return true;
}

export async function guestEvent(
  input: unknown,
  authorization: string | undefined,
  deps: ExecutorDependencies,
): Promise<{ status: number; body?: unknown }> {
  const token = /^Bearer ([0-9a-f]{64})$/.exec(authorization ?? "")?.[1];
  if (!token) return { status: 401 };
  if (!record(input) || !guestUuid(input.dispatchId) || !validJobId(input.jobId))
    return { status: 400 };
  const { event, dispatchId: id, jobId } = input;
  if (
    event !== "logs" &&
    event !== "heartbeat" &&
    event !== "workflow" &&
    event !== "cache" &&
    event !== "golden-input" &&
    event !== "golden-upload" &&
    event !== "finish" &&
    event !== "abort" &&
    event !== "comment"
  )
    return { status: 400 };
  const { dispatch, job, run } = await deps.store.read(id, jobId);
  let expected = dispatch?.guestControlHash;
  if (event === "logs") expected = dispatch?.guestLogHash;
  if (event === "comment") expected = dispatch?.guestCommentHash;
  if (event === "cache") {
    if (!dispatch || !job || job.isForkPullRequest || !deps.cache || !validCacheScope(input.scope))
      return { status: 403 };
    expected = tokenHash(deps.cache.token(dispatch, job, input.scope));
  }
  if (
    !expected ||
    !digest.test(expected) ||
    !timingSafeEqual(Buffer.from(expected, "hex"), Buffer.from(tokenHash(token), "hex")) ||
    !dispatch ||
    dispatch.cloudRunJob !== guestBackend ||
    dispatch.executionName !== guestExecutionName(id) ||
    dispatch.jobId !== jobId ||
    !dispatch.executorId
  )
    return { status: 403 };
  const owner = { id, jobId, executorId: dispatch.executorId };
  // A lost finish acknowledgment never reopens a run or repeats its workflow.
  if (dispatch.state !== "running" || dispatch.finishedAt)
    return { status: (event === "finish" || event === "abort") && dispatch.resultAt ? 200 : 410 };
  if (
    !job ||
    !run?.runNumber ||
    job.latestRunId !== dispatch.runId ||
    job.teamId !== dispatch.teamId ||
    !dispatch.deadlineAt ||
    !dispatch.guestCheckout
  )
    return { status: 410 };
  const remaining = Date.parse(dispatch.deadlineAt) - Date.now();
  if (!Number.isFinite(remaining)) return { status: 410 };
  if (remaining <= 0 || job.status === "CANCELLED") {
    if (event === "logs" || event === "comment" || event === "cache") return { status: 410 };
    if (
      await deps.store.result(
        id,
        owner.executorId,
        job.status === "CANCELLED" ? "cancelled" : "timed_out",
      )
    )
      await cleanupExecution(id, jobId, deps, false);
    return { status: 410 };
  }
  if (job.status !== "IN_PROGRESS") return { status: 410 };
  const signal = AbortSignal.timeout(Math.min(remaining, 90000));
  const runNumber = Number(run.runNumber);

  if (event === "cache" || event === "comment") {
    if (event === "comment" && job.isForkPullRequest) return { status: 403 };
    if (dispatch.guestPhase !== "run_workflow" || (event === "comment" && !job.pullRequestNumber))
      return { status: 409 };
    if (dispatch.activeJobId !== jobId) return { status: 410 };
    const { teamId, installationId } = job;
    if (!teamId || !installationId) return { status: 403 };
    const context = () =>
      deps.store.context(
        teamId,
        installationId,
        deps.github.options.appId,
        deps.github.options.apiBaseUrl,
        job.repositoryId,
      );
    if (event === "cache") {
      if (!deps.cache || typeof input.scope !== "string" || !record(input.request))
        return { status: 400 };
      if (
        dispatch.resultAt ||
        run.id !== dispatch.runId ||
        run.status !== "in_progress" ||
        run.conclusion
      )
        return { status: 410 };
      if (!job.repositoryId || job.goldenSourceHash) return { status: 403 };
      const { team, connection } = await context();
      if (!team || !connection) return { status: 403 };
      signal.throwIfAborted();
      return deps.cache.transfer(input.scope, input.request, Date.parse(dispatch.deadlineAt));
    }
    if (typeof input.body !== "string" || !input.body.trim() || input.body.includes("\0"))
      return { status: 400 };
    if (input.updateExisting !== undefined && typeof input.updateExisting !== "boolean")
      return { status: 400 };
    const { connection } = await context();
    if (!connection) return { status: 403 };
    signal.throwIfAborted();
    await deps.github.postPullRequestComment(
      job,
      connection.accountId,
      input.body,
      signal,
      input.updateExisting
        ? {
            runNumber,
            withLease: (key, work) => deps.store.withPullRequestCommentLease(key, signal, work),
          }
        : undefined,
    );
    return { status: 204 };
  }

  if (event === "heartbeat") {
    if (!(await deps.store.heartbeat(id, owner.executorId))) return { status: 410 };
    if (!deps.configuration.selfHosted) await deps.billing.heartbeat(dispatch);
    return { status: 200 };
  }
  if (event === "abort") {
    // The handoff may have committed before the guest lost the response. Only the server knows the active step.
    if (!step(dispatch.guestPhase)) return { status: 409 };
    const active = await deps.logs(dispatch).step(dispatch.guestPhase);
    if (!active) throw new Error("Missing active guest step");
    const durationMs = String(Math.max(0, Date.now() - Date.parse(active.createdAt)));
    await deps.store.finishGuest({
      ...owner,
      step: dispatch.guestPhase,
      durationMs,
      outcome: "failure",
      stepSucceeded: false,
    });
    await cleanupExecution(id, jobId, deps, false);
    return { status: 200 };
  }
  if (event === "logs") {
    if (!step(input.step) || !validEntries(input.entries)) return { status: 400 };
    if (input.step !== dispatch.guestPhase) return { status: 409 };
    const logs = deps.logs(dispatch, run.lastLogSequence);
    for (const entry of input.entries) {
      await logs.append(input.step, entry.stream, entry.message, entry.id, {
        guestDispatchId: id,
        guestExecutorId: owner.executorId,
      });
    }
    return { status: 200 };
  }
  if (event === "golden-input" || event === "golden-upload") {
    if (job.isForkPullRequest) return { status: 403 };
    if (!job.goldenSourceHash || dispatch.guestPhase !== "update_goldens") return { status: 409 };
    if (event === "golden-input") return { status: 200, body: await deps.goldenInput(job) };
    const size = input.size;
    if (
      typeof size !== "number" ||
      !Number.isSafeInteger(size) ||
      size < 1 ||
      size > 64 * 1024 * 1024
    )
      return { status: 400 };
    return { status: 200, body: await deps.goldenUpload(job, dispatch, size) };
  }
  const duration = input.durationMs;
  if (
    typeof duration !== "number" ||
    !Number.isSafeInteger(duration) ||
    duration < 0 ||
    duration > 86400000
  )
    return { status: 400 };
  const durationMs = String(duration);
  const plan: CheckoutPlan | null = JSON.parse(dispatch.guestCheckout);
  if (event === "workflow") {
    if (!plan || job.goldenSourceHash) return { status: 409 };
    const checkout = resolvedPlan(plan, input.checkoutSha);
    if (!checkout) return { status: 409 };
    if (dispatch.guestPhase === "checkout") {
      await deps.store.beginGuestWorkflow({
        ...owner,
        checkout: JSON.stringify(checkout),
        durationMs,
      });
      if (plan.checkoutSha === null)
        deps.report("pull_request_checkout_local_merge_completed", id, {
          ...plan.fallback,
          checkoutSha: checkout.checkoutSha,
        });
    } else if (dispatch.guestPhase !== "run_workflow") return { status: 409 };
    const { values: secrets, references } = await deps.secrets(job, checkout, signal);
    const current = await deps.store.read(id, jobId);
    signal.throwIfAborted();
    if (
      current.dispatch?.executorId !== owner.executorId ||
      current.dispatch.state !== "running" ||
      current.dispatch.guestPhase !== "run_workflow" ||
      current.job?.status !== "IN_PROGRESS" ||
      current.job.latestRunId !== dispatch.runId
    )
      return { status: 410 };
    const cache =
      deps.configuration.guestApiUrl &&
      deps.cache?.session(
        deps.configuration.guestApiUrl,
        current.dispatch,
        job,
        checkout,
        references,
      );
    return {
      status: 200,
      body: {
        ...(cache && { cache }),
        script: workflowScript(job, dispatch, runNumber, secrets, checkout),
        masks: Object.values(secrets),
      },
    };
  }

  const code = input.exitCode;
  if (
    !step(input.step) ||
    typeof code !== "number" ||
    !Number.isInteger(code) ||
    code < 0 ||
    code > 255
  )
    return { status: 400 };
  if (dispatch.guestPhase !== input.step || (input.step === "checkout" && code === 0))
    return { status: 409 };
  let outcome: "success" | "failure" = code === 0 ? "success" : "failure";
  let failureSummary =
    input.step === "checkout" && plan?.checkoutSha === null && code === localMergeConflictExitCode
      ? new PullRequestCheckoutError("conflicts").message
      : null;
  const qr = input.step === "run_workflow" && canPublishPrOutput(job) && code === prQrOutputReady;
  if (qr) {
    if (await publishQr(deps, dispatch, job, runNumber, signal)) outcome = "success";
    else failureSummary = qrPublicationFailure;
  }
  await deps.store.finishGuest({
    ...owner,
    step: input.step,
    durationMs,
    outcome,
    stepSucceeded: code === 0 || qr,
    failureSummary,
  });
  // The scheduled recovery also sees this durable result if cleanup is interrupted.
  await cleanupExecution(id, jobId, deps, false);
  return { status: 200 };
}
