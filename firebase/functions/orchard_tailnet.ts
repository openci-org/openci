import { spawn, type ChildProcess } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { rm } from "node:fs/promises";
import { get, type Agent } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { HttpsProxyAgent } from "https-proxy-agent";

export type OrchardTransport = (
  signal?: AbortSignal,
) => Promise<{ agent: Agent; servername: string }>;
type Role = "dispatch" | "executor" | "recovery";
type Config = { clientId: string; servername: string; tag: string; role: Role };
type Daemon = {
  socket: string;
  home: string;
  login?: ChildProcess;
  ready?: Promise<void>;
};

const proxy = "http://127.0.0.1:1055";
const binary = (name: string) => join(__dirname, "orchard-bin", name);
let daemon: Daemon | undefined;

function processOptions(home: string) {
  return {
    env: { HOME: home, PATH: "/usr/bin:/bin", GOMEMLIMIT: "64MiB" },
    stdio: "ignore" as const,
  };
}

function start(): Daemon {
  if (daemon) return daemon;
  const home = mkdtempSync(join(tmpdir(), "orchard-tailnet-"));
  const socket = join(home, "tailscaled.sock");
  const child = spawn(
    binary("tailscaled"),
    [
      "--tun=userspace-networking",
      "--state=mem:",
      `--statedir=${home}`,
      `--socket=${socket}`,
      "--outbound-http-proxy-listen=127.0.0.1:1055",
      "--no-logs-no-support",
    ],
    processOptions(home),
  );
  const instance: Daemon = { socket, home };
  daemon = instance;
  const clear = () => {
    instance.login?.kill();
    if (daemon === instance) daemon = undefined;
    void rm(home, { recursive: true, force: true }).catch(() => {});
  };
  child.once("error", clear).once("exit", clear);
  return instance;
}

async function nodeStatus(socketPath: string) {
  const reply = await new Promise<import("node:http").IncomingMessage>((resolve, reject) => {
    get(
      {
        socketPath,
        host: "local-tailscaled.sock",
        path: "/localapi/v0/status?peers=false",
        signal: AbortSignal.timeout(2000),
      },
      resolve,
    ).once("error", reject);
  });
  if (reply.statusCode !== 200) {
    reply.resume();
    throw new Error("Tailnet status unavailable");
  }
  const parts: Buffer[] = [];
  let bytes = 0;
  for await (const part of reply) {
    bytes += part.length;
    if (bytes > 1024 * 1024) {
      reply.destroy();
      throw new Error("Invalid tailnet status");
    }
    parts.push(part);
  }
  return JSON.parse(Buffer.concat(parts).toString("utf8")) as {
    BackendState?: string;
    Self?: { Tags?: string[] };
    TailscaleIPs?: string[];
  };
}

async function connect(instance: Daemon, config: Config) {
  const deadline = performance.now() + 24000;
  while (performance.now() < deadline && daemon === instance) {
    const status = await nodeStatus(instance.socket).catch(() => undefined);
    if (status?.BackendState === "Running") {
      const tags = status.Self?.Tags;
      if (tags?.length !== 1 || tags[0] !== config.tag || !status.TailscaleIPs?.length)
        throw new Error("Unexpected Orchard tailnet identity");
      return;
    }
    if (status?.BackendState === "NeedsMachineAuth")
      throw new Error("Orchard tailnet node awaits approval");
    if (
      !instance.login &&
      (status?.BackendState === "NeedsLogin" || status?.BackendState === "Stopped")
    ) {
      const child = spawn(
        binary("tailscale"),
        [
          `--socket=${instance.socket}`,
          "up",
          `--hostname=openci-orchard-${config.role}`,
          "--shields-up",
          "--accept-dns=false",
          "--accept-routes=false",
          "--timeout=20s",
          `--client-id=${config.clientId}`,
          `--audience=api.tailscale.com/${config.clientId}`,
          `--advertise-tags=${config.tag}`,
        ],
        processOptions(instance.home),
      );
      instance.login = child;
      const clear = () => {
        if (instance.login === child) instance.login = undefined;
      };
      child.once("error", clear).once("exit", clear);
    }
    await delay(250);
  }
  throw new Error("Orchard tailnet connection unavailable");
}

/** Bound the CONNECT negotiation separately from the lifetime of an upgraded guest socket. */
export function orchardProxyAgent(proxyUrl: string, signal?: AbortSignal, timeoutMs = 8000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs).unref();
  const agent = new HttpsProxyAgent(proxyUrl, {
    signal: signal ? AbortSignal.any([signal, controller.signal]) : controller.signal,
  });
  agent.once("proxyConnect", () => clearTimeout(timer));
  return agent;
}

export function orchardTailnetTransport(
  url: string,
  role: Role,
  environment: NodeJS.ProcessEnv,
): OrchardTransport | undefined {
  const value = environment.ORCHARD_TAILNET_CONFIG;
  if (!value) return;
  const settings = JSON.parse(value);
  if (new URL(url).origin !== settings.origin) return;
  const { servername, tag } = settings;
  const clientId = settings.clients?.[role];
  if (
    !environment.ORCHARD_CA_CERT ||
    new URL(url).protocol !== "https:" ||
    typeof clientId !== "string" ||
    !/^[A-Za-z0-9_-]{12,100}$/.test(clientId) ||
    typeof tag !== "string" ||
    !/^tag:[a-z][a-z0-9-]*$/.test(tag) ||
    typeof servername !== "string" ||
    !/^[a-z0-9.-]+\.ts\.net$/.test(servername)
  )
    throw new Error("Invalid Orchard tailnet configuration");
  return async (signal) => {
    signal?.throwIfAborted();
    const instance = start();
    instance.ready ??= connect(instance, { clientId, servername, tag, role }).finally(() => {
      instance.ready = undefined;
    });
    const ready = instance.ready;
    if (signal) {
      await new Promise<void>((resolve, reject) => {
        const abort = () => reject(signal.reason);
        signal.addEventListener("abort", abort, { once: true });
        void ready.then(resolve, reject).finally(() => signal.removeEventListener("abort", abort));
        if (signal.aborted) abort();
      });
    } else await ready;
    signal?.throwIfAborted();
    return { agent: orchardProxyAgent(proxy, signal), servername };
  };
}
