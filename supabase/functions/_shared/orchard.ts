import { createHash } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
import { CleanupPending, type Exec } from "./incus.ts";
import { orchardExec } from "./orchard_exec.ts";

interface OrchardConfig {
  origin: string;
  account: string;
  token: string;
  image: string;
  stepSource: string;
  uid: string | null;
  remember: (uid: string) => Promise<void>;
}

const stepFile = "/tmp/genuineci_step.dart";
const dart = "/Users/admin/fvm/default/bin/cache/dart-sdk/bin/dart";
const encode = (s: string) => new TextEncoder().encode(s);

export function orchardVm(
  config: OrchardConfig,
  runId: string,
  owner: string,
  signal: AbortSignal,
  execute = orchardExec,
) {
  const { origin, account, token, image, stepSource } = config;
  const base = new URL(origin);
  if (
    base.origin !== origin ||
    (base.protocol !== "https:" &&
      !(base.protocol === "http:" && base.hostname === "127.0.0.1")) ||
    !account || !token || !image || !stepSource || !runId || !owner
  ) throw new Error("Invalid Orchard configuration");

  // A lost create reply or a deleted team leaves only the private lease.
  // Reconstruct the unique name without publishing the lease credential.
  const suffix = createHash("sha256").update(runId + ":" + owner).digest("hex");
  const name = "genuineci-" + suffix.slice(0, 32);
  const endpoint = new URL("/v1/vms/" + name, base);
  const ws = new URL(endpoint.href + "/exec");
  const authorization = "Basic " + btoa(account + ":" + token);
  let uid = config.uid;

  async function request(method: string, abort: AbortSignal, body?: unknown) {
    const response = await fetch(body ? new URL("/v1/vms", base) : endpoint, {
      method,
      headers: { authorization, "content-type": "application/json" },
      body: JSON.stringify(body),
      redirect: "error",
      signal: AbortSignal.any([abort, AbortSignal.timeout(15000)]),
    });
    if (!response.ok || method === "DELETE") {
      await response.body?.cancel();
      if (response.status === 404 && method !== "POST") return null;
      if (
        method === "POST" && response.status >= 400 && response.status < 500
      ) {
        return null;
      }
      if (response.ok) return null;
      throw new Error(
        "Orchard " + method + " failed (HTTP " + response.status + ")",
      );
    }
    const vm = await response.json();
    if (
      vm.name !== name || vm.os !== "darwin" || vm.runtime !== "tart" ||
      vm.arch !== "arm64" || (!config.uid && vm.image !== image) || !vm.uid ||
      (uid && vm.uid !== uid)
    ) throw new Error("Unexpected Orchard VM");
    uid = vm.uid;
    return vm;
  }

  async function recover() {
    const cleanup = AbortSignal.timeout(45000);
    try {
      if (!await request("GET", cleanup)) return;
      await request("DELETE", cleanup);
      if (await request("GET", cleanup)) throw new Error("VM still exists");
    } catch {
      throw new CleanupPending("Orchard cleanup requires reconciliation");
    }
  }

  async function prepare() {
    const ready = AbortSignal.any([signal, AbortSignal.timeout(180000)]);
    for (;;) {
      const vm = await request("GET", ready);
      if (!vm || vm.status === "failed") {
        throw new Error("Orchard VM failed to boot");
      }
      if (vm.worker) {
        // Only this readiness probe is safe to repeat after a disconnect.
        const probe = AbortSignal.any([ready, AbortSignal.timeout(8000)]);
        const code = await execute(
          ws,
          authorization,
          "/usr/bin/true",
          new Uint8Array(),
          () => {},
          probe,
        )
          .catch(() => null);
        if (code === 0) break;
      }
      await delay(1500, undefined, { signal: ready });
    }
    // The short-lived Dart process passes argv and environment directly to
    // Process.start. No per-VM daemon or job credentials in exec URLs.
    const code = await execute(
      ws,
      authorization,
      "/bin/dd of=" + stepFile,
      encode(stepSource),
      () => {},
      ready,
    );
    if (code !== 0) throw new Error("Cannot prepare Orchard step");
  }

  const exec: Exec = (argv, output, options) =>
    execute(
      ws,
      authorization,
      dart + " " + stepFile,
      encode(JSON.stringify({ argv, ...options })),
      output,
      signal,
    );

  async function run<T>(work: (exec: Exec) => Promise<T>): Promise<T> {
    signal.throwIfAborted();
    try {
      await request("POST", signal, {
        name,
        image,
        os: "darwin",
        runtime: "tart",
        arch: "arm64",
        headless: true,
        cpu: 4,
        memory: 8192,
        resources: {
          "org.cirruslabs.tart-vms": 1,
          "org.cirruslabs.logical-cores": 4,
          "org.cirruslabs.memory-mib": 8192,
        },
      });
    } catch {
      // Don't replay an ambiguous create or touch a conflicting VM. The
      // reaper reconciles by lease name after the controller settles.
      throw new CleanupPending("Orchard create not confirmed");
    }
    // A rejected create (including a name conflict) grants no ownership.
    if (!uid) throw new Error("Orchard create rejected");
    try {
      await config.remember(uid);
      await prepare();
      signal.throwIfAborted();
      return await work(exec);
    } finally {
      await recover();
    }
  }
  return { run, recover };
}
