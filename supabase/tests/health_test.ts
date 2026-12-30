import assert from "node:assert/strict";

const url = "http://127.0.0.1:54321/functions/v1/health";

Deno.test("GET health returns ok without credentials", async () => {
  const response = await fetch(url);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { status: "ok" });
});

Deno.test("HEAD health returns no body", async () => {
  const response = await fetch(url, { method: "HEAD" });
  assert.equal(response.status, 200);
  assert.equal(await response.text(), "");
});

Deno.test("POST health lists the allowed methods", async () => {
  const response = await fetch(url, { method: "POST" });
  await response.body?.cancel();
  assert.equal(response.status, 405);
  assert.equal(response.headers.get("allow"), "GET, HEAD");
});
