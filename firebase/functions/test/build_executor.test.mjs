import assert from "node:assert/strict";
import { test } from "node:test";
import { Agent, createServer } from "node:http";
import { generateKeyPairSync } from "node:crypto";
import { spawnSync } from "node:child_process";
import { WebSocketServer } from "ws";
import { GoogleAuth } from "google-auth-library";
import { runtime } from "../../lib/functions/executor/runtime.js";
import { ExecutionLogs, StreamingRedactor } from "../../lib/functions/executor/logs.js";
import { checkoutScript, workflowScript, validateJob } from "../../lib/functions/executor/model.js";
import { OrchardExecutor } from "../../lib/functions/executor/orchard.js";
import { ExecutionBilling } from "../../lib/functions/executor/billing.js";
import {
  loadSecrets,
  secretUrl,
  stopCloudRunExecution,
} from "../../lib/functions/executor/google.js";
import { buildGitHub, ExecutionGitHub } from "../../lib/functions/executor/github.js";
import { qrPublicationFailure } from "../../lib/functions/executor/pull_request_qr.js";
import { orchardMachines } from "../../lib/functions/worker_machine.js";

const dispatch = {
  id: "dispatch",
  jobId: "job",
  teamId: "team",
  runId: "run-dispatch",
  vmName: "openci-dispatch",
  image: "base-macos",
  cpu: 2,
  memoryMiB: 4096,
  cloudRunJob: "projects/demo-openci/locations/asia-northeast1/jobs/executor",
  executionName:
    "projects/demo-openci/locations/asia-northeast1/jobs/executor/executions/executor-abc",
};
const job = {
  id: "job",
  teamId: "team",
  owner: "org",
  repo: "app",
  installationId: "123",
  workflowName: "Test",
  workflowFileName: "ci/test.dart",
  commitSha: "a".repeat(40),
  pullRequestNumber: null,
  branch: "develop",
};

const pushCheckout = {
  event: "push",
  branch: job.branch,
  commitSha: job.commitSha,
  checkoutSha: job.commitSha,
};

test("billing start survives a burst of revision conflicts and reconciles a lost success response", async () => {
  let revision = 1;
  let execution = null;
  let writes = 0;
  const waits = [];
  const dc = {
    connectorConfig: {},
    useGen() {},
    async executeQuery(name) {
      assert.equal(name, "GetBillingExecution");
      return {
        data: {
          billingAccount: { usageRevision: String(revision) },
          billingExecution: execution,
        },
      };
    },
    async executeMutation(name, vars) {
      assert.equal(name, "StartBillingExecution");
      assert.equal(vars.expectedUsageRevision, String(revision));
      writes++;
      revision++;
      if (writes <= 5) throw new Error("Concurrent team usage changed");
      execution = {
        teamId: dispatch.teamId,
        jobId: dispatch.jobId,
        workerHost: `cloud-run-${dispatch.id}`,
        runId: dispatch.runId,
        leaseUntilMs: "61000",
        finishedAtMs: null,
      };
      throw new Error("Committed, but response lost");
    },
  };
  const billing = new ExecutionBilling(
    dc,
    () => 1000,
    async (ms) => waits.push(ms),
  );
  await billing.start(dispatch);
  await billing.start(dispatch);
  assert.equal(writes, 6, "A committed execution must not be charged twice");
  assert.equal(waits.length, 6);
  assert.ok(waits.every((ms) => ms >= 50 && ms <= 250));
});

test("billing contention retries remain bounded and never ignore an expired execution", async () => {
  let writes = 0;
  let expired = false;
  const dc = {
    connectorConfig: {},
    useGen() {},
    async executeQuery() {
      return {
        data: {
          billingAccount: { usageRevision: String(writes) },
          billingExecution: expired
            ? {
                teamId: dispatch.teamId,
                jobId: dispatch.jobId,
                workerHost: `cloud-run-${dispatch.id}`,
                runId: dispatch.runId,
                leaseUntilMs: "999",
                finishedAtMs: null,
              }
            : null,
        },
      };
    },
    async executeMutation() {
      writes++;
      throw new Error("Persistent conflict");
    },
  };
  const billing = new ExecutionBilling(
    dc,
    () => 1000,
    async () => {},
  );
  await assert.rejects(billing.start(dispatch), /could not be confirmed/);
  assert.equal(writes, 12);
  expired = true;
  await assert.rejects(billing.start(dispatch), /expired/);
  assert.equal(writes, 12);
});

test("scripts quote secrets, pin the commit, and reject unsafe workflow paths", () => {
  validateJob(job, dispatch);
  const token = "token'$(id)";
  const checkout = checkoutScript(job.commitSha, "https://github.com/org/app.git", token);
  assert.match(checkout, /git checkout --detach 'a{40}'/);
  assert.doesNotMatch(checkout, /https:\/\/.*token/);
  const workflow = workflowScript(job, dispatch, 7, { TEST: "it's $(id)\nnext" }, pushCheckout);
  assert.ok(workflow.includes("export TEST='it'\\''s $(id)\nnext'"));
  assert.match(workflow, /OPENCI_RUN_NUMBER='7'/);
  assert.match(workflow, /flutter pub run 'openci\/ci\/test.dart'/);
  assert.throws(() => validateJob({ ...job, workflowFileName: "../test.dart" }, dispatch));
  assert.throws(() => workflowScript(job, dispatch, 7, { BASH_ENV: "attack" }, pushCheckout));
  assert.throws(() => validateJob({ ...job, commitSha: "main; echo token" }, dispatch));
  assert.throws(() => checkoutScript("main", "https://github.com/org/app.git", token));
  assert.throws(() =>
    checkoutScript(job.commitSha, "https://github.com/org/app.git", token, "main; echo token"),
  );
});

test("fork jobs require a pinned workflow and cannot receive secrets", () => {
  const fork = {
    ...job,
    pullRequestNumber: "7",
    repositoryId: "101",
    isForkPullRequest: true,
    forkWorkflowSha: "b".repeat(40),
  };
  validateJob(fork, dispatch);
  for (const invalid of [
    { pullRequestNumber: null },
    { repositoryId: null },
    { isForkPullRequest: false },
    { forkWorkflowSha: null },
    { forkWorkflowSha: "0".repeat(40) },
    { forkWorkflowSha: "develop" },
  ]) {
    assert.throws(() => validateJob({ ...fork, ...invalid }, dispatch), /Invalid persisted/);
  }
  assert.throws(
    () => workflowScript(fork, dispatch, 7, { TOKEN: "secret" }, { event: "pull_request" }),
    /cannot receive secrets/,
  );
});

test("workflow context rejects invalid run numbers", () => {
  for (const runNumber of [0, -1, 1.5, Number.MAX_SAFE_INTEGER + 1]) {
    assert.throws(
      () => workflowScript(job, dispatch, runNumber, {}, pushCheckout),
      /Invalid run number/,
    );
  }
});

test("Linux checkout and workflow use the same guest home and Android toolchain", () => {
  const machine = "linux-medium";
  validateJob({ ...job, runsOn: machine }, { ...dispatch, runsOn: machine });
  assert.throws(() => validateJob(job, { ...dispatch, runsOn: machine }), /Invalid persisted/);
  assert.match(
    checkoutScript(job.commitSha, "https://github.com/org/app.git", "token", undefined, machine),
    /export HOME=\/home\/admin/,
  );
  const result = spawnSync("/bin/bash", ["-s"], {
    input:
      'cd() { :; }\nflutter() { if [[ "$2" == run ]]; then printf "%s\\n%s" "$GRADLE_OPTS" "$PATH"; fi; }\n' +
      workflowScript(
        { ...job, runsOn: machine },
        { ...dispatch, runsOn: machine },
        1,
        { GRADLE_OPTS: "-Dexample=keep" },
        pushCheckout,
      ),
    env: { PATH: "/usr/bin:/bin" },
    encoding: "utf8",
  });
  assert.equal(result.status, 0, result.stderr);
  const [gradleOpts, path] = result.stdout.split("\n");
  assert.equal(gradleOpts, "-Dexample=keep -Dorg.gradle.jvmargs=-Xmx3g");
  const paths = path.split(":");
  for (const tool of [
    "/home/admin/fvm/default/bin",
    "/home/admin/.pub-cache/bin",
    "/opt/android-sdk/emulator",
    "/opt/android-sdk/platform-tools",
    "/opt/android-sdk/cmdline-tools/latest/bin",
    "/usr/lib/jvm/java-17-openjdk-amd64/bin",
  ])
    assert.ok(paths.includes(tool), tool);
});

test("workflows expose VM toolchains when Orchard supplies a minimal PATH", () => {
  const macWorkflow = workflowScript(job, dispatch, 1, {}, pushCheckout);
  assert.doesNotMatch(macWorkflow, /-Dorg\.gradle\.jvmargs=/);
  const result = spawnSync("/bin/bash", ["-s"], {
    input:
      'cd() { :; }\nflutter() { if [[ "$2" == run ]]; then printf "%s" "$PATH"; fi; }\n' +
      macWorkflow,
    env: { PATH: "/usr/bin:/bin" },
    encoding: "utf8",
  });
  assert.equal(result.status, 0, result.stderr);
  const paths = result.stdout.split(":");
  for (const required of [
    "/Users/admin/fvm/default/bin",
    "/Users/admin/.pub-cache/bin",
    "/opt/homebrew/bin",
    "/usr/local/bin", // The base image exposes go and gofmt here.
    "/usr/bin",
    "/bin",
  ]) {
    assert.ok(paths.includes(required), `Workflow PATH must include ${required}`);
  }
});

function runSdkSelection(flutterVersion, failure = "") {
  return spawnSync("/bin/bash", ["-s"], {
    input:
      `
selected=3.47.8
cd() { cwd="$1"; }
fvm() {
  printf 'fvm:%s:%s:%s\\n' "$cwd" "$FVM_CACHE_PATH" "$*"
  if [[ "$1" == '${failure}' ]]; then return 42; fi
  if [[ "$1" == global ]]; then selected="$2"; fi
}
flutter() { printf 'flutter:%s:%s\\n' "$selected" "$*"; }
` + workflowScript({ ...job, flutterVersion }, dispatch, 1, {}, pushCheckout),
    env: { PATH: "/usr/bin:/bin" },
    encoding: "utf8",
  });
}

test("omitted Flutter versions retain the image SDK without invoking FVM", () => {
  for (const flutterVersion of [undefined, null]) {
    const result = runSdkSelection(flutterVersion);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(result.stdout.trim().split("\n"), [
      "flutter:3.47.8:pub get",
      "flutter:3.47.8:pub run openci/ci/test.dart",
    ]);
  }
});

test("workflow SDK selection runs outside the checkout before resolving dependencies", () => {
  const result = runSdkSelection("3.47.1");
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(result.stdout.trim().split("\n"), [
    "fvm:/Users/admin:/Users/admin/fvm:install 3.47.1 --skip-pub-get",
    "fvm:/Users/admin:/Users/admin/fvm:global 3.47.1",
    "flutter:3.47.1:pub get",
    "flutter:3.47.1:pub run openci/ci/test.dart",
  ]);
});

test("failed SDK installation or selection stops before dependency resolution", () => {
  for (const failure of ["install", "global"]) {
    const result = runSdkSelection("3.47.1", failure);
    assert.equal(result.status, 42, result.stderr);
    assert.doesNotMatch(result.stdout, /flutter:/);
  }
});

test("persisted Flutter versions must be literal releases", () => {
  for (const flutterVersion of ["", "stable", "3.47.8\n", "3.47.8; id", "$(id)", "--force"]) {
    const invalid = { ...job, flutterVersion };
    assert.throws(() => validateJob(invalid, dispatch), /Invalid Flutter release/);
    assert.throws(
      () => workflowScript(invalid, dispatch, 1, {}, pushCheckout),
      /Invalid Flutter release/,
    );
  }
  validateJob({ ...job, flutterVersion: "3.48.0-0.1.pre" }, dispatch);
});

test("redaction covers split tokens, multiline secrets and overlapping values", () => {
  const redactor = new StreamingRedactor(["token-secret", "line1\nline2", "token"]);
  const actual =
    ["first tok", "en-se", "cret and line1\n", "line2 last"]
      .map((part) => redactor.push(part))
      .join("") + redactor.push("", true);
  assert.equal(actual, "first [REDACTED] and [REDACTED] last");
});

function captureLogOutput(secrets = []) {
  const logger = new ExecutionLogs({}, "team", "run");
  const writes = [];
  logger.append = async (_step, stream, message) => {
    writes.push({ stream, message });
  };
  return { writes, output: logger.output("run_workflow", secrets) };
}

test("live logs persist 100 short lines from one frame in a single write", async () => {
  const { writes, output } = captureLogOutput();
  const message = Array.from({ length: 100 }, (_, index) => `line ${index}\n`).join("");

  await output.write("stdout", Buffer.from(message));
  assert.equal(writes.length, 1);
  assert.deepEqual(writes, [{ stream: "stdout", message }]);
  await output.flush();
  assert.equal(writes.length, 1);
});

test("live log batches preserve complete lines at the 8 KiB UTF-8 boundary", async (t) => {
  for (const { line, batchLineCounts } of [
    { line: "あ".repeat(1365) + "\n", batchLineCounts: [2, 1] },
    { line: "あ".repeat(2730) + "\n", batchLineCounts: [1, 1, 1] },
  ]) {
    await t.test(`${Buffer.byteLength(line)} byte lines`, async () => {
      const { writes, output } = captureLogOutput();

      await output.write("stdout", Buffer.from(line.repeat(3)));
      assert.equal(writes.length, batchLineCounts.length);
      assert.deepEqual(
        writes.map((write) => write.message),
        batchLineCounts.map((count) => line.repeat(count)),
      );
      assert.ok(writes.every((write) => Buffer.byteLength(write.message) <= 8192));
      await output.flush();
    });
  }
});

test("live log batches keep stream order, redact split secrets and flush the final partial line", async () => {
  const { writes, output } = captureLogOutput(["token-secret", "line1\nline2"]);

  await output.write("stdout", Buffer.from("ready\nbegin tok"));
  await output.write("stderr", Buffer.from("warning 1\nwarning 2\n"));
  await output.write("stdout", Buffer.from("en-secret\nline1\n"));
  await output.write("stdout", Buffer.from("line2\nlast"));
  assert.deepEqual(writes, [
    { stream: "stdout", message: "ready\n" },
    { stream: "stderr", message: "warning 1\nwarning 2\n" },
    { stream: "stdout", message: "begin [REDACTED]\n" },
    { stream: "stdout", message: "[REDACTED]\n" },
  ]);

  await output.flush();
  assert.deepEqual(writes.at(-1), { stream: "stdout", message: "last" });
  assert.equal(writes.length, 5);
  await output.flush();
  assert.equal(writes.length, 5);
});

test("live log writes serialize stdout and stderr before flushing the final partial line", async (t) => {
  const firstWrite = Promise.withResolvers();
  const finalWrite = Promise.withResolvers();
  const finalWriteStarted = Promise.withResolvers();
  t.after(() => {
    firstWrite.resolve();
    finalWrite.resolve();
  });
  const logger = new ExecutionLogs({}, "team", "run");
  const writes = [];
  logger.append = async (_step, stream, message) => {
    writes.push({ stream, message });
    if (message === "first\n") await firstWrite.promise;
    if (message === "tail") {
      finalWriteStarted.resolve();
      await finalWrite.promise;
    }
  };
  const output = logger.output("run_workflow", []);

  const pendingWrites = [
    output.write("stdout", Buffer.from("first\n")),
    output.write("stderr", Buffer.from("warning\ntail")),
  ];
  let flushed = false;
  const flushing = output.flush().then(() => {
    flushed = true;
  });
  const repeatedFlush = output.flush();
  assert.deepEqual(writes, [{ stream: "stdout", message: "first\n" }]);

  firstWrite.resolve();
  await finalWriteStarted.promise;
  await Promise.all(pendingWrites);
  assert.deepEqual(writes, [
    { stream: "stdout", message: "first\n" },
    { stream: "stderr", message: "warning\n" },
    { stream: "stderr", message: "tail" },
  ]);
  assert.equal(flushed, false, "flush must wait for the final append to finish");

  finalWrite.resolve();
  await Promise.all([flushing, repeatedFlush]);
  assert.equal(flushed, true);
  assert.equal(writes.length, 3);
});

test("live log persistence failure rejects queued writes and flushing", async () => {
  const failure = new Error("Log persistence failed");
  const logger = new ExecutionLogs({}, "team", "run");
  const messages = [];
  logger.append = async (_step, _stream, message) => {
    messages.push(message);
    throw failure;
  };
  const output = logger.output("run_workflow", []);

  await Promise.all([
    assert.rejects(output.write("stdout", Buffer.from("first\n")), failure),
    assert.rejects(output.write("stderr", Buffer.from("second\n")), failure),
  ]);
  await assert.rejects(output.flush(), failure);
  await assert.rejects(output.flush(), failure);
  assert.deepEqual(messages, ["first\n"]);
});

test("live log flushing reports a failed final partial line without retrying it", async () => {
  const failure = new Error("Log persistence failed");
  const logger = new ExecutionLogs({}, "team", "run");
  const messages = [];
  logger.append = async (_step, _stream, message) => {
    messages.push(message);
    if (message === "tail") throw failure;
  };
  const output = logger.output("run_workflow", []);

  await output.write("stdout", Buffer.from("saved\ntail"));
  await assert.rejects(output.flush(), failure);
  await assert.rejects(output.flush(), failure);
  assert.deepEqual(messages, ["saved\n", "tail"]);
});

test("live log chunks preserve UTF-8 and do not wait for the longest secret", async () => {
  const redactor = new StreamingRedactor(["a".repeat(65000)]);
  assert.equal(redactor.push("ready\n"), "ready\n");
  const logger = new ExecutionLogs({}, "team", "run");
  const messages = [];
  logger.append = async (_step, _stream, message) => {
    messages.push(message);
  };
  const output = logger.output("run_workflow", ["xx"]);
  const first = Buffer.from("b".repeat(8189) + "😀");
  await output.write("stdout", first.subarray(0, first.length - 1));
  await output.write("stdout", first.subarray(first.length - 1));
  await output.write("stdout", Buffer.from("\nfinished\n"));
  await output.flush();
  assert.equal(messages.join(""), first.toString() + "\nfinished\n");
  assert.ok(messages.every((message) => Buffer.byteLength(message) <= 8192));
});

test("monthly subscriptions cannot authorize a build without a confirmed card", async () => {
  const billing = new ExecutionBilling({});
  const team = {
    team: { id: "team" },
    customer: { stripeCustomerId: "cus_1", livemode: false },
    stripe: { subscriptionStatus: "active" },
  };
  await assert.rejects(
    billing.period(team, "team", false, async () => null),
    (error) => error.outcome === "card_required",
  );
  await assert.rejects(
    billing.period(team, "team", true, async () => "cs_wrong"),
    /mode mismatch/,
  );
  await assert.rejects(
    billing.period(team, "other-team", false, async () => "cs_wrong"),
    /team mismatch/,
  );
});

test("fork PRs skip both team secret lookup and Secret Manager access", async (t) => {
  const deps = runtime(
    {
      GCLOUD_PROJECT: "demo-openci",
      BILLING_STRIPE_LIVEMODE: "false",
      GITHUB_APP_ID: "1",
      GITHUB_APP_PRIVATE_KEY: "fixture",
      ORCHARD_API_URL: "https://orchard.test",
      ORCHARD_SERVICE_ACCOUNT_NAME: "test",
      ORCHARD_SERVICE_ACCOUNT_TOKEN: "fixture",
    },
    assert.fail,
  );
  const references = [
    { name: "TOKEN", secretVersionPath: "projects/demo-openci/secrets/key/versions/1" },
  ];
  const lookup = t.mock.method(deps.store, "secrets", async () => references);
  const request = t.mock.method(GoogleAuth.prototype, "request", async () => ({
    data: { payload: { data: Buffer.from("fixture").toString("base64") } },
  }));
  const pr = { ...job, pullRequestNumber: "7" };
  const checkout = { event: "pull_request" };
  const result = await deps.secrets({ ...pr, isForkPullRequest: true }, checkout);
  assert.deepEqual(result, { values: {}, references: [] });
  assert.equal(lookup.mock.callCount(), 0);
  assert.equal(request.mock.callCount(), 0);

  for (const [source, resolved] of [
    [job, pushCheckout],
    [pr, checkout],
  ]) {
    const secrets = await deps.secrets({ ...source, isForkPullRequest: false }, resolved);
    assert.deepEqual(secrets.references, references);
    assert.equal(secrets.values.TOKEN, "fixture");
  }
});

test("Secret Manager only reads pinned versions in the configured project", async () => {
  assert.equal(
    secretUrl(
      "projects/demo-openci/locations/asia-northeast1/secrets/key/versions/2",
      "demo-openci",
    ),
    "https://secretmanager.asia-northeast1.rep.googleapis.com/v1/projects/demo-openci/locations/asia-northeast1/secrets/key/versions/2:access",
  );
  assert.throws(() => secretUrl("projects/other/secrets/key/versions/2", "demo-openci"));
  assert.throws(() => secretUrl("projects/demo-openci/secrets/key/versions/latest", "demo-openci"));
  const result = await loadSecrets(
    [{ name: "TOKEN", secretVersionPath: "projects/demo-openci/secrets/key/versions/2" }],
    "demo-openci",
    async () => ({ data: { payload: { data: Buffer.from("secret").toString("base64") } } }),
  );
  assert.equal(result.TOKEN, "secret");
});

test("recovery waits for confirmed Cloud Run termination and rejects a foreign execution", async () => {
  const calls = [];
  await assert.rejects(
    stopCloudRunExecution(dispatch, dispatch.cloudRunJob, async (request) => {
      calls.push(request.method);
      return { data: {} };
    }),
    /pending/,
  );
  assert.deepEqual(calls, ["GET", "POST", "GET"]);
  await stopCloudRunExecution(dispatch, dispatch.cloudRunJob, async () => ({
    data: { completionTime: new Date().toISOString() },
  }));
  await assert.rejects(
    stopCloudRunExecution(
      {
        ...dispatch,
        executionName: dispatch.executionName.replace("executor/executions", "other/executions"),
      },
      dispatch.cloudRunJob,
      async () => {
        assert.fail("Must not send request");
      },
    ),
  );
});

async function controller(t, onSocket, handler, options = {}) {
  const requests = [];
  const server = createServer(
    handler ??
      ((_request, response) => {
        response.writeHead(404).end();
      }),
  );
  const sockets = new WebSocketServer({ server, maxPayload: 32 * 1024 });
  sockets.on("connection", (socket, request) => {
    requests.push(request);
    onSocket(socket, request);
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(async () => {
    for (const socket of sockets.clients) socket.terminate();
    await new Promise((resolve) => sockets.close(resolve));
    await new Promise((resolve) => server.close(resolve));
  });
  return {
    client: new OrchardExecutor({
      url: `http://127.0.0.1:${server.address().port}`,
      account: "account",
      token: "credential",
      allowLocalHttp: true,
      ...options,
    }),
    requests,
  };
}

test("Orchard sends both its API and exec connection through the configured agent", async (t) => {
  const paths = [];
  class TrackingAgent extends Agent {
    addRequest(request, options) {
      paths.push(request.path.split("?")[0]);
      assert.equal(options.servername, "controller.test");
      super.addRequest(request, options);
    }
  }
  const agent = new TrackingAgent();
  t.after(() => agent.destroy());
  const signal = AbortSignal.timeout(3000);
  let connections = 0;
  const f = await controller(
    t,
    (ws) => {
      ws.once("message", () => ws.send(JSON.stringify({ type: "exit", exit: { code: 0 } })));
    },
    undefined,
    {
      connect: async (requestSignal) => {
        assert.equal(requestSignal, signal);
        connections++;
        return { agent, servername: "controller.test" };
      },
    },
  );
  assert.equal(await f.client.getVm("vm", signal), undefined);
  assert.equal(await f.client.exec("vm", "true", async () => {}, signal), 0);
  assert.deepEqual(paths, ["/v1/vms/vm", "/v1/vms/vm/exec"]);
  assert.equal(connections, 2);
});

test("cancelling during transport startup never sends the guest command", async (t) => {
  const f = await controller(t, () => {}, undefined, {
    connect: (signal) =>
      new Promise((_resolve, reject) =>
        signal.addEventListener("abort", () => reject(signal.reason), { once: true }),
      ),
  });
  const abort = new AbortController();
  const running = f.client.exec("vm", "workflow", async () => {}, abort.signal);
  abort.abort();
  await assert.rejects(running, /Command interrupted/);
  assert.equal(f.requests.length, 0);
});

test("Orchard streams large scripts over stdin and preserves both output channels and exit status", async (t) => {
  const script =
    "# secret-script🍎\n".repeat(3000) + "cat >/dev/null\nprintf hello\nprintf error >&2\nexit 17";
  const chunks = [];
  const f = await controller(t, (socket) =>
    socket.on("message", (raw) => {
      const frame = JSON.parse(raw);
      assert.equal(frame.type, "stdin");
      if (frame.data) chunks.push(Buffer.from(frame.data, "base64"));
      else {
        const result = spawnSync("/bin/bash", ["-s"], { input: Buffer.concat(chunks) });
        for (const type of ["stdout", "stderr"]) {
          socket.send(JSON.stringify({ type, data: result[type].toString("base64") }));
        }
        socket.send(JSON.stringify({ type: "exit", exit: { code: result.status } }));
      }
    }),
  );
  const output = [];
  assert.equal(
    await f.client.exec(
      "vm",
      script,
      async (stream, data) => {
        output.push([stream, data.toString()]);
      },
      new AbortController().signal,
    ),
    17,
  );
  assert.ok(Buffer.concat(chunks).toString().includes(script));
  assert.deepEqual(output, [
    ["stdout", "hello"],
    ["stderr", "error"],
  ]);
  assert.equal(
    new URL(f.requests[0].url, "http://localhost").searchParams.get("command"),
    "/bin/bash -s",
  );
  assert.doesNotMatch(f.requests[0].url, /secret/);
});

test("Orchard disconnect does not replay a command and abort closes the connection", async (t) => {
  const f = await controller(t, (socket) => socket.close());
  await assert.rejects(
    f.client.exec("vm", "workflow", async () => {}, new AbortController().signal),
    /without exit/,
  );
  assert.equal(f.requests.length, 1);
  const g = await controller(t, () => {});
  const abort = new AbortController();
  const running = g.client.exec("vm", "workflow", async () => {}, abort.signal);
  abort.abort();
  await assert.rejects(running, /interrupted/);
});

test("VM deletion keeps the reservation until Orchard GET confirms absence", async (t) => {
  const f = await controller(
    t,
    () => {},
    (request, response) => {
      response.writeHead(200, { "content-type": "application/json" });
      response.end(request.method === "GET" ? JSON.stringify({ name: "vm" }) : "{}");
    },
  );
  await assert.rejects(f.client.remove("vm"), /not yet confirmed/);
});

test("Orchard reconciles a lost VM create response without issuing a second POST", async (t) => {
  let posts = 0;
  const f = await controller(
    t,
    () => {},
    (request, response) => {
      if (request.method === "POST") {
        posts++;
        request.resume();
        request.on("end", () => request.socket.destroy());
      } else {
        response.writeHead(200, { "content-type": "application/json" });
        response.end(JSON.stringify({ name: dispatch.vmName, image: dispatch.image }));
      }
    },
  );
  await f.client.create(dispatch, new AbortController().signal);
  assert.equal(posts, 1);
});

test("creates Linux VMs with the CPU and memory stored in each reservation", async (t) => {
  const medium = { ...dispatch, ...orchardMachines["linux-medium"].vm, runsOn: "linux-medium" };
  let observed, override;
  const calls = [];
  const f = await controller(
    t,
    () => {},
    async (request, response) => {
      calls.push([request.method, request.url]);
      if (request.method === "POST") {
        let body = "";
        for await (const chunk of request) body += chunk;
        observed = JSON.parse(body);
        response.writeHead(override ? 409 : 201).end();
        return;
      }
      response.writeHead(200).end(JSON.stringify({ ...observed, ...override }));
    },
    { useWorkerMemory: true },
  );
  const signal = new AbortController().signal;
  await f.client.create(medium, signal);
  assert.deepEqual(observed, {
    name: medium.vmName,
    image: "base-linux",
    headless: true,
    os: "linux",
    runtime: "vetu",
    arch: "amd64",
    imagePullPolicy: "IfNotPresent",
    cpu: 2,
    memory: 8192,
    resources: {
      "org.cirruslabs.logical-cores": 2,
      "org.cirruslabs.memory-mib": 8192,
      "org.openci.vetu-vms": 1,
    },
  });
  assert.deepEqual(calls, [
    ["POST", "/v1/vms"],
    ["GET", `/v1/vms/${medium.vmName}`],
  ]);
  for (const [runsOn, cpu, memory] of [
    ["linux-medium", 2, 4096],
    ["linux-large", 4, 8192],
    ["linux-large", 2, 8192],
    ["linux-large", 4, 16384],
  ]) {
    await f.client.create(
      { ...medium, vmName: `${runsOn}-${cpu}-${memory}`, runsOn, cpu, memoryMiB: memory },
      signal,
    );
    assert.equal(observed.cpu, cpu);
    assert.equal(observed.resources["org.cirruslabs.logical-cores"], cpu);
    assert.equal(observed.memory, memory);
    assert.equal(observed.resources["org.cirruslabs.memory-mib"], memory);
  }
  override = { cpu: 1 };
  await assert.rejects(f.client.create(medium, signal), /could not be confirmed/);
  override = { memory: 4096 };
  await assert.rejects(f.client.create(medium, signal), /could not be confirmed/);
  const pinned = { ...medium, orchardWorker: "worker-a" };
  override = { worker: "worker-a" };
  await f.client.create(pinned, signal);
  assert.deepEqual(observed.labels, { "org.cirruslabs.orchard.worker-name": "worker-a" });
  override = { worker: "worker-b" };
  await assert.rejects(f.client.create(pinned, signal), /could not be confirmed/);
  override = { labels: {} };
  await assert.rejects(f.client.create(pinned, signal), /could not be confirmed/);
});

test("worker memory mode uses the host partition while keeping the admission floor", async (t) => {
  for (const enabled of [false, true]) {
    const posted = [];
    const reads = [];
    const workers = [
      {
        name: "m1",
        defaultMemory: 4096,
        resources: { "org.cirruslabs.tart-vms": 2, "org.cirruslabs.memory-mib": 8192 },
      },
      {
        name: "m2",
        defaultMemory: 12288,
        resources: { "org.cirruslabs.tart-vms": 2, "org.cirruslabs.memory-mib": 24576 },
      },
    ].map((worker) => ({ ...worker, last_seen: new Date().toISOString() }));
    const f = await controller(
      t,
      () => {},
      (request, response) => {
        if (request.method === "POST") {
          let body = "";
          request.on("data", (chunk) => (body += chunk));
          request.on("end", () => {
            posted.push(JSON.parse(body));
            response.writeHead(200).end("{}");
          });
        } else {
          reads.push(request.url);
          response.writeHead(200, { "content-type": "application/json" });
          response.end(
            JSON.stringify(
              request.url === "/v1/workers"
                ? workers
                : request.url === "/v1/vms"
                  ? []
                  : { name: dispatch.vmName, image: dispatch.image },
            ),
          );
        }
      },
      { useWorkerMemory: enabled },
    );
    await f.client.create(dispatch, new AbortController().signal);
    assert.equal(posted.length, 1);
    assert.equal(posted[0].memory, enabled ? 0 : 4096);
    assert.equal(posted[0].resources["org.cirruslabs.memory-mib"], 4096);
    assert.equal(posted[0].resources["org.cirruslabs.tart-vms"], 1);
    assert.equal(reads.includes("/v1/workers"), enabled);
  }
});

test("worker memory mode rejects unsafe partitions and mixed larger VMs before creation", async (t) => {
  const base = {
    name: "m1",
    last_seen: new Date().toISOString(),
    defaultMemory: 4096,
    resources: { "org.cirruslabs.tart-vms": 2, "org.cirruslabs.memory-mib": 8192 },
  };
  const cases = [
    { workers: [{ ...base, defaultMemory: 8192 }], vms: [] },
    { workers: [{ ...base, defaultMemory: 2048 }], vms: [] },
    { workers: [{ ...base, defaultMemory: undefined }], vms: [] },
    { workers: [], vms: [] },
    { workers: [base], vms: [{ worker: "m1", assignedMemory: 6144 }] },
    { workers: [base], vms: [{ memory: 6144 }] },
    { workers: [base], vms: [{ worker: "m1", memory: "invalid" }] },
  ];
  for (const data of cases) {
    let posts = 0;
    const f = await controller(
      t,
      () => {},
      (request, response) => {
        if (request.method === "POST") posts++;
        response.writeHead(200, { "content-type": "application/json" });
        response.end(JSON.stringify(request.url === "/v1/workers" ? data.workers : data.vms));
      },
      { useWorkerMemory: true },
    );
    await assert.rejects(f.client.create(dispatch, new AbortController().signal));
    assert.equal(posts, 0);
  }
});

test("concurrent QR publications keep independent tokens through a branch conflict", async (t) => {
  const { privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
    publicKeyEncoding: { type: "spki", format: "pem" },
  });
  const options = {
    appId: "1",
    privateKey,
    apiBaseUrl: "https://api.github.com",
    baseUrl: "https://github.com",
  };
  const repository = { id: 101, full_name: "org/app", owner: { id: 10 } };
  const bothRead = Promise.withResolvers();
  const firstRevoked = Promise.withResolvers();
  const parents = new Map();
  const revoked = new Set();
  const comments = [];
  let issued = 0;
  let reads = 0;
  let tip = "initial";
  t.mock.method(globalThis, "fetch", async (url, init) => {
    const path = decodeURIComponent(new URL(url).pathname);
    const body = init.body && JSON.parse(init.body);
    const authorization = init.headers.authorization;
    if (path === "/app/installations/123/access_tokens") {
      assert.equal(init.method, "POST");
      assert.match(authorization, /^bearer /i);
      assert.deepEqual(body.repository_ids, [101]);
      assert.deepEqual(body.permissions, { contents: "write", pull_requests: "write" });
      return Response.json({
        token: `qr-${++issued}`,
        expires_at: new Date(Date.now() + 3600000).toISOString(),
      });
    }
    assert.match(authorization, /^token qr-\d+$/);
    if (path === "/installation/token") {
      assert.equal(init.method, "DELETE");
      revoked.add(authorization);
      firstRevoked.resolve();
      return new Response(null, { status: 204 });
    }
    // The losing writer retries after the winner has finished and revoked its token.
    if (path === "/repos/org/app/git/commits" && body.parents[0] !== "initial")
      await firstRevoked.promise;
    if (revoked.has(authorization))
      return Response.json({ message: "Bad credentials" }, { status: 401 });
    if (path === "/repos/org/app") return Response.json(repository);
    if (path.includes("/pulls/"))
      return Response.json({
        number: Number(path.split("/").at(-1)),
        state: "open",
        base: { repo: repository },
        head: { repo: repository, sha: job.commitSha },
      });
    if (path.endsWith("/git/ref/heads/openci/pr-qr")) {
      const sha = tip;
      if (++reads === 2) bothRead.resolve();
      await bothRead.promise;
      return Response.json({ object: { sha } });
    }
    if (path.includes("/git/commits/")) return Response.json({ tree: { sha: "base" } });
    if (path.endsWith("/git/trees")) return Response.json({ sha: "updated" });
    if (path.endsWith("/git/commits")) {
      const sha = `commit-${parents.size + 1}`;
      parents.set(sha, body.parents[0]);
      return Response.json({ sha });
    }
    if (path.endsWith("/git/refs/heads/openci/pr-qr")) {
      if (parents.get(body.sha) !== tip)
        return Response.json({ message: "Not a fast forward" }, { status: 422 });
      tip = body.sha;
      return Response.json({});
    }
    if (path.endsWith("/comments")) {
      if (init.method === "GET") return Response.json([]);
      comments.push(path);
      return Response.json({});
    }
    assert.fail(path);
  });
  const publish = (number) =>
    new ExecutionGitHub(options).postPullRequestQrCodes(
      { ...job, repositoryId: "101", pullRequestNumber: String(number) },
      "10",
      number,
      [{ url: `https://preview.example.com/${number}`, lang: "en", width: 180, height: 180 }],
      new AbortController().signal,
      (_key, work) => work(async () => {}),
    );
  await Promise.all([publish(7), publish(8)]);
  assert.equal(issued, 2);
  assert.equal(reads, 3);
  assert.deepEqual(comments.sort(), [
    "/repos/org/app/issues/7/comments",
    "/repos/org/app/issues/8/comments",
  ]);
  assert.deepEqual(revoked, new Set(["token qr-1", "token qr-2"]));
});

test("Octokit scopes checkout/check tokens and reconciles a lost check creation response", async (t) => {
  const { privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
    publicKeyEncoding: { type: "spki", format: "pem" },
  });
  const calls = [];
  let created = false;
  const original = globalThis.fetch;
  t.after(() => {
    globalThis.fetch = original;
  });
  globalThis.fetch = async (url, init) => {
    const path = new URL(url).pathname;
    const body = init?.body ? JSON.parse(init.body) : undefined;
    calls.push({ path, method: init.method, body });
    assert.equal(new URL(url).origin, "https://api.github.com");
    if (path.endsWith("/access_tokens"))
      return Response.json({
        token: body.permissions.contents ? "contents-token" : "checks-token",
        expires_at: new Date(Date.now() + 3600000).toISOString(),
        repositories: [{ id: 101, name: "app" }],
        permissions: body.permissions,
        repository_selection: "selected",
      });
    if (path === "/repos/org/app")
      return Response.json({
        id: 101,
        full_name: "org/app",
        owner: { id: 10 },
        default_branch: "team/trunk",
      });
    if (path === "/installation/token") return new Response(null, { status: 204 });
    if (path.includes("/commits/"))
      return Response.json({
        total_count: created ? 1 : 0,
        check_runs: created ? [{ id: 42, external_id: dispatch.runId, app: { id: 1 } }] : [],
      });
    if (path === "/repos/org/app/check-runs" && init.method === "POST") {
      created = true;
      throw new Error("Lost creation response");
    }
    if (path === "/repos/org/app/check-runs/42" && init.method === "PATCH")
      return Response.json({ id: 42 });
    assert.fail(`Unexpected GitHub request: ${path}`);
  };
  const github = new ExecutionGitHub({
    appId: "1",
    privateKey,
    apiBaseUrl: "https://api.github.com",
    baseUrl: "https://github.com",
  });
  const checkout = await github.checkout(job, "10");
  assert.equal(checkout.cloneUrl, "https://github.com/org/app.git");
  assert.equal(checkout.defaultBranch, "team/trunk");
  assert.equal(checkout.token, "contents-token");
  await checkout.revoke();
  await assert.rejects(github.check(job, dispatch));
  const summary =
    "This pull request has merge conflicts. Resolve them and push the updated branch.";
  const done = { ...dispatch, resultAt: new Date().toISOString(), failureSummary: summary };
  assert.equal(await github.check(job, done, "failure"), "42");
  assert.deepEqual(calls.at(-1).body.output, { title: "Pull request checkout failed", summary });
  await github.check(job, { ...done, failureSummary: qrPublicationFailure }, "failure");
  assert.equal(calls.at(-1).body.output.title, "Pull request QR code publication failed");
  await github.check(job, done, "cancelled");
  assert.equal(calls.at(-1).body.output.summary, "Build result: cancelled.");
  assert.equal(calls.filter((call) => call.path === "/repos/org/app/check-runs").length, 1);
  const tokens = calls.filter((call) => call.path.endsWith("/access_tokens"));
  assert.deepEqual(tokens[0].body.repositories, ["app"]);
  assert.deepEqual(tokens[0].body.permissions, { contents: "read" });
  assert.deepEqual(tokens[1].body.permissions, { checks: "write" });
  await assert.rejects(
    github.postPullRequestQrCodes(
      { ...job, pullRequestNumber: "7" },
      "other-account",
      1,
      [{ url: "https://preview.example.com/build", lang: "en", width: 180, height: 180 }],
      new AbortController().signal,
      () => assert.fail("Must verify repository ownership before claiming a comment"),
    ),
    /owner changed/,
  );
  const publishingToken = calls.filter((call) => call.path.endsWith("/access_tokens")).at(-1);
  assert.deepEqual(publishingToken.body.repositories, ["app"]);
  assert.deepEqual(publishingToken.body.permissions, { contents: "write", pull_requests: "write" });
  assert.equal(calls.at(-1).path, "/installation/token");
  await assert.rejects(
    github.postPullRequestResult(
      { ...job, repositoryId: "101", pullRequestNumber: "7" },
      "other-account",
      1n,
      new AbortController().signal,
      () => assert.fail("Unexpected lease"),
      () => assert.fail("Unexpected comment"),
      [],
    ),
    /owner changed/,
  );
  const resultToken = calls.filter((call) => call.path.endsWith("/access_tokens")).at(-1);
  assert.deepEqual(resultToken.body.repository_ids, [101]);
  assert.deepEqual(resultToken.body.permissions, { contents: "read", pull_requests: "write" });
  assert.equal(calls.at(-1).path, "/installation/token");
  await assert.rejects(github.checkout(job, "other-account"), /connected installation/);
  const scoped = { ...job, repositoryId: "101" };
  await (await github.checkout(scoped, "10")).revoke();
  assert.deepEqual(
    calls.filter((call) => call.path.endsWith("/access_tokens")).at(-1).body.repository_ids,
    [101],
  );
  assert.equal(
    calls.filter((call) => call.path.endsWith("/access_tokens")).at(-1).body.repositories,
    undefined,
  );
  await assert.rejects(
    github.checkout({ ...scoped, repositoryId: "102" }, "10"),
    /connected installation/,
  );
  await assert.rejects(
    github.queuedCheck(
      { ...scoped, repositoryId: "102" },
      "scoped",
      null,
      "10",
      new AbortController().signal,
    ),
    /connected installation/,
  );
  await assert.rejects(github.checkout({ ...scoped, repositoryId: "0" }, "10"), /repository ID/);
});

for (const retryCount of [0, 1]) {
  test(`queued checks reconcile lost creation through completion (retry ${retryCount})`, async (t) => {
    const { privateKey } = generateKeyPairSync("rsa", {
      modulusLength: 2048,
      privateKeyEncoding: { type: "pkcs8", format: "pem" },
      publicKeyEncoding: { type: "spki", format: "pem" },
    });
    const queuedJob = { ...job, retryCount };
    const externalId = `build-job:${job.id}:run:1${retryCount ? `:retry:${retryCount}` : ""}`;
    const states = [];
    let posts = 0;
    t.mock.method(globalThis, "fetch", async (url, init) => {
      const path = new URL(url).pathname;
      const body = init?.body ? JSON.parse(init.body) : undefined;
      if (path.endsWith("/access_tokens")) {
        assert.deepEqual(body.permissions, { checks: "write" });
        return Response.json({
          token: "checks-token",
          expires_at: new Date(Date.now() + 3600000).toISOString(),
        });
      }
      if (path === "/repos/org/app")
        return Response.json({ full_name: "org/app", owner: { id: 10 } });
      if (path.includes("/commits/"))
        return Response.json({
          total_count: posts,
          check_runs: posts ? [{ id: 42, external_id: externalId, app: { id: 1 } }] : [],
        });
      if (path === "/repos/org/app/check-runs") {
        posts++;
        states.push(body);
        assert.equal(body.status, "queued");
        assert.equal(body.external_id, externalId);
        throw new Error("lost response");
      }
      assert.equal(path, "/repos/org/app/check-runs/42");
      assert.equal(init.method, "PATCH");
      states.push(body);
      return Response.json({ id: 42 });
    });
    const github = buildGitHub({
      GITHUB_APP_ID: "1",
      GITHUB_APP_PRIVATE_KEY: privateKey,
    });
    const signal = AbortSignal.timeout(10000);
    await assert.rejects(github.queuedCheck(queuedJob, externalId, null, "10", signal));
    const id = await github.queuedCheck(queuedJob, externalId, null, "10", signal);
    assert.equal(id, "42");
    const reserved = { ...dispatch, checkRunId: id, resultAt: new Date().toISOString() };
    await github.check(queuedJob, { ...reserved, checkRunId: null }, "card_required");
    assert.match(
      states.at(-1).output.summary,
      /https:\/\/dashboard\.openci\.org\/billing\?teamId=team/,
    );
    await github.check(queuedJob, reserved);
    await github.check(queuedJob, reserved, "success");
    assert.equal(posts, 1);
    assert.deepEqual(
      states.map((state) => state.status),
      ["queued", "queued", "queued", "in_progress", "completed"],
    );
    assert.equal(states.at(-1).conclusion, "success");
    await github.queuedCheck({ ...queuedJob, status: "CANCELLED" }, externalId, id, "10", signal);
    assert.equal(states.at(-1).conclusion, "cancelled");
    for (const state of states) {
      assert.equal(state.details_url, "https://dashboard.openci.org/runs/job");
    }
    await assert.rejects(
      github.queuedCheck(queuedJob, externalId, id, "99", signal),
      /connected installation/,
    );
  });
}

test("check details respect the deployment dashboard and encode the job ID as one segment", async (t) => {
  const jobWithLegacyId = { ...job, id: "job/1?#(matrix)" };
  const reserved = { ...dispatch, checkRunId: "42" };
  for (const [environment, expected] of [
    [
      {
        OPENCI_DASHBOARD_ORIGIN: "https://ci.example",
        BILLING_DASHBOARD_ORIGIN: "https://billing.example",
      },
      "https://ci.example/runs/job%2F1%3F%23%28matrix%29",
    ],
    [
      { BILLING_DASHBOARD_ORIGIN: "https://billing.example" },
      "https://billing.example/runs/job%2F1%3F%23%28matrix%29",
    ],
    [{ OPENCI_SELF_HOSTED: "true" }, undefined],
    [{ OPENCI_DASHBOARD_ORIGIN: "http://ci.example" }, undefined],
  ]) {
    const github = buildGitHub({
      GITHUB_APP_ID: "1",
      GITHUB_APP_PRIVATE_KEY: "fixture",
      ...environment,
    });
    const request = t.mock.fn(async () => ({}));
    t.mock.method(github, "client", async () => ({ request }));
    await github.check(jobWithLegacyId, reserved);
    assert.equal(request.mock.calls[0].arguments[1].details_url, expected);
  }
});

test("PR execution revalidates repository IDs and pinned SHA with a separate revoked read token", async (t) => {
  const { privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
    publicKeyEncoding: { type: "spki", format: "pem" },
  });
  const repository = { id: 101, full_name: "org/app", owner: { id: 10 }, fork: true };
  const trusted = {
    number: 7,
    state: "open",
    merged: false,
    mergeable: true,
    merge_commit_sha: "c".repeat(40),
    head: { repo: repository, sha: job.commitSha, ref: "feature/context" },
    base: { repo: repository, sha: "b".repeat(40), ref: "develop" },
  };
  const prJob = { ...job, pullRequestNumber: "7", isForkPullRequest: false };
  let pullRequest = trusted;
  let repo = repository;
  let apiStatus = 200;
  const calls = [];
  const original = globalThis.fetch;
  t.after(() => {
    globalThis.fetch = original;
  });
  globalThis.fetch = async (url, init) => {
    const path = new URL(url).pathname;
    calls.push(path);
    assert.equal(new URL(url).origin, "https://api.github.com");
    assert.equal(init.redirect, "error");
    if (path.endsWith("/access_tokens")) {
      const body = JSON.parse(init.body);
      assert.deepEqual(body.repositories, ["app"]);
      assert.deepEqual(body.permissions, { pull_requests: "read", contents: "read" });
      return Response.json({
        token: "pr-read-token",
        expires_at: new Date(Date.now() + 3600000).toISOString(),
        repositories: [repository],
        permissions: body.permissions,
        repository_selection: "selected",
      });
    }
    assert.equal(init.headers.authorization, "token pr-read-token");
    if (path === "/repos/org/app") return Response.json(repo);
    if (path === "/repos/org/app/pulls/7") return Response.json(pullRequest, { status: apiStatus });
    if (decodeURIComponent(path) === "/repos/org/app/git/ref/heads/develop")
      return Response.json({
        ref: "refs/heads/develop",
        object: { type: "commit", sha: trusted.base.sha },
      });
    if (path === `/repos/org/app/git/commits/${trusted.merge_commit_sha}`)
      return Response.json({
        sha: trusted.merge_commit_sha,
        parents: [{ sha: trusted.base.sha }, { sha: trusted.head.sha }],
      });
    if (path === "/installation/token") return new Response(null, { status: 204 });
    assert.fail(`Unexpected request: ${path}`);
  };
  const github = new ExecutionGitHub({
    appId: "1",
    privateKey,
    apiBaseUrl: "https://api.github.com",
    baseUrl: "https://github.com",
  });
  assert.deepEqual(await github.resolveCheckout(job, "10"), pushCheckout);
  assert.equal(calls.length, 0, "Push jobs do not need a PR token");
  for (const branch of [undefined, null, "", " "]) {
    await assert.rejects(github.resolveCheckout({ ...job, branch }, "10"), /Missing push branch/);
  }
  for (const pullRequestNumber of [undefined, "", "0", "-1", "1.5", "9007199254740992"]) {
    await assert.rejects(github.resolveCheckout({ ...job, pullRequestNumber }, "10"));
  }
  assert.equal(calls.length, 0, "Invalid/missing PR metadata must not mint tokens");
  assert.equal((await github.resolveCheckout(prJob, "10")).checkoutSha, trusted.merge_commit_sha);
  assert.equal(calls.at(-1), "/installation/token");
  const forkJob = { ...prJob, isForkPullRequest: true };
  await assert.rejects(github.resolveCheckout(forkJob, "10"), /Untrusted pull request source/);
  pullRequest = {
    ...trusted,
    head: { ...trusted.head, repo: { ...repository, id: 999, fork: false } },
  };
  await assert.rejects(github.resolveCheckout(prJob, "10"), /Untrusted pull request source/);
  assert.equal((await github.resolveCheckout(forkJob, "10")).checkoutSha, trusted.merge_commit_sha);
  assert.equal(calls.at(-1), "/installation/token");
  await assert.rejects(github.postPullRequestQrCodes(forkJob), /cannot publish/);
  await assert.rejects(github.postPullRequestComment(forkJob), /cannot publish/);
  await assert.rejects(github.postPullRequestResult(forkJob), /cannot publish/);
  for (const badPr of [
    { ...trusted, head: { ...trusted.head, ref: undefined } },
    { ...trusted, head: { ...trusted.head, ref: "" } },
    { ...trusted, head: { ...trusted.head, repo: null } },
    { ...trusted, head: { sha: job.commitSha } },
    { ...trusted, head: { ...trusted.head, repo: { id: "101" } } },
    { ...trusted, base: { repo: { ...repository, id: 999 } } },
    { ...trusted, base: { repo: null } },
    { ...trusted, number: 8 },
  ]) {
    pullRequest = badPr;
    await assert.rejects(github.resolveCheckout(prJob, "10"), /Untrusted pull request/);
    assert.equal(calls.at(-1), "/installation/token", "Rejecting a PR must also revoke its token");
  }
  pullRequest = trusted;
  for (const badRepo of [
    { ...repository, owner: { id: 11 } },
    { ...repository, full_name: "other/app" },
    { ...repository, id: "101" },
  ]) {
    repo = badRepo;
    await assert.rejects(github.resolveCheckout(prJob, "10"), /Untrusted pull request/);
    assert.equal(calls.at(-1), "/installation/token");
  }
  repo = repository;
  for (const status of [403, 404, 500]) {
    apiStatus = status;
    await assert.rejects(github.resolveCheckout(prJob, "10"));
    assert.equal(calls.at(-1), "/installation/token");
  }
});
