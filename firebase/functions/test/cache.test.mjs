import assert from "node:assert/strict";
import { test } from "node:test";
import { validCacheScope, workflowCache } from "../../lib/functions/executor/cache.js";

const config = {
  accountId: "1".repeat(32),
  bucket: "private-cache",
  accessKeyId: "2".repeat(32),
  secretAccessKey: "3".repeat(64),
  tokenKey: "4".repeat(64),
};
const raw = JSON.stringify(config);
const cache = workflowCache("demo-openci", raw);
const job = {
  id: "job",
  teamId: "team",
  installationId: "42",
  repositoryId: "101",
  githubBaseUrl: "https://github.com",
  workflowFileName: "apps/dashboard/integration_test/dashboard_e2e.dart",
  runsOn: "linux-medium",
  pullRequestNumber: "7",
  commitSha: "a".repeat(40),
};
const dispatch = { id: "attempt", executorId: "executor", runId: "run-attempt" };
const references = [
  { name: "TEST", secretVersionPath: "projects/demo/secrets/login/versions/1" },
  { name: "API", secretVersionPath: "projects/demo/secrets/api/versions/5" },
];
function issue({
  source = job,
  attempt = dispatch,
  server = cache,
  secrets = references,
  event = "pull_request",
  baseBranch = "develop",
} = {}) {
  return server.session(
    "https://guest.example/guest",
    attempt,
    source,
    { event, number: Number(source.pullRequestNumber), headSha: source.commitSha, baseBranch },
    secrets,
  );
}
const scope = (session) => new URL(session.url).searchParams.get("scope");
const save = { operation: "save", key: "apk-test_v1:123", size: 120000000, sha256: "a".repeat(64) };
const transfer = (request, deadline = Date.now() + 600000) =>
  cache.transfer(scope(issue()), request, deadline);
const apkKey = "apksim-android-x64-debug-v1-" + "b".repeat(64);
const releaseKey = "release-apk-v1-" + "b".repeat(64);
const iosKey = "ios-archive-v1-" + "b".repeat(64);
const otherPR = { ...job, pullRequestNumber: "8", commitSha: "c".repeat(40) };

function push(branch, { defaultBranch = branch, changes, checkout, secrets = references } = {}) {
  const source = { ...job, pullRequestNumber: null, commitSha: "d".repeat(40), branch, ...changes };
  return cache.session(
    "https://guest.example/guest",
    dispatch,
    source,
    {
      event: "push",
      branch,
      defaultBranch,
      commitSha: source.commitSha,
      checkoutSha: source.commitSha,
      ...checkout,
    },
    secrets,
  );
}

function objectPath(session, key, operation = "restore") {
  const request = operation === "save" ? { ...save, key } : { operation, key };
  const { body } = cache.transfer(scope(session), request, Date.now() + 60000);
  assert.ok(body.url.startsWith(session.redactPrefix));
  return new URL(body.url).pathname;
}

test("cache configuration is optional and rejects invalid endpoints and credentials", () => {
  for (const value of [
    undefined,
    "{",
    "null",
    "{}",
    ...[
      { accountId: "example.org/" },
      { bucket: "../other" },
      { accessKeyId: "bad" },
      { tokenKey: config.secretAccessKey },
    ].map((change) => JSON.stringify({ ...config, ...change })),
  ]) {
    assert.equal(workflowCache("demo", value), undefined);
  }
  assert.equal(issue({ event: "push" }), undefined);
  assert.equal(issue({ source: { ...job, repositoryId: null } }), undefined);
  assert.equal(issue({ source: { ...job, goldenSourceHash: "hash" } }), undefined);
});

test("a new attempt or commit on the same PR reuses the namespace with a new bearer", () => {
  const first = issue();
  const next = issue({
    attempt: { ...dispatch, id: "second" },
    source: { ...job, id: "new", commitSha: "b".repeat(40) },
    secrets: [...references].reverse(),
  });
  assert.equal(scope(first), scope(next));
  assert.notEqual(first.token, next.token);
  assert.equal(first.token, cache.token(dispatch, job, scope(first)));
  assert.doesNotMatch(JSON.stringify(first), /login|versions|TEST/);
  for (const change of [
    { teamId: "other" },
    { installationId: "21" },
    { repositoryId: "99" },
    { pullRequestNumber: "8" },
    { githubBaseUrl: "https://github.example" },
  ]) {
    const source = { ...job, ...change };
    assert.notEqual(scope(first), scope(issue({ source })));
    assert.notEqual(first.token, cache.token(dispatch, source, scope(first)));
  }
  assert.notEqual(scope(first), scope(issue({ server: workflowCache("other", raw) })));
  assert.notEqual(scope(first), scope(issue({ secrets: [] })));
  assert.notEqual(
    scope(first),
    scope(
      issue({
        secrets: [
          references[0],
          { ...references[1], secretVersionPath: "projects/demo/secrets/api/versions/6" },
        ],
      }),
    ),
  );
});

test("a different PR on the same base branch can restore each Android base APK", () => {
  const first = issue();
  const second = issue({ source: otherPR, secrets: [...references].reverse() });
  for (const key of [apkKey, releaseKey]) {
    const saved = objectPath(first, key, "save");
    assert.equal(objectPath(second, key), saved);
    assert.notEqual(objectPath(second, key.slice(0, -1) + "c"), saved);
  }
  assert.notEqual(objectPath(first, apkKey), objectPath(second, releaseKey));
  assert.notEqual(first.token, second.token);
  assert.notEqual(first.token, cache.token(dispatch, otherPR, scope(first)));
  assert.notEqual(first.token, cache.token(dispatch, job, scope(second)));
});

test("only macOS PRs can share iOS archives in the same trust boundary", () => {
  const mac = { ...job, runsOn: "macos-latest" };
  const other = { ...otherPR, runsOn: "macos-latest" };
  const first = issue({ source: mac });
  const second = issue({ source: other, secrets: [...references].reverse() });
  const saved = objectPath(first, iosKey, "save");
  assert.equal(saved, objectPath(second, iosKey));
  assert.ok(validCacheScope(scope(first)));
  assert.notEqual(first.token, second.token);
  const [pr, ios] = scope(first).split(".");
  assert.equal(validCacheScope("push." + ios), false);
  assert.notEqual(cache.token(dispatch, mac, pr), first.token);
  assert.notEqual(cache.token(dispatch, mac, scope(first).replace(".ios-", ".")), first.token);
  for (const key of [
    save.key,
    apkKey,
    releaseKey,
    iosKey + "0",
    iosKey.slice(0, -1),
    iosKey.toUpperCase(),
  ]) {
    assert.notEqual(objectPath(first, key), objectPath(second, key));
  }
  assert.notEqual(saved, objectPath(issue(), iosKey));
  assert.notEqual(objectPath(issue(), iosKey), objectPath(issue({ source: otherPR }), iosKey));
  assert.notEqual(saved, objectPath(issue({ source: other, baseBranch: "main" }), iosKey));
  assert.notEqual(saved, objectPath(issue({ source: other, secrets: [] }), iosKey));
  for (const change of [
    { teamId: "other" },
    { installationId: "43" },
    { repositoryId: "200" },
    { githubBaseUrl: "https://github.example" },
    { workflowFileName: "other.dart" },
    { workflowFileName: "" },
  ]) {
    assert.notEqual(saved, objectPath(issue({ source: { ...other, ...change } }), iosKey));
  }
  assert.equal(push("main", { changes: { runsOn: "macos-latest" } }), undefined);
});

test("the repository default branch and PRs targeting it share only the debug base APK", () => {
  for (const branch of ["main", "develop", "team/trunk"]) {
    const pr = issue({ baseBranch: branch });
    const merged = push(branch, { secrets: [...references].reverse() });
    assert.ok(validCacheScope(scope(merged)));
    assert.equal(objectPath(merged, apkKey), objectPath(pr, apkKey, "save"));
    assert.equal(objectPath(merged, apkKey, "save"), objectPath(pr, apkKey));
    const next = push(branch, { changes: { commitSha: "e".repeat(40) } });
    assert.equal(objectPath(next, apkKey), objectPath(merged, apkKey, "save"));
    assert.notEqual(next.token, merged.token);
    assert.notEqual(objectPath(merged, apkKey), objectPath(issue({ baseBranch: "other" }), apkKey));
    assert.notEqual(objectPath(merged, apkKey), objectPath(push(branch, { secrets: [] }), apkKey));
    assert.notEqual(merged.token, pr.token);
    for (const key of [
      save.key,
      releaseKey,
      iosKey,
      apkKey.slice(0, -1),
      apkKey + ".zip",
      apkKey.toUpperCase(),
    ]) {
      for (const operation of ["restore", "save"]) {
        const request = { ...save, key, operation };
        assert.equal(cache.transfer(scope(merged), request, Date.now() + 60000).status, 403);
      }
    }
  }
});

test("push cache requires a matching default branch, source and Linux workflow", () => {
  for (const options of [
    { defaultBranch: "develop" },
    { defaultBranch: "Main" },
    { checkout: { defaultBranch: undefined } },
    { checkout: { branch: "develop", defaultBranch: "develop" } },
    { checkout: { commitSha: job.commitSha } },
    { checkout: { checkoutSha: job.commitSha } },
    { changes: { tagName: "v1" } },
    { changes: { pullRequestNumber: "7" } },
    { changes: { pullRequestNumber: undefined } },
    { changes: { runsOn: "macos-latest" } },
    { changes: { workflowFileName: "" } },
    { changes: { repositoryId: null } },
    { changes: { goldenSourceHash: "hash" } },
  ]) {
    assert.equal(push("main", options), undefined);
  }
  for (const branch of ["", "refs/tags/main", "refs/heads/main"]) {
    assert.equal(push(branch), undefined);
  }
});

test("the bearer binds both scopes and single-scope sessions remain valid", () => {
  const first = issue();
  const [pr, apk] = scope(first).split(".");
  const other = scope(issue({ baseBranch: "release" }));
  assert.ok(validCacheScope(scope(first)));
  assert.ok(validCacheScope(pr));
  assert.notEqual(first.token, cache.token(dispatch, job, pr));
  assert.notEqual(first.token, cache.token(dispatch, job, other));
  for (const invalid of [
    null,
    [pr],
    pr + ".",
    pr + "/" + apk,
    scope(first) + "." + apk,
    "push",
    "push." + apk + "." + pr,
  ]) {
    assert.equal(validCacheScope(invalid), false);
  }
});

test("ordinary file keys, including lookalikes, keep their existing PR paths", () => {
  const first = issue();
  const second = issue({ source: otherPR });
  const legacy = issue({ source: { ...job, runsOn: "macos-latest" } });
  for (const key of [
    save.key,
    apkKey.slice(0, -1),
    apkKey + "0",
    apkKey + ".zip",
    apkKey.toUpperCase(),
    releaseKey.slice(0, -1),
    releaseKey + "0",
    releaseKey + ".zip",
    releaseKey.toUpperCase(),
    releaseKey.replace("v1-", "v2-"),
  ]) {
    assert.equal(objectPath(first, key), objectPath(legacy, key));
    assert.notEqual(objectPath(first, key), objectPath(second, key));
  }
  assert.notEqual(objectPath(first, apkKey), objectPath(legacy, apkKey));
  assert.notEqual(objectPath(first, releaseKey), objectPath(legacy, releaseKey));
});

for (const [kind, key] of Object.entries({ debug: apkKey, release: releaseKey })) {
  test(`${kind} bases are isolated by repository, workflow, target and secrets`, () => {
    const saved = objectPath(issue(), key, "save");
    for (const change of [
      { teamId: "other" },
      { installationId: "21" },
      { repositoryId: "99" },
      { githubBaseUrl: "https://github.example" },
      { workflowFileName: "other.dart" },
      { runsOn: "macos-latest" },
    ]) {
      assert.notEqual(objectPath(issue({ source: { ...otherPR, ...change } }), key), saved);
    }
    assert.notEqual(objectPath(issue({ baseBranch: "release" }), key), saved);
    assert.notEqual(objectPath(issue({ server: workflowCache("other", raw) }), key), saved);
    assert.notEqual(objectPath(issue({ secrets: [] }), key), saved);
    const rotated = [
      references[0],
      { ...references[1], secretVersionPath: "projects/demo/secrets/api/versions/6" },
    ];
    assert.notEqual(objectPath(issue({ secrets: rotated }), key), saved);
  });
}

test("a save signs the exact size, checksum metadata and create-only precondition", () => {
  const { body } = transfer(save);
  assert.equal(body.method, "PUT");
  assert.deepEqual(body.headers, {
    "content-length": "120000000",
    "if-none-match": "*",
    "x-amz-meta-sha256": save.sha256,
  });
  const url = new URL(body.url);
  assert.ok(body.url.startsWith(issue().redactPrefix));
  assert.equal(url.host, config.accountId + ".r2.cloudflarestorage.com");
  assert.match(url.pathname, /^\/private-cache\/v1\/[a-f0-9]{64}\/[a-f0-9]{64}$/);
  assert.equal(
    url.searchParams.get("X-Amz-SignedHeaders"),
    "content-length;host;if-none-match;x-amz-meta-sha256",
  );
  assert.equal(url.searchParams.get("X-Amz-Expires"), "120");
  assert.match(url.searchParams.get("X-Amz-Signature"), /^[a-f0-9]{64}$/);
  for (const value of [config.secretAccessKey, config.tokenKey, save.key, issue().token])
    assert.ok(!body.url.includes(value));
  const { body: restore } = transfer({ operation: "restore", key: save.key }, Date.now() + 15000);
  assert.equal(restore.method, "GET");
  assert.deepEqual(restore.headers, {});
  const get = new URL(restore.url);
  assert.equal(get.pathname, url.pathname);
  assert.ok(Number(get.searchParams.get("X-Amz-Expires")) <= 15);
  assert.notEqual(new URL(transfer({ ...save, key: "another" }).body.url).pathname, url.pathname);
});

test("rejects invalid keys, uploads beyond 256 MiB and expired deadlines", () => {
  for (const change of [
    { operation: "delete" },
    { key: "../another" },
    { key: "" },
    { key: "a".repeat(257) },
    { size: 0 },
    { size: "1" },
    { size: 0.5 },
    { size: 256 * 1024 * 1024 + 1 },
    { sha256: "invalid" },
    { sha256: null },
  ])
    assert.equal(transfer({ ...save, ...change }).status, 400);
  assert.equal(transfer(save, Date.now() - 1).status, 410);
});
