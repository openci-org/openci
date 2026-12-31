import { createHash } from "node:crypto";
import { database, env } from "../_shared/database.ts";

type Lease = { scope: string; platform: "android" | "ios" };
type Lookup = (hash: string) => Promise<Lease | undefined>;
const bucket = "genuineci-lightning";
const root = "http://storage:5000/object/";
const maxSize = 256 * 1024 * 1024;
const digest = /^[a-f0-9]{64}$/;
const statusOnly = (status: number) => new Response(null, { status });

// Only Storage receives the service credential. Never proxy guest headers,
// redirects, error bodies, or a path chosen by the guest.
export async function transfer(
  request: Request,
  lookup: Lookup,
  serviceKey: string,
) {
  const method = request.method;
  if (method !== "GET" && method !== "PUT") return statusOnly(405);
  const token = request.headers.get("authorization")?.match(
    /^Bearer ([a-f0-9]{64})$/,
  )?.[1];
  if (!token) return statusOnly(401);
  const lease = await lookup(createHash("sha256").update(token).digest("hex"));
  if (!lease) return statusOnly(403);
  const key = request.headers.get("x-openci-cache-key") ?? "";
  const helper = key.match(/^lightning-helper-v1-([a-f0-9]{64})$/)?.[1];
  const base = lease.platform === "ios"
    ? /^ios-archive-v1-[a-f0-9]{64}$/
    : /^(?:release-apk|apksim-android-x64-debug)-v1-[a-f0-9]{64}$/;
  if (helper ? method !== "GET" : !base.test(key)) return statusOnly(403);
  const path = bucket +
    (helper
      ? "/tools/" + lease.platform + "-" + helper
      : "/bases/" + lease.scope + "-" + key);
  const headers = { authorization: "Bearer " + serviceKey };
  const options = {
    headers,
    redirect: "error" as const,
    signal: request.signal,
  };
  if (method === "GET") {
    const info = await fetch(root + "info/authenticated/" + path, options);
    if (!info.ok) {
      await info.body?.cancel();
      return statusOnly(404);
    }
    const { size, metadata } = await info.json();
    const checksum = metadata?.sha256;
    if (
      !Number.isSafeInteger(size) || size < 1 || size > maxSize ||
      typeof checksum !== "string" || !digest.test(checksum) ||
      (helper && helper !== checksum)
    ) return statusOnly(404);
    const file = await fetch(root + "authenticated/" + path, options);
    if (!file.ok || !file.body) {
      await file.body?.cancel();
      return statusOnly(404);
    }
    return new Response(file.body, {
      headers: {
        "content-type": "application/octet-stream",
        "cache-control": "private, no-store",
        "x-openci-cache-size": String(size),
        "x-amz-meta-sha256": checksum,
      },
    });
  }

  const size = Number(request.headers.get("content-length"));
  const sha256 = request.headers.get("x-amz-meta-sha256") ?? "";
  if (
    !request.body || !Number.isSafeInteger(size) || size < 1 ||
    size > maxSize ||
    request.headers.get("if-none-match") !== "*" || !digest.test(sha256)
  ) return statusOnly(400);
  // Check the size and digest before closing the upload stream. Storage publishes on
  // EOF using a create-only POST. A concurrent writer cannot replace a base.
  const hash = createHash("sha256");
  let bytes = 0;
  const body = request.body.pipeThrough(
    new TransformStream<Uint8Array, Uint8Array>({
      transform(chunk, controller) {
        bytes += chunk.length;
        if (bytes > size) throw new Error("Invalid cache size");
        hash.update(chunk);
        controller.enqueue(chunk);
      },
      flush() {
        if (bytes !== size || hash.digest("hex") !== sha256) {
          throw new Error("Invalid cache file");
        }
      },
    }),
  );
  const upload = await fetch(root + path, {
    ...options,
    method: "POST",
    body,
    headers: {
      ...headers,
      "content-type": "application/octet-stream",
      "x-metadata": btoa(JSON.stringify({ sha256 })),
      "x-upsert": "false",
    },
  });
  // Storage REST reports duplicate objects as a 400 with statusCode "409".
  if (upload.status === 400) {
    const problem = await upload.json().catch(() => null);
    return statusOnly(problem?.code === "KeyAlreadyExists" ? 412 : 503);
  }
  await upload.body?.cancel();
  return statusOnly(upload.ok ? 200 : upload.status === 409 ? 412 : 503);
}

// Bound maintenance to one batch per successful save. Keep pinned tools and
// unfamiliar object names out of the deletion set, even on a shared server.
export async function prune(serviceKey: string, now = Date.now()) {
  const options = {
    headers: {
      authorization: "Bearer " + serviceKey,
      "content-type": "application/json",
    },
    redirect: "error" as const,
    signal: AbortSignal.timeout(5000),
  };
  const list = await fetch(root + "list/" + bucket, {
    ...options,
    method: "POST",
    body: JSON.stringify({
      prefix: "bases/",
      limit: 32,
      sortBy: { column: "created_at", order: "asc" },
    }),
  });
  if (!list.ok) return list.body?.cancel();
  const prefixes: string[] = [];
  for (const { name, created_at } of await list.json()) {
    if (
      /^[a-f0-9]{64}-(?:release-apk|apksim-android-x64-debug|ios-archive)-v1-[a-f0-9]{64}$/
        .test(name) &&
      Date.parse(created_at) < now - 7 * 86400000
    ) prefixes.push("bases/" + name);
  }
  if (!prefixes.length) return;
  const response = await fetch(root + bucket, {
    ...options,
    method: "DELETE",
    body: JSON.stringify({ prefixes }),
  });
  await response.body?.cancel();
}

if (import.meta.main) {
  const sql = database(env("BUILD_CACHE_DB_URL"), "genuineci_cache_reader");
  const lookup: Lookup = async (hash) => {
    const [lease] = await sql<
      Lease[]
    >`select * from private.lookup_build_cache(${hash})`;
    return lease;
  };
  const serviceKey = env("BUILD_CACHE_SERVICE_KEY");
  Deno.serve(async (request) => {
    const response = await transfer(request, lookup, serviceKey).catch(() =>
      statusOnly(503)
    );
    if (request.method === "PUT" && response.ok) {
      await prune(serviceKey).catch(() =>
        console.error("Cache cleanup failed")
      );
    }
    return response;
  });
}
