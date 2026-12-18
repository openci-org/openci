import assert from "node:assert/strict";
import { test } from "node:test";
import { workflowCache } from "../../lib/functions/executor/cache.js";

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
} = {}) {
  return server.session(
    "https://guest.example/guest",
    attempt,
    source,
    { event, number: Number(source.pullRequestNumber), headSha: source.commitSha },
    secrets,
  );
}
const scope = (session) => new URL(session.url).searchParams.get("scope");
const restore = { operation: "restore", key: "apk-test_v1:123" };
const transfer = (request, deadline = Date.now() + 600000) =>
  cache.transfer(scope(issue()), request, deadline);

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

test("a restore signs one object for at most the remaining job time", () => {
  const { body } = transfer(restore);
  assert.equal(body.method, "GET");
  assert.deepEqual(body.headers, {});
  const url = new URL(body.url);
  assert.ok(body.url.startsWith(issue().redactPrefix));
  assert.equal(url.host, config.accountId + ".r2.cloudflarestorage.com");
  assert.match(url.pathname, /^\/private-cache\/v1\/[a-f0-9]{64}\/[a-f0-9]{64}$/);
  assert.equal(url.searchParams.get("X-Amz-Expires"), "120");
  assert.match(url.searchParams.get("X-Amz-Signature"), /^[a-f0-9]{64}$/);
  for (const value of [config.secretAccessKey, config.tokenKey, restore.key, issue().token])
    assert.ok(!body.url.includes(value));
  const get = new URL(transfer(restore, Date.now() + 15000).body.url);
  assert.ok(Number(get.searchParams.get("X-Amz-Expires")) <= 15);
  assert.notEqual(
    new URL(transfer({ ...restore, key: "another" }).body.url).pathname,
    url.pathname,
  );
});

test("rejects invalid keys, operations and expired deadlines", () => {
  for (const change of [
    { operation: "delete" },
    { key: "../another" },
    { key: "" },
    { key: "a".repeat(257) },
  ])
    assert.equal(transfer({ ...restore, ...change }).status, 400);
  assert.equal(transfer(restore, Date.now() - 1).status, 410);
});
