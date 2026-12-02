import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { test } from "node:test";
import { ExecutionGitHub } from "../../lib/functions/executor/github.js";
import {
  createdSkippedCheckIds,
  reportSkippedCheck,
  reportSkippedChecks,
} from "../../lib/functions/skipped_checks.js";

function fixture(id = "a".repeat(64)) {
  const row = {
    id,
    owner: "org",
    repo: "app",
    workflowName: "CI",
    workflowFileName: "ci.dart",
    commitSha: "a".repeat(40),
    comparisonBaseSha: "b".repeat(40),
    githubBaseUrl: "https://github.com",
    status: "pending",
    leaseOwner: null,
    leaseExpiresAt: null,
    lastError: null,
    checkRunId: null,
    createdAt: String(Math.floor(Date.now() / 1000)),
    webhookTask: { eventType: "push", payload: "{}" },
    connection: {
      status: "active",
      githubAppId: "1",
      githubApiBaseUrl: "https://api.github.com",
      installationId: "2",
      accountId: "10",
    },
  };
  const calls = [];
  const deps = {
    row,
    calls,
    store: {
      async claim(checkId, owner) {
        assert.equal(checkId, row.id);
        if (row.status !== "pending" || row.leaseOwner || row.lastError) return false;
        row.leaseOwner = owner;
        row.leaseExpiresAt = new Date(Date.now() + 300000).toISOString();
        row.lastError = "github_check_reporting_unconfirmed";
        return true;
      },
      async get() {
        return row;
      },
      async complete(_id, owner, checkRunId) {
        assert.equal(row.leaseOwner, owner);
        row.status = checkRunId === null ? "superseded" : "reported";
        row.checkRunId = checkRunId;
        row.leaseOwner = null;
        row.leaseExpiresAt = null;
        row.lastError = null;
      },
      async fail(_id, owner) {
        if (row.status !== "pending" || row.leaseOwner !== owner) return;
        row.status = "failed";
        row.lastError = "github_check_reporting_failed";
        row.leaseOwner = null;
        row.leaseExpiresAt = null;
      },
    },
    async report() {
      calls.push("report");
      return "42";
    },
  };
  return deps;
}

test("only successful committed mutation results can schedule skipped Checks", () => {
  const id = "a".repeat(64);
  assert.deepEqual(createdSkippedCheckIds({ data: { skipped: [{ id }] } }), [id]);
  assert.deepEqual(createdSkippedCheckIds({ data: { skipped: [{ id }] }, errors: [{}] }), []);
  assert.deepEqual(createdSkippedCheckIds({ data: { jobs: [{ id }] } }), []);
  assert.throws(() => createdSkippedCheckIds({ data: { skipped: [{ id: "bad" }] } }));
});

test("concurrent delivery and later redelivery report once", async () => {
  const deps = fixture();
  await Promise.all([reportSkippedCheck(deps.row.id, deps), reportSkippedCheck(deps.row.id, deps)]);
  await reportSkippedCheck(deps.row.id, deps);
  assert.deepEqual(deps.calls, ["report"]);
  assert.equal(deps.row.status, "reported");
});

test("a GitHub failure is recorded once and redelivery does not send again", async () => {
  const deps = fixture();
  deps.report = async () => {
    deps.calls.push("report");
    throw new Error("private HTTP data");
  };
  await assert.rejects(
    reportSkippedCheck(deps.row.id, deps),
    /^Error: Skipped Check publication failed$/,
  );
  await reportSkippedCheck(deps.row.id, deps);
  assert.equal(deps.row.status, "failed");
  assert.equal(deps.row.lastError, "github_check_reporting_failed");
  assert.deepEqual(deps.calls, ["report"]);
});

test("a lost failure write cannot open another attempt after the sender expires", async () => {
  const deps = fixture();
  deps.report = async () => {
    deps.calls.push("report");
    throw new Error("GitHub unavailable");
  };
  deps.store.fail = async () => {
    throw new Error("database unavailable");
  };
  await assert.rejects(reportSkippedCheck(deps.row.id, deps));
  deps.row.leaseExpiresAt = new Date(0).toISOString();
  await reportSkippedCheck(deps.row.id, deps);
  assert.equal(deps.row.lastError, "github_check_reporting_unconfirmed");
  assert.deepEqual(deps.calls, ["report"]);
});

test("a successful GitHub write is never resent if its outcome cannot be saved", async () => {
  const deps = fixture();
  deps.store.complete = async () => {
    throw new Error("database unavailable");
  };
  await assert.rejects(reportSkippedCheck(deps.row.id, deps));
  await reportSkippedCheck(deps.row.id, deps);
  assert.deepEqual(deps.calls, ["report"]);
  assert.equal(deps.row.lastError, "github_check_reporting_unconfirmed");
});

test("a lost completion response does not reset an already reported outcome", async () => {
  const deps = fixture();
  const complete = deps.store.complete;
  deps.store.complete = async (...args) => {
    await complete(...args);
    throw new Error("lost");
  };
  await assert.rejects(reportSkippedCheck(deps.row.id, deps));
  await reportSkippedCheck(deps.row.id, deps);
  assert.deepEqual(deps.calls, ["report"]);
  assert.equal(deps.row.status, "reported");
  assert.equal(deps.row.checkRunId, "42");
});

test("an unavailable row does not prevent the next notification in the event", async () => {
  const deps = fixture();
  const claim = deps.store.claim;
  const firstId = "b".repeat(64);
  deps.store.claim = async (id, owner) => {
    if (id === firstId) throw new Error("database unavailable");
    return claim(id, owner);
  };
  const failures = [];
  await reportSkippedChecks([firstId, deps.row.id], deps, (id) => failures.push(id));
  assert.deepEqual(failures, [firstId]);
  assert.equal(deps.row.status, "reported");
});

test("a lost GitHub create response is not replayed and an existing own Check can be updated", async (t) => {
  const { privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
    publicKeyEncoding: { type: "spki", format: "pem" },
  });
  const deps = fixture();
  const externalId = "skipped-" + deps.row.id;
  const existing = fixture("b".repeat(64));
  const calls = [];
  const original = globalThis.fetch;
  t.after(() => {
    globalThis.fetch = original;
  });
  globalThis.fetch = async (url, init) => {
    const parsed = new URL(url);
    const path = parsed.pathname;
    const body = init.body ? JSON.parse(init.body) : undefined;
    calls.push({ path, method: init.method, body });
    if (path.endsWith("/access_tokens")) {
      assert.deepEqual(body.permissions, { checks: "write" });
      assert.deepEqual(body.repositories, ["app"]);
      return Response.json({
        token: "check-token",
        expires_at: new Date(Date.now() + 3600000).toISOString(),
        permissions: body.permissions,
        repositories: [{ id: 101, name: "app" }],
        repository_selection: "selected",
      });
    }
    if (path === "/repos/org/app") return Response.json({ owner: { id: 10 } });
    if (path.includes("/commits/")) {
      const page = Number(parsed.searchParams.get("page"));
      return Response.json({
        total_count: 101,
        check_runs:
          page === 2
            ? [{ id: 42, external_id: "skipped-" + existing.row.id, app: { id: 1 } }]
            : [{ id: 99, external_id: externalId, app: { id: 999 } }],
      });
    }
    if (path === "/repos/org/app/check-runs" && init.method === "POST") {
      assert.equal(body.head_sha, deps.row.commitSha);
      assert.equal(body.name, "CI");
      assert.equal(body.external_id, externalId);
      assert.equal(body.status, "completed");
      assert.equal(body.conclusion, "skipped");
      assert.equal(body.started_at, body.completed_at);
      throw new Error("Lost creation response");
    }
    if (path === "/repos/org/app/check-runs/42" && init.method === "PATCH")
      return Response.json({ id: 42 });
    assert.fail("Unexpected GitHub request: " + path);
  };
  const github = new ExecutionGitHub({
    appId: "1",
    privateKey,
    apiBaseUrl: "https://api.github.com",
    baseUrl: "https://github.com",
  });
  deps.report = github.skippedCheck.bind(github);
  existing.report = deps.report;
  await assert.rejects(reportSkippedCheck(deps.row.id, deps), /publication failed/);
  const requestsAfterFailure = calls.length;
  await reportSkippedCheck(deps.row.id, deps);
  assert.equal(calls.length, requestsAfterFailure);
  assert.equal(deps.row.status, "failed");
  await reportSkippedCheck(existing.row.id, existing);
  assert.equal(existing.row.checkRunId, "42");
  assert.equal(
    calls.filter((c) => c.path.endsWith("/check-runs") && c.method === "POST").length,
    1,
  );
  assert.equal(calls.filter((c) => c.method === "PATCH").length, 1);
  deps.row.leaseExpiresAt = new Date(Date.now() + 10000).toISOString();
  await assert.rejects(github.skippedCheck(deps.row), /lease expired/);
  assert.equal(calls.filter((c) => c.method === "PATCH").length, 1);
  deps.row.connection.status = "removed";
  await assert.rejects(github.skippedCheck(deps.row), /Invalid skipped Check context/);
});
