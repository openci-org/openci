// @deno-types="npm:@types/ws@8.18.2"
import WebSocket from "ws";
import { setTimeout as delay } from "node:timers/promises";

export interface IncusConfig {
  origin: string;
  project: string;
  // Project-restricted Incus bearer credential valid through VM cleanup.
  token: string;
  pool: string;
  profile: string;
  fingerprint: string;
}

export type Output = (stream: "stdout" | "stderr", bytes: Uint8Array) => void;
export type Exec = (
  command: readonly string[],
  output: Output,
  options?: {
    cwd?: string;
    environment?: Record<string, string>;
    stdin?: string;
  },
) => Promise<number>;
type Operation = {
  id: string;
  status_code: number;
  metadata?: { fds?: Record<string, string>; return?: number };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

// The scheduler must retain the lease until a later cleanup succeeds.
export class CleanupPending extends Error {}

export function incusVm(
  config: IncusConfig,
  attemptId: string,
  owner: string,
  signal: AbortSignal,
) {
  const { origin, project, token, pool, profile, fingerprint } = config;
  const base = new URL(origin);
  if (
    base.origin !== origin ||
    (base.protocol !== "https:" &&
      !(base.protocol === "http:" && base.hostname === "127.0.0.1")) ||
    !token || !uuid.test(attemptId) || !uuid.test(owner) ||
    !/^[a-f0-9]{64}$/.test(fingerprint) ||
    ![project, pool, profile].every((s) =>
      /^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/.test(s)
    )
  ) throw new Error("Invalid Incus VM configuration");

  const headers = { Authorization: "Bearer " + token };
  const name = "genuineci-" + attemptId;
  const path = "/instances/" + name;

  function url(route: string) {
    const target = new URL("/1.0" + route, base);
    target.searchParams.set("project", project);
    return target;
  }

  async function request(
    route: string,
    method = "GET",
    body?: unknown,
    abort = signal,
  ) {
    const response = await fetch(url(route), {
      method,
      headers: { ...headers, "Content-Type": "application/json" },
      body: body === undefined ? undefined : JSON.stringify(body),
      redirect: "error",
      signal: AbortSignal.any([abort, AbortSignal.timeout(30000)]),
    });
    if (!response.ok) {
      await response.body?.cancel();
      if (route === path && method === "GET" && response.status === 404) {
        return null;
      }
      throw new Error(
        "Incus " + method + " failed (HTTP " + response.status + ")",
      );
    }
    const result = await response.json();
    if (
      !result.metadata || result.type !== (method === "GET" ? "sync" : "async")
    ) {
      throw new Error("Unexpected Incus response");
    }
    return result.metadata;
  }

  function operationPath(op: Operation) {
    if (!uuid.test(op.id)) throw new Error("Invalid Incus operation");
    return "/operations/" + op.id;
  }

  async function wait(op: Operation, abort = signal) {
    const route = operationPath(op) + "/wait?timeout=20";
    do {
      op = await request(route, "GET", undefined, abort);
    } while (op.status_code >= 100 && op.status_code < 200);
    if (op.status_code !== 200) throw new Error("Incus operation failed");
    return op.metadata;
  }

  const exec: Exec = async (command, output, options) => {
    if (!command[0]) throw new Error("Missing Incus command");
    const op: Operation = await request(path + "/exec", "POST", {
      command,
      cwd: options?.cwd ?? "/home/admin",
      environment: options?.environment,
      interactive: false,
      "wait-for-websocket": true,
    });
    const socket = url(operationPath(op) + "/websocket");
    socket.protocol = base.protocol === "https:" ? "wss:" : "ws:";
    const finished = new AbortController();
    const execution = AbortSignal.any([signal, finished.signal]);
    const channels = connectStreams(
      socket,
      headers,
      op.metadata?.fds,
      output,
      execution,
      options?.stdin,
    );
    try {
      const [metadata] = await Promise.all([wait(op, execution), channels]);
      signal.throwIfAborted();
      const code = metadata?.return;
      if (code === undefined || !Number.isInteger(code) || code < 0) {
        throw new Error("Missing Incus exit code");
      }
      return code;
    } finally {
      // A broken stream also cancels any outstanding HTTP operation wait.
      finished.abort();
    }
  };

  async function run<T>(work: (exec: Exec) => Promise<T>): Promise<T> {
    const storage = await request("/storage-pools/" + pool);
    if (storage.driver !== "zfs") throw new Error("Incus VM pool must use ZFS");
    // A local root device would replace the profile's disk size and bus.
    const { devices } = await request("/profiles/" + profile);
    const root = devices?.root;
    if (root?.type !== "disk" || root.path !== "/" || root.pool !== pool) {
      throw new Error(
        "Incus profile must place the root disk on the configured pool",
      );
    }
    let created = false;
    try {
      await wait(
        await request("/instances", "POST", {
          name,
          type: "virtual-machine",
          start: true,
          profiles: [profile],
          source: { type: "image", fingerprint },
          config: { "user.genuineci.owner": owner, "boot.autostart": "false" },
        }),
      );
      created = true;
      // QEMU can already be running when incus-agent is still starting.
      const ready = AbortSignal.any([signal, AbortSignal.timeout(90000)]);
      while (true) {
        const state = await request(path + "/state", "GET", undefined, ready);
        if (state.status_code === 103 && state.processes > 0) break;
        if (state.status_code === 102 || state.status_code === 112) {
          throw new Error("Incus VM failed to boot");
        }
        await delay(500, undefined, { signal: ready });
      }
      signal.throwIfAborted();
      return await work(exec);
    } finally {
      await cleanup(created);
    }
  }

  async function cleanup(created: boolean) {
    const found = await remove().catch(() => {
      throw new CleanupPending("Incus cleanup requires reconciliation");
    });
    // A POST response can be lost while the create operation is still running.
    if (!created && !found) {
      throw new CleanupPending("Incus create interrupted");
    }
  }

  async function remove() {
    const cleanup = AbortSignal.timeout(60000);
    const vm = await request(path, "GET", undefined, cleanup);
    if (
      vm?.type === "virtual-machine" &&
      vm.config?.["user.genuineci.owner"] === owner
    ) {
      if (vm.status_code !== 102) {
        await wait(
          await request(
            path + "/state",
            "PUT",
            { action: "stop", force: true },
            cleanup,
          ),
          cleanup,
        );
      }
      await wait(await request(path, "DELETE", undefined, cleanup), cleanup);
    }
    return vm !== null;
  }

  // Check operations before the VM to cover an interrupted POST whose VM
  // is not yet visible. A stale worker may also have died during deletion.
  async function recover() {
    const operations: Record<string, {
      class: string;
      status_code: number;
      resources?: { instances?: string[] };
    }[]> = await request("/operations?recursion=1");
    for (const op of Object.values(operations).flat()) {
      if (
        op.class !== "websocket" && op.status_code < 200 &&
        op.resources?.instances?.some(
          (resource) => resource.split("?")[0] === "/1.0" + path,
        )
      ) throw new CleanupPending("Incus operation pending");
    }
    await remove();
  }
  return { run, recover };
}

// Incus sends binary output followed by an empty text frame on each pipe.
// The HTTP operation can finish before the last frame reaches this client.
function connectStreams(
  endpoint: URL,
  headers: Record<string, string>,
  fds: Record<string, string> | undefined,
  output: Output,
  signal: AbortSignal,
  stdin?: string,
) {
  const sockets: WebSocket[] = [];
  return new Promise<void>((resolve, reject) => {
    signal.throwIfAborted();
    signal.addEventListener("abort", () => {
      reject(signal.reason);
      for (const socket of sockets) socket.terminate();
    }, { once: true });
    let pending = 2;
    for (const fd of ["control", "0", "1", "2"]) {
      const secret = fds?.[fd];
      if (!secret) throw new Error("Missing Incus exec channel");
      endpoint.searchParams.set("secret", secret);
      const socket = new WebSocket(endpoint.href, {
        headers,
        handshakeTimeout: 10000,
        followRedirects: false,
        maxPayload: 1024 * 1024,
      });
      sockets.push(socket);
      const fail = () => reject(new Error("Incus exec stream interrupted"));
      socket.on("error", fail);
      if (fd === "0") {
        socket.once("open", () => {
          if (stdin) socket.send(new TextEncoder().encode(stdin));
          socket.send("");
        });
      }
      if (fd !== "1" && fd !== "2") continue;
      let ended = false;
      socket.on("close", () => {
        if (!ended) fail();
      });
      socket.on("message", (data, binary) => {
        if (ended || !(data instanceof Uint8Array)) return fail();
        if (!binary) {
          if (data.length !== 0) return fail();
          ended = true;
          if (--pending === 0) resolve();
          return;
        }
        try {
          output(fd === "1" ? "stdout" : "stderr", data);
        } catch (error) {
          reject(error);
        }
      });
    }
  });
}
