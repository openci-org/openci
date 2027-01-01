import { deepStrictEqual, equal, rejects } from "node:assert/strict";
import { createHash } from "node:crypto";
import { prune, transfer } from "../../functions/build-cache/index.ts";

const token = "a".repeat(64), scope = "b".repeat(64);
const apk = "release-apk-v1-" + "c".repeat(64);
const debug = "apksim-android-x64-debug-v1-" + "c".repeat(64);
const archive = "ios-archive-v1-" + "d".repeat(64);
const digest = (s: string) => createHash("sha256").update(s).digest("hex");
const sha256 = digest("base");
const helper = "lightning-helper-v1-" + sha256;
const root = "http://storage:5000/object/";
const bucket = "genuineci-lightning/";
const service = "test-storage-key";

function request(key: string, put = false) {
  const headers = new Headers({
    authorization: "Bearer " + token,
    "x-openci-cache-key": key,
  });
  if (put) {
    headers.set("if-none-match", "*");
    headers.set("content-length", "4");
    headers.set("x-amz-meta-sha256", sha256);
  }
  return new Request("https://ci.test/functions/v1/build-cache", {
    headers,
    method: put ? "PUT" : "GET",
    body: put
      ? ReadableStream.from(["ba", "se"]).pipeThrough(new TextEncoderStream())
      : null,
  });
}

function submit(req: Request, platform: "android" | "ios" | null = "android") {
  return transfer(req, (hash) => {
    equal(hash, digest(token));
    return Promise.resolve(platform ? { scope, platform } : undefined);
  }, service);
}

async function storage(mock: typeof fetch, run: () => Promise<void>) {
  const original = globalThis.fetch;
  globalThis.fetch = (url, init) => {
    equal(init?.redirect, "error");
    const headers = new Headers(init?.headers);
    equal(headers.get("authorization"), "Bearer " + service);
    equal(headers.has("x-openci-cache-key"), false);
    return mock(url, init);
  };
  try {
    await run();
  } finally {
    globalThis.fetch = original;
  }
}

Deno.test("Only live leases can read platform-specific bases and read-only helpers", async () => {
  await storage(() => {
    throw new Error("unexpected storage request");
  }, async () => {
    const invalid = new Request(request(apk), { method: "POST" });
    equal((await submit(invalid)).status, 405);
    const anonymous = request(apk);
    anonymous.headers.delete("authorization");
    equal((await submit(anonymous)).status, 401);
    equal((await submit(request(apk), null)).status, 403);
    equal((await submit(request(apk), "ios")).status, 403);
    equal((await submit(request(debug), "ios")).status, 403);
    equal((await submit(request(debug, true), "ios")).status, 403);
    equal((await submit(request(debug.replace("x64", "arm64")))).status, 403);
    equal((await submit(request(debug.slice(0, -1), true))).status, 403);
    equal((await submit(request(archive, true))).status, 403);
    equal((await submit(request(helper, true))).status, 403);
    equal((await submit(request("../" + apk))).status, 403);
    for (
      const [name, value] of [
        ["content-length", "268435457"],
        ["content-length", "0"],
        ["x-amz-meta-sha256", "bad"],
        ["if-none-match", "invalid"],
      ]
    ) {
      const req = request(apk, true);
      req.headers.set(name, value);
      equal((await submit(req)).status, 400);
    }
  });
});

Deno.test("Restore checks private object metadata before streaming only the file", async () => {
  const objects = [
    ["ios", archive, "bases/" + scope + "-" + archive],
    ["ios", helper, "tools/ios-" + sha256],
    ["android", debug, "bases/" + scope + "-" + debug],
    ["android", helper, "tools/android-" + sha256],
  ] as const;
  for (const [platform, key, path] of objects) {
    const calls: string[] = [];
    await storage((url) => {
      calls.push(String(url));
      return Promise.resolve(
        calls.length === 1
          ? Response.json({ size: 4, metadata: { sha256 } })
          : new Response("base", {
            headers: {
              location: "http://storage:5000/private",
              authorization: service,
            },
          }),
      );
    }, async () => {
      const response = await submit(request(key), platform);
      equal(await response.text(), "base");
      equal(response.headers.get("cache-control"), "private, no-store");
      equal(response.headers.get("x-openci-cache-size"), "4");
      equal(response.headers.get("x-amz-meta-sha256"), sha256);
      equal(response.headers.has("authorization"), false);
      equal(response.headers.has("location"), false);
      deepStrictEqual(calls, [
        root + "info/authenticated/" + bucket + path,
        root + "authenticated/" + bucket + path,
      ]);
    });
  }
});

Deno.test("Debug APKs never overwrite a release base with the same digest", async () => {
  const paths: string[] = [];
  await storage(async (url, init) => {
    paths.push(String(url));
    equal(new Headers(init?.headers).get("x-upsert"), "false");
    equal(await new Response(init?.body).text(), "base");
    return new Response(null);
  }, async () => {
    for (const key of [apk, debug]) {
      equal((await submit(request(key, true))).status, 200);
    }
  });
  deepStrictEqual(
    paths,
    [apk, debug].map((key) => root + bucket + "bases/" + scope + "-" + key),
  );
});

Deno.test("Invalid helper digest and private Storage errors stay out of the response", async () => {
  for (
    const info of [
      Response.json({ size: 4, metadata: { sha256: digest("other") } }),
      Response.json({ size: 0, metadata: { sha256 } }),
      new Response("http://storage:5000/ " + service, { status: 403 }),
    ]
  ) {
    await storage((url) => {
      equal(String(url).includes("/info/"), true);
      return Promise.resolve(info);
    }, async () => {
      const response = await submit(request(helper));
      equal(response.status, 404);
      equal(await response.text(), "");
    });
  }
});

Deno.test("Save streams verified bytes to a create-only POST and rejects corrupt uploads", async () => {
  let published = 0;
  await storage(async (url, init) => {
    equal(
      String(url),
      root + bucket + "bases/" + scope + "-" + apk,
    );
    equal(init?.method, "POST");
    equal(init?.body instanceof ReadableStream, true);
    equal(await new Response(init?.body).text(), "base");
    const headers = new Headers(init?.headers);
    equal(headers.get("x-upsert"), "false");
    deepStrictEqual(JSON.parse(atob(headers.get("x-metadata")!)), { sha256 });
    if (++published === 1) return new Response(service);
    if (published === 2) return new Response(null, { status: 409 });
    return Response.json({ code: "KeyAlreadyExists" }, { status: 400 });
  }, async () => {
    for (const status of [200, 412, 412]) {
      const result = await submit(request(apk, true));
      equal(result.status, status);
      equal(await result.text(), "");
    }
    for (
      const [name, value] of [
        ["content-length", "3"],
        ["content-length", "5"],
        ["x-amz-meta-sha256", digest("wrong")],
      ]
    ) {
      const req = request(apk, true);
      req.headers.set(name, value);
      await rejects(submit(req), /Invalid cache (size|file)/);
    }
    equal(published, 3);
  });
});

Deno.test("Pruning removes only expired mobile bases through the Storage API", async () => {
  const old = "2026-12-01T00:00:00Z";
  const now = "2026-12-12T00:00:00Z";
  let deleted = false;
  await storage((url, init) => {
    const body = JSON.parse(String(init?.body));
    if (init?.method === "POST") {
      equal(String(url), root + "list/genuineci-lightning");
      equal(body.prefix, "bases/");
      return Promise.resolve(Response.json([
        { name: scope + "-" + apk, created_at: old },
        { name: scope + "-" + debug, created_at: old },
        { name: scope + "-" + debug.slice(0, -1), created_at: old },
        { name: scope + "-" + archive, created_at: now },
        { name: "../tools/android-" + sha256, created_at: old },
      ]));
    }
    equal(init?.method, "DELETE");
    equal(String(url), root + "genuineci-lightning");
    deepStrictEqual(body.prefixes, [
      "bases/" + scope + "-" + apk,
      "bases/" + scope + "-" + debug,
    ]);
    deleted = true;
    return Promise.resolve(new Response(null));
  }, () => prune(service, Date.parse(now)));
  equal(deleted, true);
});
