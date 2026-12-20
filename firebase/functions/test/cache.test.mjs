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
  workflowFileName: "dashboard/dashboard_e2e.dart",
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
const otherPR = { ...job, pullRequestNumber: "8", commitSha: "c".repeat(40) };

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

test("a different PR on the same base branch restores the same Android base APK", () => {
  const first = issue();
  const second = issue({ source: otherPR, secrets: [...references].reverse() });
  const saved = objectPath(first, apkKey, "save");
  assert.equal(objectPath(second, apkKey), saved);
  assert.notEqual(objectPath(second, apkKey.slice(0, -1) + "c"), saved);
  assert.notEqual(first.token, second.token);
  assert.notEqual(first.token, cache.token(dispatch, otherPR, scope(first)));
  assert.notEqual(first.token, cache.token(dispatch, job, scope(second)));
});

test("the bearer binds both scopes and single-scope sessions remain valid", () => {
  const first = issue();
  const [pr, apk] = scope(first).split(".");
  const other = scope(issue({ baseBranch: "release" }));
  assert.ok(validCacheScope(scope(first)));
  assert.ok(validCacheScope(pr));
  assert.notEqual(first.token, cache.token(dispatch, job, pr));
  assert.notEqual(first.token, cache.token(dispatch, job, other));
  for (const invalid of [null, [pr], pr + ".", pr + "/" + apk, scope(first) + "." + apk]) {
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
  ]) {
    assert.equal(objectPath(first, key), objectPath(legacy, key));
    assert.notEqual(objectPath(first, key), objectPath(second, key));
  }
  assert.notEqual(objectPath(first, apkKey), objectPath(legacy, apkKey));
});

test("Android base APKs stay isolated by repository, workflow, target and secret versions", () => {
  const saved = objectPath(issue(), apkKey, "save");
  for (const change of [
    { teamId: "other" },
    { installationId: "21" },
    { repositoryId: "99" },
    { githubBaseUrl: "https://github.example" },
    { workflowFileName: "other.dart" },
    { runsOn: "macos-latest" },
  ]) {
    assert.notEqual(objectPath(issue({ source: { ...otherPR, ...change } }), apkKey), saved);
  }
  assert.notEqual(objectPath(issue({ baseBranch: "release" }), apkKey), saved);
  assert.notEqual(objectPath(issue({ server: workflowCache("other", raw) }), apkKey), saved);
  assert.notEqual(objectPath(issue({ secrets: [] }), apkKey), saved);
  const rotated = [
    references[0],
    { ...references[1], secretVersionPath: "projects/demo/secrets/api/versions/6" },
  ];
  assert.notEqual(objectPath(issue({ secrets: rotated }), apkKey), saved);
});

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
