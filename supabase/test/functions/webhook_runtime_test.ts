import { equal } from "node:assert/strict";
import { route } from "../../runtime/webhook/index.ts";

const webhook = "https://ci.example.test/functions/v1/github-webhook";

Deno.test("Public webhook ingress does not route to private workers", async () => {
  for (const path of ["/build-worker", "/github-builds", webhook + "/extra"]) {
    const request = new Request(new URL(path, webhook), {
      method: "POST",
      headers: { "x-hub-signature-256": "sha256=" + "0".repeat(64) },
    });
    equal((await route(request)).status, 404);
  }
});

Deno.test("Webhook ingress rejects GET and unsigned POST before dispatch", async () => {
  equal((await route(new Request(webhook))).status, 405);
  const request = new Request(webhook, { method: "POST", body: "{}" });
  equal((await route(request)).status, 401);
  equal(request.bodyUsed, false);
});
