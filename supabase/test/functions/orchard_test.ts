import { deepStrictEqual, equal, rejects, throws } from "node:assert/strict";
import { CleanupPending } from "../../functions/_shared/incus.ts";
import { orchardVm } from "../../functions/_shared/orchard.ts";

Deno.test("Orchard ties exec and deletion to a single leased Tart VM", async () => {
  const abort = new AbortController();
  const original = globalThis.fetch;
  const id = crypto.randomUUID();
  let uid: string | null = null;
  const config = {
    origin: "https://controller.test",
    account: "builder",
    token: "token",
    image: "base-macos",
    stepSource: "dart adapter",
    uid,
    remember(value: string) {
      uid = value;
      return Promise.resolve();
    },
  };
  let instance: Record<string, unknown> | undefined;
  let creates = 0, deletes = 0;
  let rejectDelete = false;
  globalThis.fetch = (input, init) => {
    const url = new URL(String(input));
    equal(url.origin, config.origin);
    equal(
      new Headers(init?.headers).get("authorization"),
      "Basic " + btoa("builder:token"),
    );
    if (init?.method === "POST") {
      creates++;
      if (instance) return Promise.resolve(new Response(null, { status: 409 }));
      const spec = JSON.parse(init.body as string);
      equal(spec.os, "darwin");
      equal(spec.runtime, "tart");
      equal(spec.resources["org.cirruslabs.tart-vms"], 1);
      instance = { ...spec, uid: id, worker: "mac" };
    } else if (instance) {
      equal(url.pathname, "/v1/vms/" + instance.name);
      if (init?.method === "DELETE") {
        if (rejectDelete) {
          return Promise.resolve(new Response(null, { status: 500 }));
        }
        deletes++;
        instance = undefined;
        return Promise.resolve(new Response(null, { status: 204 }));
      }
    }
    return Promise.resolve(
      instance ? Response.json(instance) : new Response(null, { status: 404 }),
    );
  };
  const run = crypto.randomUUID(), owner = crypto.randomUUID();
  const step = {
    argv: ["tool", "$literal"],
    cwd: "/Users/admin",
    environment: { KEY: "sensitive" },
  };
  const machine = (saved = uid) =>
    orchardVm(
      { ...config, uid: saved },
      run,
      owner,
      abort.signal,
      (url, _, command, input) => {
        equal(uid, id);
        equal(url.pathname, "/v1/vms/" + instance!.name + "/exec");
        const data = new TextDecoder().decode(input);
        if (command === "/usr/bin/true") return Promise.resolve(0);
        if (command.startsWith("/bin/dd ")) {
          equal(data, config.stepSource);
          return Promise.resolve(0);
        }
        equal(command.includes("sensitive"), false);
        deepStrictEqual(JSON.parse(data), step);
        return Promise.resolve(11);
      },
    );
  try {
    throws(() =>
      orchardVm(
        { ...config, origin: "http://controller.test" },
        run,
        owner,
        abort.signal,
      )
    );
    const result = await machine().run((exec) =>
      exec(step.argv, () => {}, {
        cwd: step.cwd,
        environment: step.environment,
      })
    );
    equal(result, 11);
    equal(deletes, 1);
    uid = null;
    rejectDelete = true;
    await rejects(machine().run(() => Promise.resolve(0)), CleanupPending);
    rejectDelete = false;
    await rejects(
      machine(null).run(() => Promise.resolve(0)),
      /create rejected/,
    );
    await rejects(machine(crypto.randomUUID()).recover(), CleanupPending);
    equal(deletes, 1);
    config.image = "next-macos";
    await machine().recover();
    await machine().recover();
    equal(deletes, 2);
    equal(creates, 3);
  } finally {
    globalThis.fetch = original;
  }
});
