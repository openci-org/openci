import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { test } from "node:test";
import { selfHostedMode } from "../../lib/functions/deployment_mode.js";
import { billingConfig } from "../../lib/functions/billing/config.js";
import { Billing } from "../../lib/functions/billing/service.js";
import { BillingError } from "../../lib/functions/billing/model.js";
import { ExecutionBilling } from "../../lib/functions/executor/billing.js";
import { executeBuild } from "../../lib/functions/executor/execute.js";
import {
  guestBackend,
  guestExecutionName,
  tokenHash,
} from "../../lib/functions/executor/guest_boot.js";
import { guestEvent } from "../../lib/functions/executor/guest_events.js";
import { ExecutionStopped, prQrOutputReady } from "../../lib/functions/executor/model.js";
import { PullRequestCheckoutError } from "../../lib/functions/executor/checkout_error.js";
import { execFileSync } from "node:child_process";

test("self-hosted Functions bind no Stripe secrets but retain team deletion", () => {
  const script = `
    const functions = require('./firebase/lib/functions/core.js');
    console.log(JSON.stringify(Object.fromEntries(Object.entries(functions)
      .map(([name, fn]) => [name, fn.__endpoint.secretEnvironmentVariables ?? []]))));
  `;
  const manifests = JSON.parse(
    execFileSync(process.execPath, ["-e", script], {
      cwd: new URL("../../../", import.meta.url),
      env: { ...process.env, OPENCI_SELF_HOSTED: "true", BILLING_ENABLED: "false" },
      encoding: "utf8",
    }),
  );
  assert.ok(Object.hasOwn(manifests, "teamBilling"));
  assert.ok(Object.hasOwn(manifests, "cleanDeletedTeamCredentials"));
  assert.ok(!JSON.stringify(manifests).includes("STRIPE_"));
});

test("self-hosting is explicit operator configuration, distinct from paused billing", () => {
  assert.equal(selfHostedMode({}), false);
  assert.equal(selfHostedMode({ BILLING_ENABLED: "false" }), false);
  assert.equal(selfHostedMode({ OPENCI_SELF_HOSTED: "true" }), true);
  assert.throws(() => selfHostedMode({ OPENCI_SELF_HOSTED: "yes" }));
  assert.throws(() => billingConfig({ OPENCI_SELF_HOSTED: "true", BILLING_ENABLED: "true" }));
});

test("self-hosted status allows CI but still authorizes teams and rejects purchases", async () => {
  const config = billingConfig({ OPENCI_SELF_HOSTED: "true" });
  const context = { team: { id: "team" }, customer: null, stripe: null, checkout: null };
  const store = {
    async context(teamId, userId) {
      if (teamId !== "team" || userId !== "member")
        throw new BillingError("permission-denied", "forbidden");
      return context;
    },
  };
  const service = new Billing(
    store,
    new Proxy(
      {},
      {
        get() {
          throw new Error("Stripe must not be accessed");
        },
      },
    ),
    config,
  );
  const result = await service.execute("member", { action: "status", teamId: "team" });
  assert.equal(result.canStartCi, true);
  assert.equal(result.billingEnabled, false);
  assert.equal(result.canCheckout, false);
  assert.equal(result.canManageBilling, false);
  await assert.rejects(
    service.execute("outsider", { action: "status", teamId: "team" }),
    /forbidden/,
  );
  for (const action of ["setupCard", "portal"]) {
    await assert.rejects(service.execute("member", { action, teamId: "team" }), /billing_disabled/);
  }
  context.customer = { stripeCustomerId: "existing" };
  await assert.rejects(
    service.execute("member", { action: "status", teamId: "team" }),
    /billing_unavailable/,
  );
});

function executionFixture(selfHosted, contextChange = {}) {
  const calls = [];
  const scripts = [];
  const checkShas = [];
  const outputSecrets = new Map();
  const dispatch = {
    id: "dispatch",
    jobId: "job",
    teamId: "team",
    runId: "run-dispatch",
    vmName: "vm",
    cloudRunJob: "projects/demo-self-hosted/locations/asia-northeast1/jobs/executor",
    executorId: null,
    deadlineAt: new Date(Date.now() + 60000).toISOString(),
  };
  const job = {
    id: "job",
    teamId: "team",
    status: "QUEUED",
    owner: "org",
    repo: "app",
    installationId: "123",
    workflowName: "CI",
    workflowFileName: "ci.dart",
    commitSha: "a".repeat(40),
    pullRequestNumber: null,
    branch: "develop",
    latestRunId: dispatch.runId,
    // Untrusted job fields must never select deployment mode.
    selfHosted: true,
  };
  const state = { dispatch, job, run: { id: dispatch.runId, runNumber: 1 } };
  const dependencies = {
    store: {
      async read() {
        return state;
      },
      async claim(_id, executorId) {
        dispatch.executorId = executorId;
        return true;
      },
      async heartbeat() {
        return true;
      },
      async context() {
        return { team: { id: "team" }, connection: { accountId: "1" }, ...contextChange };
      },
      async configure() {
        calls.push("configure");
        return 1;
      },
      async check() {},
      async vmRequested() {},
      async result(_id, _executorId, outcome, failureSummary) {
        dispatch.outcome = outcome;
        dispatch.failureSummary = failureSummary;
        return true;
      },
      async acquireCleanup(_id, owner) {
        dispatch.cleanupOwner = owner;
        return true;
      },
      async vmDeleted() {},
      async complete() {
        calls.push("complete");
      },
    },
    billing: {
      async period() {
        calls.push("period");
        throw new ExecutionStopped("blocked");
      },
      async admit() {
        throw new Error("Unexpected admission");
      },
      async start() {
        throw new Error("Unexpected metering");
      },
      async heartbeat() {
        throw new Error("Unexpected billing heartbeat");
      },
      async close() {
        calls.push("close");
      },
    },
    github: {
      options: { appId: "1", apiBaseUrl: "https://github.example/api/v3" },
      async resolveCheckout(job) {
        calls.push("verify");
        return job.pullRequestNumber
          ? {
              event: "pull_request",
              number: Number(job.pullRequestNumber),
              headBranch: "feature/context",
              baseBranch: "develop",
              headSha: job.commitSha,
              baseSha: "b".repeat(40),
              checkoutSha: "c".repeat(40),
            }
          : {
              event: "push",
              branch: job.branch,
              commitSha: job.commitSha,
              checkoutSha: job.commitSha,
            };
      },
      async check(job) {
        checkShas.push(job.commitSha);
        return "1";
      },
      async checkout() {
        return { cloneUrl: "https://github.example/org/app.git", token: "test", async revoke() {} };
      },
    },
    orchard: {
      async create() {
        calls.push("create");
      },
      async ready() {},
      async remove() {
        calls.push("remove");
      },
      async exec(_vm, script) {
        calls.push("exec");
        scripts.push(script);
        return 0;
      },
    },
    logs: () => ({
      async start() {},
      async finish() {},
      output(stepId, secrets) {
        outputSecrets.set(stepId, secrets);
        return { write() {}, async flush() {} };
      },
    }),
    async secrets() {
      return {};
    },
    async stopExecution() {},
    configuration: {
      selfHosted,
      cloudRunJob: dispatch.cloudRunJob,
      timeoutSeconds: 60,
      livemode: false,
    },
    report() {},
  };
  return {
    calls,
    scripts,
    checkShas,
    outputSecrets,
    job,
    dependencies,
    dispatch,
    run: () =>
      executeBuild(
        {
          dispatchId: "dispatch",
          jobId: dispatch.jobId,
          executionName: `${dispatch.cloudRunJob}/executions/test`,
        },
        dependencies,
      ),
  };
}

test("one guest attempt separates VM startup, checkout, handoff, workflow and cleanup timings", async (t) => {
  const logger = createRequire(import.meta.url)("firebase-functions/logger");
  const records = [];
  t.mock.method(logger, "info", (message, fields) => {
    if (message === "Build timing") records.push(fields);
  });
  let now = 100;
  t.mock.method(performance, "now", () => now);
  const { job, dispatch, dependencies } = executionFixture(true);
  const id = "34c17966-d7b2-4b83-b7c4-85d981783400";
  const executionName = guestExecutionName(id);
  const token = "a".repeat(64);
  Object.assign(dispatch, {
    id,
    executionName,
    runId: "run-" + id,
    cloudRunJob: guestBackend,
    state: "running",
    checkRunId: "1234",
    createdAt: "2026-01-01T00:00:00Z",
    startedAt: "2026-01-01T00:00:02Z",
  });
  job.latestRunId = dispatch.runId;
  dependencies.configuration.guestApiUrl = "https://example.com/guest";
  dependencies.orchard.create = async () => {
    now += 230;
  };
  dependencies.orchard.ready = async () => {
    now += 9410;
  };
  dependencies.store.prepareGuest = async ({ checkout }) => {
    job.status = "IN_PROGRESS";
    dispatch.guestPhase = "checkout";
    dispatch.guestCheckout = checkout;
    dispatch.guestControlHash = tokenHash(token);
  };
  dependencies.store.beginGuestWorkflow = async () => {
    dispatch.guestPhase = "run_workflow";
  };
  dependencies.secrets = async () => {
    now += 400;
    return { KEY: "never-log-this" };
  };
  dependencies.store.finishGuest = async () => {
    dispatch.resultAt = "2026-01-01T00:01:00Z";
    dispatch.outcome = "success";
    dispatch.state = "finishing";
  };
  const attempt = { dispatchId: id, jobId: job.id };
  await executeBuild({ ...attempt, executionName }, dependencies);
  const send = (event) => guestEvent({ ...attempt, ...event }, "Bearer " + token, dependencies);
  const handoff = await send({ event: "workflow", durationMs: 5100, checkoutSha: job.commitSha });
  assert.equal(handoff.status, 200);
  const finish = { event: "finish", durationMs: 7800, step: "run_workflow", exitCode: 0 };
  assert.equal((await send(finish)).status, 200);
  assert.equal((await send(finish)).status, 200);
  assert.deepEqual(
    records.map((r) => r.phase),
    [
      "claim",
      "verify_checkout",
      "admission",
      "start_check",
      "request_vm",
      "create_vm",
      "wait_for_vm",
      "boot_guest",
      "workflow_handoff",
      "record_result",
      "cleanup",
    ],
  );
  const byPhase = Object.fromEntries(records.map((r) => [r.phase, r]));
  assert.equal(byPhase.claim.reservedAt, dispatch.createdAt);
  assert.equal(byPhase.claim.claimedAt, dispatch.startedAt);
  assert.equal(byPhase.create_vm.durationMs, 230);
  assert.equal(byPhase.wait_for_vm.durationMs, 9410);
  assert.equal(byPhase.workflow_handoff.durationMs, 400);
  assert.equal(byPhase.workflow_handoff.guestStepMs, 5100);
  assert.equal(byPhase.record_result.guestStepMs, 7800);
  assert.equal(byPhase.cleanup.resultAt, dispatch.resultAt);
  for (const r of records) {
    assert.equal(r.runId, dispatch.runId);
    assert.equal(r.checkRunId, dispatch.checkRunId);
    assert.equal(r.jobId, job.id);
    assert.ok(Number.isFinite(Date.parse(r.at)));
  }
  assert.doesNotMatch(
    JSON.stringify(records),
    /never-log-this|guestControlHash|checkoutSha|flutter pub/,
  );
});

test("self-hosted builds run without subscription or usage admission and still release the VM", async () => {
  const f = executionFixture(true);
  await f.run();
  assert.equal(f.dispatch.outcome, "success");
  assert.deepEqual(f.calls, [
    "verify",
    "configure",
    "create",
    "exec",
    "exec",
    "remove",
    "close",
    "complete",
  ]);
});

test("a Linux reservation uses one workspace and provides team secrets to the workflow", async () => {
  const f = executionFixture(true);
  f.job.runsOn = f.dispatch.runsOn = "linux-medium";
  const value = "linux-workflow-test-value";
  f.dependencies.secrets = async (job, checkout) => {
    assert.equal(job, f.job);
    assert.equal(checkout.checkoutSha, job.commitSha);
    return { CI_TEST_SECRET: value };
  };
  await f.run();
  assert.equal(f.dispatch.outcome, "success");
  assert.equal(f.scripts.length, 2);
  assert.ok(!f.scripts[0].includes(value));
  assert.ok(f.scripts[1].includes(`export CI_TEST_SECRET='${value}'`));
  assert.deepEqual(f.outputSecrets.get("run_workflow"), [value]);
  for (const script of f.scripts) {
    assert.match(script, /export HOME=\/home\/admin/);
    assert.ok(
      script.includes('cd "${HOME:?}/openci-build"') || script.includes('cd "$HOME/openci-build"'),
    );
  }
});

function postpaidLinuxFixture(contextChange) {
  const f = executionFixture(false, contextChange);
  f.job.runsOn = f.dispatch.runsOn = "linux-medium";
  f.job.githubBaseUrl = "https://github.com";
  f.job.repositoryId = "12345";
  f.dependencies.billing.period = async () => {
    f.calls.push("period");
    return { periodId: "postpaid-period" };
  };
  f.dependencies.billing.admit = async () => f.calls.push("admit");
  f.dependencies.billing.start = async () => f.calls.push("start");
  f.dependencies.secrets = async () => {
    f.calls.push("secrets");
    return {};
  };
  return f;
}

test("postpaid teams can run and retry Linux workflows on their connected repositories", async () => {
  for (const [teamId, repositoryId, retryCount, runCount] of [
    ["team", "101", 0, "0"],
    ["another-team", "102", 0, "0"],
    ["another-team", "102", 1, "1"],
  ]) {
    const f = postpaidLinuxFixture({ team: { id: teamId } });
    f.job.teamId = f.dispatch.teamId = teamId;
    f.job.repositoryId = repositoryId;
    f.job.retryCount = retryCount;
    f.job.runCount = runCount;
    await f.run();
    assert.equal(f.dispatch.outcome, "success");
    assert.deepEqual(f.calls, [
      "verify",
      "period",
      "admit",
      "configure",
      "start",
      "create",
      "exec",
      "secrets",
      "exec",
      "remove",
      "close",
      "complete",
    ]);
    assert.deepEqual(f.checkShas, [f.job.commitSha, f.job.commitSha]);
  }
});

test("Linux execution requires an active team and repository connection", async () => {
  for (const context of [{ team: null }, { connection: null }]) {
    const f = postpaidLinuxFixture(context);
    await f.run();
    assert.equal(f.dispatch.outcome, "failure");
    assert.ok(!f.calls.includes("period"));
    assert.ok(!f.calls.includes("create"));
    assert.ok(!f.calls.includes("secrets"));
  }
});

test("postpaid Linux jobs require a confirmed card before requesting a VM", async () => {
  const f = postpaidLinuxFixture({ customer: { stripeCustomerId: "cus_1", livemode: false } });
  const billing = new ExecutionBilling({});
  f.dependencies.billing.period = billing.period.bind(billing);
  f.dependencies.verifyCard = async (teamId, livemode) => {
    assert.equal(teamId, "team");
    assert.equal(livemode, false);
    f.calls.push("verifyCard");
    return null;
  };
  await f.run();
  assert.equal(f.dispatch.outcome, "card_required");
  assert.deepEqual(f.calls, ["verify", "verifyCard", "close", "complete"]);
});

test("a manual PR retry passes its verified merge to checkout and runs the workflow on that SHA", async () => {
  const mergeSha = "c".repeat(40);
  const retryMerge = { baseSha: "b".repeat(40), baseBranch: "develop", mergeSha };
  const f = executionFixture(true, { retryMerge });
  f.job.pullRequestNumber = "7";
  f.job.retryCount = 1;
  const contextForJob = f.dependencies.store.context;
  f.dependencies.store.context = (...args) => {
    assert.equal(args[5], f.job.id);
    return contextForJob(...args);
  };
  f.dependencies.github.resolveCheckout = async (job, accountId, signal, previousMerge) => {
    assert.equal(job.pullRequestNumber, "7");
    assert.equal(accountId, "1");
    assert.equal(signal.aborted, false);
    assert.deepEqual(previousMerge, retryMerge);
    return {
      event: "pull_request",
      number: 7,
      headBranch: "feature/context",
      baseBranch: "develop",
      headSha: job.commitSha,
      baseSha: "b".repeat(40),
      checkoutSha: previousMerge.mergeSha,
    };
  };

  await f.run();

  assert.equal(f.dispatch.outcome, "success");
  assert.equal(f.scripts.length, 2);
  assert.ok(f.scripts[0].includes(`git checkout --detach '${mergeSha}'`));
  assert.ok(f.scripts[1].includes("flutter pub run 'openci/ci.dart'"));
  const context = JSON.parse(f.scripts[1].match(/export OPENCI_CONTEXT='([^']+)'/)[1]);
  assert.equal(context.event, "pull_request");
  assert.equal(context.headSha, f.job.commitSha);
  assert.equal(context.checkoutSha, mergeSha);
  assert.deepEqual(f.checkShas, [f.job.commitSha, f.job.commitSha]);
});

test("opted-in PRs publish only after a successful workflow and report publication failures", async () => {
  const url = "https://preview.example.org/build?r=1#install";
  for (const scenario of ["success", "workflow failure", "publication failure"]) {
    const f = executionFixture(true);
    f.job.pullRequestNumber = "7";
    const phases = [];
    f.dependencies.orchard.exec = async (_vm, script, output) => {
      if (script.includes("flutter pub run")) {
        phases.push("workflow");
        return scenario === "workflow failure" ? 1 : prQrOutputReady;
      }
      if (script.includes("/usr/bin/head")) {
        phases.push("read");
        await output("stdout", Buffer.from("ja\t120x120\t" + url + "\n"));
      }
      return 0;
    };
    f.dependencies.store.withPullRequestCommentLease = async (key, signal, work) => {
      assert.equal(key, "test");
      signal.throwIfAborted();
      return work(async () => {});
    };
    f.dependencies.github.postPullRequestQrCodes = async (
      job,
      account,
      runNumber,
      links,
      signal,
      withLease,
    ) => {
      phases.push("publish");
      assert.equal(job, f.job);
      assert.equal(account, "1");
      assert.equal(runNumber, 1);
      assert.deepEqual(links, [{ url, lang: "ja", width: 120, height: 120 }]);
      signal.throwIfAborted();
      await withLease("test", async (renew) => renew());
      if (scenario === "publication failure") throw new Error("private transport failure");
    };
    await f.run();
    assert.deepEqual(
      phases,
      scenario === "workflow failure" ? ["workflow"] : ["workflow", "read", "publish"],
    );
    assert.equal(f.dispatch.outcome, scenario === "success" ? "success" : "failure");
    if (scenario === "publication failure") {
      assert.match(f.dispatch.failureSummary, /could not publish the QR code/);
      assert.doesNotMatch(f.dispatch.failureSummary, /private transport/);
    }
  }
});

test("merge resolution failure completes the check before any build commands run", async () => {
  const f = executionFixture(true);
  f.job.pullRequestNumber = "7";
  f.dependencies.github.resolveCheckout = async () => {
    throw new PullRequestCheckoutError("conflicts");
  };

  await f.run();

  assert.equal(f.dispatch.outcome, "failure");
  assert.match(f.dispatch.failureSummary, /Resolve the conflicts and push/);
  assert.deepEqual(f.scripts, []);
  assert.ok(!f.calls.includes("create"));
  assert.deepEqual(f.checkShas, [f.job.commitSha]);
});

test("unexpected API errors are not published as a failure summary", async () => {
  const f = executionFixture(true);
  f.dependencies.github.resolveCheckout = async () => {
    throw new Error("Authorization: token private-token; request body contains private data");
  };

  await f.run();

  assert.equal(f.dispatch.outcome, "failure");
  assert.equal(f.dispatch.failureSummary, null);
});

for (const selfHosted of [true, false]) {
  test(`stale merge diagnostics stay in operator logs before billing or workflow (selfHosted=${selfHosted})`, async () => {
    const f = executionFixture(selfHosted);
    const diagnostics = {
      attempts: 24,
      elapsedMs: 600000,
      requestId: "ABCD:1234",
      headSha: f.job.commitSha,
      baseSha: "b".repeat(40),
      mergeSha: "c".repeat(40),
      mergeBaseSha: "d".repeat(40),
    };
    const error = new PullRequestCheckoutError("stale_merge", diagnostics);
    f.job.pullRequestNumber = "7";
    f.dependencies.github.resolveCheckout = async () => {
      throw error;
    };
    f.dependencies.secrets = async () => {
      throw new Error("Secrets must not be loaded");
    };
    const reports = [];
    f.dependencies.report = (...args) => reports.push(args);

    await f.run();

    assert.equal(f.dispatch.outcome, "failure");
    assert.equal(f.dispatch.failureSummary, error.message);
    assert.ok(!f.dispatch.failureSummary.includes(diagnostics.requestId));
    assert.deepEqual(reports, [
      ["pull_request_checkout_stale_merge", f.dispatch.id, diagnostics],
      ["execution_failure", f.dispatch.id],
    ]);
    assert.deepEqual(f.scripts, []);
    assert.ok(!f.calls.includes("create"));
    assert.ok(!f.calls.includes("period"));
    assert.deepEqual(f.checkShas, [f.job.commitSha]);
  });
}

test("cloud builds cannot bypass billing with a job field", async () => {
  const f = executionFixture(undefined);
  await f.run();
  assert.equal(f.dispatch.outcome, "blocked");
  assert.ok(f.calls.includes("period"));
  assert.ok(!f.calls.includes("create"));
});

test("self-hosting does not bypass connection validation or existing Stripe accounts", async () => {
  for (const change of [{ connection: null }, { customer: { stripeCustomerId: "existing" } }]) {
    const f = executionFixture(true, change);
    await f.run();
    assert.equal(f.dispatch.outcome, "failure");
    assert.ok(!f.calls.includes("create"));
  }
});

test("a golden snapshot uses the normal VM lifecycle and a secret-free test step", async () => {
  const f = executionFixture(true);
  Object.assign(f.job, {
    goldenSourceHash: "a".repeat(64),
    goldenPackage: "apps/ui",
    workflowFileName: "",
    commitSha: null,
    runsOn: "linux-medium",
  });
  f.dispatch.runsOn = "linux-medium";
  f.dependencies.secrets = () => {
    throw new Error("Golden snapshot requested team secrets");
  };
  let renders = 0;
  f.dependencies.updateGoldens = async (job, dispatch, accountId) => {
    assert.equal(job, f.job);
    assert.equal(dispatch, f.dispatch);
    assert.equal(accountId, "1");
    renders++;
  };
  await f.run();
  assert.equal(f.dispatch.outcome, "success");
  assert.equal(renders, 1);
  assert.deepEqual(f.checkShas, []);
  assert.ok(!f.calls.includes("verify"));
  assert.deepEqual(f.outputSecrets.get("update_goldens"), []);
  assert.ok(
    f.calls.includes("create") && f.calls.includes("remove") && f.calls.includes("complete"),
  );
});
