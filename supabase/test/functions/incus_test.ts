import { deepStrictEqual, equal, rejects } from "node:assert/strict";
import { incusVm } from "../../functions/_shared/incus.ts";

type Scenario =
  | "ok"
  | "busy"
  | "conflict"
  | "dropped"
  | "abort"
  | "nonZfs"
  | "wrongPool"
  | "noCode"
  | "operationFailed"
  | "createError";

async function simulate(scenario: Scenario) {
  const attempt = crypto.randomUUID();
  const path = "/1.0/instances/genuineci-" + attempt;
  const controller = new AbortController();
  const sockets = new Map<string, WebSocket>();
  const events: string[] = [];
  const operations = new Map<string, string>();
  const outputs: Record<string, string> = {};
  const command = ["dart", "run", "file with spaces.dart"];
  let owner: string | undefined;
  let probes = 0;
  let error: unknown;
  const sync = (metadata: unknown) => Response.json({ type: "sync", metadata });
  const server = Deno.serve({
    hostname: "127.0.0.1",
    port: 0,
    onListen() {},
    onError(e) {
      error = e;
      return new Response(null, { status: 500 });
    },
  }, async (request) => {
    equal(request.headers.get("authorization"), "Bearer test-token");
    const url = new URL(request.url);
    equal(url.searchParams.get("project"), "ci");
    const route = url.pathname;
    if (route === "/1.0/storage-pools/ci-disk") {
      return sync({ driver: scenario === "nonZfs" ? "dir" : "zfs" });
    }
    if (route === "/1.0/profiles/linux-medium") {
      const pool = scenario === "wrongPool" ? "other" : "ci-disk";
      return sync({
        devices: {
          root: {
            type: "disk",
            path: "/",
            pool,
            size: "80GB",
            "io.bus": "virtio-blk",
          },
        },
      });
    }
    if (route === path && request.method === "GET") {
      return sync({
        type: "virtual-machine",
        status_code: 103,
        config: {
          "user.genuineci.owner": scenario === "conflict" ? "other" : owner,
        },
      });
    }
    if (route === path + "/state" && request.method === "GET") {
      return sync({
        status_code: 103,
        processes: scenario === "busy" && probes++ === 0 ? -1 : 12,
      });
    }
    if (route.startsWith("/1.0/operations/")) {
      const id = route.split("/")[3];
      const action = operations.get(id);
      if (route.endsWith("/wait")) {
        equal(url.searchParams.get("timeout"), "20");
        return sync({
          id,
          status_code: action === "exec" && scenario === "operationFailed"
            ? 400
            : 200,
          metadata: action === "exec" && scenario !== "noCode"
            ? { return: scenario === "busy" ? 0 : 7 }
            : {},
        });
      }
      equal(route, "/1.0/operations/" + id + "/websocket");
      equal(action, "exec");
      const fd = url.searchParams.get("secret")!;
      const { socket, response } = Deno.upgradeWebSocket(request);
      socket.onopen = () => {
        sockets.set(fd, socket);
        if (sockets.size !== 4) return;
        if (scenario === "abort") return controller.abort();
        sockets.get("1")!.send(new TextEncoder().encode("stdout"));
        sockets.get("2")!.send(new TextEncoder().encode("stderr"));
        sockets.get("2")!.send("");
        if (scenario === "dropped") sockets.get("1")!.close();
        else sockets.get("1")!.send("");
      };
      return response;
    }
    const body = request.method === "DELETE" ? {} : await request.json();
    let action: string;
    if (route === "/1.0/instances" && request.method === "POST") {
      equal(body.type, "virtual-machine");
      equal(body.start, true);
      equal(body.name, "genuineci-" + attempt);
      equal(body.devices, undefined);
      equal(body.source.fingerprint, "a".repeat(64));
      deepStrictEqual(body.profiles, ["linux-medium"]);
      owner = body.config["user.genuineci.owner"];
      if (scenario === "conflict") return new Response(null, { status: 409 });
      if (scenario === "createError") {
        return new Response(null, { status: 503 });
      }
      action = "create";
    } else if (route === path + "/exec" && request.method === "POST") {
      deepStrictEqual(body, {
        command,
        cwd: "/home/admin",
        interactive: false,
        "wait-for-websocket": true,
      });
      action = "exec";
    } else if (route === path + "/state" && request.method === "PUT") {
      deepStrictEqual(body, { action: "stop", force: true });
      action = "stop";
    } else {
      equal(route, path);
      equal(request.method, "DELETE");
      action = "delete";
    }
    events.push(action);
    const id = crypto.randomUUID();
    operations.set(id, action);
    return Response.json({
      type: "async",
      metadata: {
        id,
        metadata: { fds: { "0": "0", "1": "1", "2": "2", control: "control" } },
      },
    }, { status: 202 });
  });
  try {
    const result = incusVm(
      {
        origin: "http://127.0.0.1:" + server.addr.port,
        token: "test-token",
        project: "ci",
        pool: "ci-disk",
        profile: "linux-medium",
        fingerprint: "a".repeat(64),
      },
      attempt,
      crypto.randomUUID(),
      AbortSignal.any([controller.signal, AbortSignal.timeout(5000)]),
    ).run(
      (exec) =>
        exec(command, (stream, data) => {
          outputs[stream] = new TextDecoder().decode(data);
        }),
    );
    if (scenario === "ok" || scenario === "busy") {
      equal(await result, scenario === "busy" ? 0 : 7);
      deepStrictEqual(outputs, { stdout: "stdout", stderr: "stderr" });
      if (scenario === "busy") equal(probes, 2);
    } else {
      const expected = {
        nonZfs: /must use ZFS/,
        wrongPool: /root disk/,
        conflict: /HTTP 409/,
        createError: /HTTP 503/,
        dropped: /stream interrupted/,
        noCode: /Missing Incus exit code/,
        operationFailed: /Incus operation failed/,
        abort: /AbortError/,
      };
      await rejects(result, expected[scenario]);
    }
    if (error) throw error;
    deepStrictEqual(
      events,
      scenario === "conflict" || scenario === "nonZfs" ||
        scenario === "wrongPool"
        ? []
        : scenario === "createError"
        ? ["stop", "delete"]
        : ["create", "exec", "stop", "delete"],
    );
  } finally {
    for (const socket of sockets.values()) socket.close();
    await server.shutdown();
  }
}

Deno.test("Incus uses a ZFS VM, streams both pipes and returns the real exit status", () =>
  simulate("ok"));
Deno.test("Wait for incus-agent before executing once", () => simulate("busy"));
Deno.test("Reject non-ZFS storage before creating a VM", () =>
  simulate("nonZfs"));
Deno.test("Reject a profile using another pool before creating a VM", () =>
  simulate("wrongPool"));
Deno.test("Never stop another attempt's VM on name conflict", () =>
  simulate("conflict"));
Deno.test("Reconcile an ambiguous creation response by ownership", () =>
  simulate("createError"));
Deno.test("Do not accept a truncated exec stream", () => simulate("dropped"));
Deno.test("Do not infer success without an exit status", () =>
  simulate("noCode"));
Deno.test("Fail on an unsuccessful Incus operation even with HTTP 200", () =>
  simulate("operationFailed"));
Deno.test("Clean up the VM even after cancellation", () => simulate("abort"));

Deno.test("Recovery waits for an in-flight create and deletes only the owned VM", async () => {
  const attempt = crypto.randomUUID();
  const path = "/1.0/instances/genuineci-" + attempt;
  const owner = crypto.randomUUID();
  const op = crypto.randomUUID();
  let creating = true, deleted = 0, lookup = 0;
  const server = Deno.serve(
    { hostname: "127.0.0.1", port: 0, onListen() {} },
    (request) => {
      const url = new URL(request.url);
      const sync = (metadata: unknown) =>
        Response.json({ type: "sync", metadata });
      if (url.pathname === "/1.0/operations") {
        equal(url.searchParams.get("recursion"), "1");
        return sync(
          creating
            ? {
              running: [{
                class: "task",
                status_code: 103,
                resources: { instances: [path + "?project=ci"] },
              }],
            }
            : {},
        );
      }
      if (url.pathname.endsWith("/wait")) {
        return sync({
          id: op,
          status_code: 200,
        });
      }
      equal(url.pathname, path);
      if (request.method === "DELETE") {
        deleted++;
        return Response.json({ type: "async", metadata: { id: op } }, {
          status: 202,
        });
      }
      lookup++;
      return sync({
        type: "virtual-machine",
        status_code: 102,
        config: { "user.genuineci.owner": owner },
      });
    },
  );
  try {
    const recover = (marker: string) =>
      incusVm(
        {
          origin: "http://127.0.0.1:" + server.addr.port,
          token: "test",
          pool: "pool",
          project: "ci",
          fingerprint: "a".repeat(64),
          profile: "linux",
        },
        attempt,
        marker,
        AbortSignal.timeout(5000),
      ).recover();
    await rejects(recover(owner), /operation pending/);
    equal(lookup, 0);
    creating = false;
    await recover(crypto.randomUUID());
    equal(deleted, 0);
    await recover(owner);
    equal(deleted, 1);
  } finally {
    await server.shutdown();
  }
});
