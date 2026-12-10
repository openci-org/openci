import { createHash, randomBytes } from "node:crypto";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import type { ExecutorDependencies } from "./execute.js";
import { checkoutScript, type CheckoutPlan, type Dispatch, type Job } from "./model.js";

// Stored on the reservation so dispatch and recovery can drain older Cloud Run jobs.
export const guestBackend = "orchard-guest";
export function guestUuid(value: unknown): value is string {
  return (
    typeof value === "string" &&
    /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(value)
  );
}
export const guestExecutionName = (id: string) => `orchard-guest/${id}`;
export const tokenHash = (token: string) => createHash("sha256").update(token).digest("hex");

export async function bootGuest(
  dependencies: ExecutorDependencies,
  dispatch: Dispatch,
  job: Job,
  plan: CheckoutPlan | undefined,
  accountId: string,
  signal: AbortSignal,
) {
  const source = await readFile(join(__dirname, "guest_runner.py"));
  const controlToken = randomBytes(32).toString("hex");
  const logToken = randomBytes(32).toString("hex");
  const workflowToken = randomBytes(32).toString("hex");
  const commentToken = plan?.event === "pull_request" ? workflowToken : undefined;
  const sha = plan ? (plan.checkoutSha === null ? plan.headSha : plan.checkoutSha) : job.commitSha;
  if (!plan && !job.goldenSourceHash) throw new Error("Missing checkout plan");
  const credential = sha ? await dependencies.github.checkout(job, accountId) : undefined;
  try {
    await dependencies.store.prepareGuest({
      id: dispatch.id,
      jobId: job.id,
      executorId: dispatch.executorId!,
      controlHash: tokenHash(controlToken),
      logHash: tokenHash(logToken),

      commentHash: commentToken
        ? tokenHash(workflowToken)
        : "recording:" + tokenHash(workflowToken),
      checkout: JSON.stringify(plan ?? null),
    });
    signal.throwIfAborted();
    const endpoint = dependencies.configuration.guestApiUrl!;
    const recordingUrl = new URL("getPatrolRecordingUploadUrl", endpoint);
    recordingUrl.searchParams.set("dispatchId", dispatch.id);
    recordingUrl.searchParams.set("jobId", job.id);
    let commentUrl: string | undefined;
    if (commentToken) {
      const url = new URL(endpoint);
      url.searchParams.set("dispatchId", dispatch.id);
      url.searchParams.set("jobId", job.id);
      url.searchParams.set("event", "comment");
      commentUrl = url.toString();
    }
    const config = {
      endpoint,
      dispatchId: dispatch.id,
      jobId: job.id,
      deadline: Date.parse(dispatch.deadlineAt!) / 1000,
      controlToken,
      logToken,
      recordingToken: workflowToken,
      recordingUrl: recordingUrl.toString(),
      commentToken,
      commentUrl,
      golden: !!job.goldenSourceHash,
      checkoutToken: credential?.token,
      revokeUrl: `${dependencies.github.options.apiBaseUrl}/installation/token`,
      checkout:
        credential && sha
          ? checkoutScript(
              sha,
              credential.cloneUrl,
              credential.token,
              plan?.checkoutSha === null ? plan.baseSha : undefined,
              dispatch.runsOn,
            )
          : undefined,
    };
    // Only the trusted runner source is in argv. The anonymous input file closes
    // in the guest before checkout. No bearer is stored in Orchard VM metadata.
    const bootstrap = [
      "set -eu",
      "/usr/bin/python3 -I - <<'OPENCI_BOOT'",
      "import base64, subprocess, sys, tempfile",
      "with tempfile.TemporaryFile() as config:",
      `    config.write(base64.b64decode('${Buffer.from(JSON.stringify(config)).toString("base64")}'))`,
      "    config.seek(0)",
      `    source = base64.b64decode('${source.toString("base64")}').decode()`,
      "    subprocess.Popen([sys.executable, '-I', '-c', source], stdin=config, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)",
      "OPENCI_BOOT",
    ].join("\n");
    // Never replay an ambiguous launch. A single claim owns this disposable VM.
    if (
      (await dependencies.orchard.exec(
        dispatch.vmName,
        bootstrap,
        async () => {},
        AbortSignal.any([signal, AbortSignal.timeout(30000)]),
      )) !== 0
    )
      throw new Error("Guest runner could not start");
  } catch (failure) {
    await credential?.revoke();
    throw failure;
  }
}
