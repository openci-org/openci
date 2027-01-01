import { generateKeyPairSync } from "node:crypto";
import { headers, userId } from "../_shared/auth.ts";
import { database } from "../_shared/database.ts";

const sql = database(
  Deno.env.get("TEAM_SECRETS_DB_URL"),
  "genuineci_secret_writer",
);
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;

function failure(status: number, error: string) {
  return Response.json({ error }, { headers, status });
}

export async function handle(request: Request) {
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (request.method !== "POST") return failure(405, "invalid_request");
  try {
    const user = await userId(request);
    if (!user) return failure(401, "unauthenticated");
    const body = await request.json().catch(() => null);
    if (body?.action === "generateCertificateKey") {
      if (
        typeof body.team_id !== "string" || !uuid.test(body.team_id) ||
        Object.keys(body).length !== 2
      ) return failure(400, "invalid_request");
      // This setup action must never rotate an existing signing key. A
      // concurrent create is rejected by the team's unique name constraint.
      body.action = "create";
      body.name = "OPENCI_GENERATED_IOS_CERTIFICATE_PRIVATE_KEY";
      body.value = generateKeyPairSync("rsa", {
        modulusLength: 2048,
        publicKeyEncoding: { type: "spki", format: "pem" },
        privateKeyEncoding: { type: "pkcs8", format: "pem" },
      }).privateKey;
    }
    const { action, team_id, id, name, value } = body ?? {};
    if (
      !["create", "update", "delete"].includes(action) ||
      typeof team_id !== "string" || !uuid.test(team_id) ||
      Object.keys(body).some((key) =>
        !["action", "team_id", "id", "name", "value"].includes(key)
      ) ||
      (action === "create"
        ? id !== undefined
        : typeof id !== "string" || !uuid.test(id)) ||
      (action === "delete" && (name !== undefined || value !== undefined))
    ) return failure(400, "invalid_request");
    if (
      action !== "delete" && (typeof name !== "string" || name.includes("\0"))
    ) {
      return failure(400, "invalid_name");
    }
    if (
      value !== undefined &&
      (typeof value !== "string" || value.includes("\0") ||
        new TextEncoder().encode(value).length > 65536)
    ) return failure(400, "invalid_value");

    const [row] = await sql`select private.manage_team_secret(
      ${user},${team_id},${action},${id ?? null},${name ?? null},${
      value ?? null
    }) as id`;
    return Response.json({ id: row.id }, { headers });
  } catch (error) {
    // Never forward a database error, its bound parameters or the request body.
    if (error instanceof Error && "code" in error) {
      if (error.code === "42501") return failure(403, "forbidden");
      if (error.code === "54000" && error.message === "team_limit") {
        return failure(409, "team_limit");
      }
      if (error.code === "23505") return failure(409, "duplicate_name");
      if (
        error.code === "22023" &&
        ["invalid_name", "invalid_value", "invalid_request"].includes(
          error.message,
        )
      ) {
        return failure(400, error.message);
      }
    }
    return failure(503, "unavailable");
  }
}
if (import.meta.main) Deno.serve(handle);
