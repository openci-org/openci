import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { getStorage } from "firebase-admin/storage";
import { goldenBucketName, resultObject, sourceObject } from "../golden_storage.js";
import { checkoutScript, shellQuote, type Dispatch, type Job, type Stream } from "./model.js";
import type { ExecutionGitHub } from "./github.js";
import type { OrchardExecutor } from "./orchard.js";

const guest = "/tmp/openci-golden-guest.py";
const archive = "/tmp/openci-golden-source.gz";
const result = "/tmp/openci-golden-result.json";
const root = "/home/admin/openci-build";

export async function updateGoldenImages(
  job: Job,
  dispatch: Dispatch,
  accountId: string,
  project: string,
  orchard: Pick<OrchardExecutor, "exec">,
  github: Pick<ExecutionGitHub, "checkout">,
  write: (stream: Stream, data: Buffer) => Promise<void>,
  signal: AbortSignal,
) {
  const exec = async (script: string, onOutput = write) => {
    signal.throwIfAborted();
    if (
      (await orchard.exec(
        dispatch.vmName,
        "set -euo pipefail\n" + script + "\n",
        onOutput,
        signal,
      )) !== 0
    )
      throw new Error("Golden worker step failed");
  };
  const quiet = async () => {};
  if (job.commitSha) {
    const checkout = await github.checkout(job, accountId);
    try {
      await exec(
        checkoutScript(
          job.commitSha,
          checkout.cloneUrl,
          checkout.token,
          undefined,
          dispatch.runsOn,
        ),
        quiet,
      );
    } finally {
      await checkout.revoke();
    }
  }
  const { script } = await goldenInput(job, project);
  await exec(script);
  let sizeText = "";
  await exec("stat --format=%s " + result, async (stream, data) => {
    if (stream === "stdout") sizeText = (sizeText + data.toString()).slice(-32);
  });
  const size = Number(sizeText.trim());
  await exec((await goldenUpload(job, dispatch, project, size)).script, quiet);
}

export async function goldenInput(job: Job, project: string) {
  const input = getStorage()
    .bucket(goldenBucketName(project))
    .file(sourceObject(job.id, job.goldenSourceHash!));
  const [sourceUrl] = await input.getSignedUrl({
    version: "v4",
    action: "read",
    expires: Date.now() + 10 * 60 * 1000,
  });
  const helper = await readFile(join(__dirname, "golden_guest.py"));
  const restore = [
    "mkdir -p " + root,
    "printf %s " + shellQuote(helper.toString("base64")) + " | base64 -d > " + guest,
    "curl --silent --fail --proto '=https' --max-time 300 --output " +
      archive +
      " " +
      shellQuote(sourceUrl),
    "python3 " +
      guest +
      " restore " +
      root +
      " " +
      archive +
      " " +
      shellQuote(job.goldenSourceHash!) +
      " " +
      shellQuote(job.commitSha ?? ""),
    "rm -f " + archive,
  ].join("\n");
  const render = [
    "export HOME=/home/admin",
    'export FVM_CACHE_PATH="$HOME/fvm" FLUTTER_ROOT="$HOME/fvm/default"',
    'export PATH="$FLUTTER_ROOT/bin:$HOME/.pub-cache/bin:/usr/local/bin:$PATH"',
    "unset LOKI_URL LOKI_USERNAME LOKI_PASSWORD",
    'cd "$HOME"',
    ...(job.flutterVersion
      ? [
          "fvm install " + shellQuote(job.flutterVersion) + " --skip-pub-get",
          "fvm global " + shellQuote(job.flutterVersion),
        ]
      : []),
    "python3 " + guest + " render " + root + " " + shellQuote(job.goldenPackage!) + " " + result,
  ].join("\n");
  return {
    script: ["set -euo pipefail", "{", restore, "} >/dev/null 2>&1", render].join("\n"),
    masks: [sourceUrl],
    resultPath: result,
  };
}

export async function goldenUpload(job: Job, dispatch: Dispatch, project: string, size: number) {
  if (!Number.isSafeInteger(size) || size < 1 || size > 64 * 1024 * 1024)
    throw new Error("Invalid golden result size");
  if (!dispatch.runId) throw new Error("Missing golden run");
  const output = getStorage()
    .bucket(goldenBucketName(project))
    .file(resultObject(job.id, dispatch.runId));
  const [url] = await output.getSignedUrl({
    version: "v4",
    action: "write",
    expires: Date.now() + 10 * 60 * 1000,
    extensionHeaders: { "content-length": String(size), "x-goog-if-generation-match": "0" },
  });
  return {
    script:
      "curl --silent --fail --proto '=https' --max-time 300 --header 'x-goog-if-generation-match: 0' --upload-file " +
      result +
      " " +
      shellQuote(url),
    masks: [url],
  };
}
