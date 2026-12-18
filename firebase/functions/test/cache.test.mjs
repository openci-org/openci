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
  assert.ok(workflowCache("demo", raw));
});
