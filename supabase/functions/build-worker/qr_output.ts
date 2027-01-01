import { positiveId } from "../_shared/github.ts";
import {
  mediaBranch,
  type Repo,
  type Source,
} from "../_shared/github_build.ts";
import type { Exec } from "../_shared/incus.ts";

export const qrDir = "/tmp/genuineci-pr-qr";
export type QrTarget = {
  repo: Repo;
  source: Source;
  path: string;
  name: string;
  runNumber: number;
  hosts: string[];
};

export function qrTarget(
  repo: Repo,
  source: Source,
  path: string,
  name: string,
  runNumber: number,
): QrTarget | undefined {
  if (
    source.forkRepositoryId !== undefined || source.releaseId !== undefined ||
    !positiveId(source.pullNumber) || !source.headBranch ||
    source.branch === mediaBranch || source.headBranch === mediaBranch
  ) return;
  const configured = Deno.env.get("GENUINECI_PR_QR_TARGETS");
  if (!configured) return;
  const scope = [
    repo.appId,
    repo.teamId,
    repo.installationId,
    repo.repositoryId,
    path,
  ].join(":");
  const hosts = JSON.parse(configured)[scope];
  if (hosts === undefined) return;
  if (
    !Array.isArray(hosts) || !hosts.length ||
    !hosts.every((h) =>
      typeof h === "string" && /^(?:[a-z0-9-]+\.)+[a-z]+$/.test(h)
    ) || !positiveId(runNumber)
  ) throw new Error("Invalid PR QR target");
  return { repo, source, path, name, runNumber, hosts };
}

export type Qr = {
  url: string;
  lang: "ja" | "en";
  width: number;
  height: number;
  version?: string;
  buildNumber?: string;
  expiresAt?: string;
};

function parse(
  line: string,
  metadata: string,
  hosts: string[],
  masks: string[],
): Qr {
  const record = /^(en|ja)\t([1-9]\d{0,3})x([1-9]\d{0,3})\t([^\t\r\n]+)\n$/
    .exec(line);
  if (!record || +record[2] > 1000 || +record[3] > 1000) {
    throw new Error("Invalid QR record");
  }
  const url = record[4];
  const link = URL.parse(url);
  // A guest supplies data, never Markdown, a network request or a destination
  // for an authenticated request. Require the exact configured HTTPS host.
  if (
    !link || !hosts.includes(link.hostname) ||
    !url.startsWith("https://" + link.hostname + "/") ||
    url.length > 2331 || /[^!-~]|[<>\\]/u.test(url) || url !== link.href
  ) {
    throw new Error("Invalid QR link");
  }
  const tester = link.hostname === "appdistribution.firebase.google.com";
  if (
    tester &&
    !/^\/testerapps\/1:\d+:(?:ios|android):[a-zA-Z0-9]+\/releases\/[a-zA-Z0-9_-]+(?:\?utm_source=[\w-]+)?$/
      .test(url.slice(link.origin.length))
  ) {
    throw new Error("Invalid App Distribution link");
  }
  const data = JSON.parse(metadata);
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new Error("Invalid QR metadata");
  }
  const qr: Qr = {
    lang: record[1] === "ja" ? "ja" : "en",
    width: +record[2],
    height: +record[3],
    url,
  };
  for (const key of ["version", "buildNumber"] as const) {
    const value = data[key];
    if (value === undefined) continue;
    if (
      typeof value !== "string" || !value || value !== value.trim() ||
      /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(value) ||
      new TextEncoder().encode(value).length > 256
    ) throw new Error("Invalid QR version");
    qr[key] = value;
  }
  const expires = data.expiresAt;
  if (expires !== undefined) {
    if (
      typeof expires !== "string" ||
      !/^(?!0000)\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(?:\d{3})?Z$/.test(
        expires,
      ) ||
      !Number.isFinite(Date.parse(expires)) ||
      new Date(expires).toISOString() !==
        expires.replace(/(\.\d{3})\d{3}Z$/, "$1Z")
    ) {
      throw new Error("Invalid QR expiration");
    }
    qr.expiresAt = expires;
  }
  // The Firebase app ID is part of every tester URL. Do not mistake that
  // public identifier for a credential when it was injected via Vault.
  const appId = tester ? link.pathname.split("/")[2] : undefined;
  const visible = [qr.version, qr.buildNumber, qr.expiresAt];
  if (
    masks.some((value) =>
      value && ((url.includes(value) && value !== appId) ||
        visible.some((field) => field?.includes(value)))
    )
  ) {
    throw new Error("Masked value in QR output");
  }
  return qr;
}

// Compatible with BSD and GNU find. Collect only regular SDK records, never
// forward guest output to logs. All reads run as the workflow user.
export async function readQr(exec: Exec, hosts: string[], masks: string[]) {
  const find = async (args: string[], limit: number) => {
    const decoder = new TextDecoder("utf-8", { fatal: true });
    let result = "", size = 0;
    const code = await exec(["/usr/bin/find", ...args], (stream, bytes) => {
      if (stream !== "stdout") return;
      if ((size += bytes.length) > limit) throw new Error("Oversize QR output");
      result += decoder.decode(bytes, { stream: true });
    });
    if (code !== 0) throw new Error("Cannot read QR output");
    return result + decoder.decode();
  };
  const files = await find([
    qrDir,
    "-maxdepth",
    "2",
    "-name",
    "releases",
    "-prune",
    "-o",
    "!",
    "-type",
    "d",
    "-print0",
  ], 2048);
  if (!files) return [];
  const paths = files.split("\0");
  if (paths.pop() !== "" || paths.length > 16) {
    throw new Error("Invalid QR file list");
  }
  const dirs = new Set<string>();
  for (const path of paths) {
    const dir =
      /^\/tmp\/genuineci-pr-qr\/(qr-\d+-[a-zA-Z0-9_-]+)\/(?:url|metadata\.json)$/
        .exec(path)?.[1];
    if (!dir) throw new Error("Unexpected QR file");
    dirs.add(qrDir + "/" + dir);
  }
  if (dirs.size > 8) throw new Error("Too many QR codes");
  const read = (path: string, limit: number) =>
    find([
      path,
      "-maxdepth",
      "0",
      "-type",
      "f",
      "-exec",
      "/usr/bin/head",
      "-c",
      String(limit + 1),
      "{}",
      ";",
    ], limit);
  const codes = new Map<string, Qr>();
  for (const dir of [...dirs].sort()) {
    const line = await read(dir + "/url", 2345);
    const metadata = dir + "/metadata.json";
    const code = parse(
      line,
      paths.includes(metadata) ? await read(metadata, 2048) : "{}",
      hosts,
      masks,
    );
    codes.set(JSON.stringify(code), code);
  }
  return [...codes.values()];
}
