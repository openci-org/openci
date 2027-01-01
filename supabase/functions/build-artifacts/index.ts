import { createHash } from "node:crypto";
import { headers, userId } from "../_shared/auth.ts";
import { database, env } from "../_shared/database.ts";

type Sql = ReturnType<typeof database>;
type FileRow = {
  id: string;
  name: string;
  bytes: number;
  sha: string;
  ready: boolean;
};
const cors = {
  ...headers,
  "Access-Control-Allow-Headers": headers["Access-Control-Allow-Headers"] +
    ", x-genuineci-sha256",
  "Access-Control-Allow-Methods": "GET, PUT, POST, OPTIONS",
  "Access-Control-Expose-Headers": "x-genuineci-sha256",
};
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const digest = /^[a-f0-9]{64}$/;
const root = "http://storage:5000/object/genuineci-artifacts";
const status = (code: number) =>
  new Response(null, { status: code, headers: cors });
const json = (data: unknown) => Response.json(data, { headers: cors });

export function validAction(data: Record<string, unknown>) {
  const { action, teamId, repository, requestId, sha, size, base, flutter } =
    data;
  if (action === "list") {
    return typeof data.runId === "string" && uuid.test(data.runId);
  }
  if (
    typeof teamId !== "string" || !uuid.test(teamId) ||
    typeof repository !== "string" ||
    !/^[\w.-]{1,100}\/[\w.-]{1,100}$/.test(repository)
  ) return false;
  if (action === "prepare") return true;
  if (typeof requestId !== "string" || !/^[a-f0-9]{32}$/.test(requestId)) {
    return false;
  }
  if (action === "status") return true;
  const path = data.package;
  return (action === "start" || action === "upload") &&
    typeof sha === "string" &&
    digest.test(sha) && typeof size === "number" &&
    Number.isSafeInteger(size) &&
    size > 0 && size <= 129 * 1024 * 1024 && base == null &&
    (flutter == null || (typeof flutter === "string" && flutter.length < 80 &&
      /^\d+\.\d+\.\d+(?:-[0-9a-zA-Z.-]+)?$/.test(flutter))) &&
    typeof path === "string" && path.length <= 1024 &&
    (path === "." || (!/[\\:\p{Cc}]/u.test(path) &&
      path.split("/").every((part) =>
        part && ![".", "..", ".git"].includes(part.toLowerCase())
      )));
}

// Stream directly to the private bucket. Only server-issued random UUIDs reach
// Storage. A duplicate POST may recover an interrupted metadata commit.
export async function put(request: Request, file: FileRow, serviceKey: string) {
  if (
    !request.body ||
    Number(request.headers.get("content-length")) !== file.bytes
  ) return false;
  const hash = createHash("sha256");
  let size = 0;
  const body = request.body.pipeThrough(
    new TransformStream<Uint8Array, Uint8Array>({
      transform(chunk, controller) {
        size += chunk.length;
        if (size > file.bytes) throw new Error("Too large");
        hash.update(chunk);
        controller.enqueue(chunk);
      },
      flush() {
        if (size !== file.bytes || hash.digest("hex") !== file.sha) {
          throw new Error("Invalid file");
        }
      },
    }),
  );
  const options = {
    headers: { authorization: "Bearer " + serviceKey },
    redirect: "error" as const,
    signal: request.signal,
  };
  const upload = await fetch(root + "/" + file.id, {
    ...options,
    method: "POST",
    body,
    headers: {
      ...options.headers,
      "content-type": "application/octet-stream",
      "x-upsert": "false",
      "x-metadata": btoa(JSON.stringify({ sha256: file.sha })),
    },
  });
  if (upload.ok) {
    await upload.body?.cancel();
    return true;
  }
  if (
    upload.status !== 409 &&
    !(upload.status === 400 &&
      (await upload.json().catch(() => null))?.code === "KeyAlreadyExists")
  ) {
    await upload.body?.cancel().catch(() => {});
    return false;
  }
  if (!upload.bodyUsed) await upload.body?.cancel();
  const info = await fetch(
    root.replace("/object/", "/object/info/authenticated/") + "/" + file.id,
    options,
  );
  if (!info.ok) {
    await info.body?.cancel();
    return false;
  }
  const existing = await info.json();
  return existing.size === file.bytes && existing.metadata?.sha256 === file.sha;
}

export async function prune(sql: Sql, serviceKey: string) {
  const rows = await sql`select private.expired_artifacts('{}') as id`;
  if (!rows.length) return;
  const prefixes = rows.map((row) => row.id);
  const response = await fetch(root, {
    method: "DELETE",
    redirect: "error",
    signal: AbortSignal.timeout(5000),
    headers: {
      authorization: "Bearer " + serviceKey,
      "content-type": "application/json",
    },
    body: JSON.stringify({ prefixes }),
  });
  await response.body?.cancel();
  if (response.ok) {
    await sql`select private.expired_artifacts(${prefixes}::uuid[])`;
  }
}

export async function handle(
  request: Request,
  sql: Sql,
  serviceKey: string,
  authenticate = userId,
) {
  if (request.method === "OPTIONS") return status(204);
  if (!["GET", "PUT", "POST"].includes(request.method)) return status(405);
  try {
    const token = request.headers.get("authorization")?.match(
      /^Bearer ([a-f0-9]{64})$/,
    )?.[1];
    const user = token ? null : await authenticate(request);
    if (!user && !token) return status(401);
    if (request.method === "POST") {
      if (!user) return status(403);
      if (Number(request.headers.get("content-length")) > 8192) {
        return status(413);
      }
      const body = await request.json().catch(() => null);
      if (!body || !validAction(body)) return status(400);
      if (body.action === "list") {
        const files =
          await sql`select id,name,bytes,sha,expires_at from private.user_artifacts(
          ${user},${body.runId},null,false) order by name`;
        return json({ files });
      }
      const [result] = await sql`select private.golden_action(${user},${
        sql.json(body)
      }) as data`;
      if (result.data.status === "EXPIRED" && body.action !== "status") {
        return status(409);
      }
      return json(result.data);
    }
    const writing = request.method === "PUT";
    const params = new URL(request.url).searchParams;
    const id = params.get("file");
    const name = params.get("name");
    const bytes = writing
      ? Number(request.headers.get("content-length"))
      : null;
    const checksum = writing ? request.headers.get("x-genuineci-sha256") : null;
    if (
      writing && (!bytes || !Number.isSafeInteger(bytes) || bytes > 268435456 ||
        !checksum || !digest.test(checksum))
    ) return status(400);
    if (token ? id !== null : (!id || !uuid.test(id) || name !== null)) {
      return status(400);
    }
    const [file] = token
      ? await sql<FileRow[]>`select * from private.guest_artifact(
          ${
        createHash("sha256").update(token).digest("hex")
      },${name},${bytes},${checksum})`
      : await sql<
        FileRow[]
      >`select * from private.user_artifacts(${user},null,${id},${writing})`;
    if (!file) return status(403);
    if (writing) {
      if (file.sha !== checksum || file.bytes !== bytes) return status(409);
      if (file.ready) return status(204);
      if (!await put(request, file, serviceKey)) return status(503);
      await sql`select private.complete_artifact(${file.id})`;
      await prune(sql, serviceKey).catch(() =>
        console.error("Artifact cleanup failed")
      );
      return status(201);
    }
    const response = await fetch(
      root.replace("/object/", "/object/authenticated/") + "/" + file.id,
      {
        headers: { authorization: "Bearer " + serviceKey },
        redirect: "error",
        signal: request.signal,
      },
    );
    if (!response.ok || !response.body) {
      await response.body?.cancel();
      return status(response.status === 404 ? 404 : 503);
    }
    return new Response(response.body, {
      headers: {
        ...cors,
        "content-type": "application/octet-stream",
        "content-disposition": "attachment",
        "content-length": String(file.bytes),
        "x-genuineci-sha256": file.sha,
        "x-content-type-options": "nosniff",
      },
    });
  } catch (e) {
    if (e instanceof Error && "code" in e) {
      if (e.code === "42501") return status(403);
      if (e.code === "23505" || e.code === "22023") return status(409);
      if (e.code === "54000") return status(413);
    }
    return status(503);
  }
}

if (import.meta.main) {
  const sql = database(env("BUILD_ARTIFACT_DB_URL"), "genuineci_artifact_api");
  const key = env("BUILD_ARTIFACT_SERVICE_KEY");
  Deno.serve((req) => handle(req, sql, key));
}
