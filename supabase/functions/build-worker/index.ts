import { database, env } from "../_shared/database.ts";
import { incusVm } from "../_shared/incus.ts";
import { type Claim, runBuild } from "./build.ts";

export async function handle(request: Request) {
  if (request.method !== "POST") return new Response(null, { status: 405 });
  const token = request.headers.get("authorization")?.match(
    /^Bearer ([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/,
  )?.[1];
  if (!token) return new Response(null, { status: 401 });
  const sql = database(
    Deno.env.get("BUILD_WORKER_DB_URL"),
    "genuineci_build_worker",
  );
  try {
    const config = {
      origin: env("INCUS_ORIGIN"),
      project: env("INCUS_PROJECT"),
      token: env("INCUS_TOKEN"),
      pool: env("INCUS_POOL"),
      profile: env("INCUS_PROFILE"),
      fingerprint: env("INCUS_IMAGE_FINGERPRINT"),
    };
    const masks = JSON.parse(Deno.env.get("BUILD_LOG_SECRETS") ?? "[]");
    if (
      !Array.isArray(masks) ||
      !masks.every((v) => typeof v === "string" && v.length > 0)
    ) {
      throw new Error("Invalid log masks");
    }
    const [claim] = await sql<
      Claim[]
    >`select * from private.claim_build(${token})`;
    if (claim) {
      await runBuild(
        sql,
        claim,
        (signal) => incusVm(config, claim.run_id, claim.owner, signal),
        masks,
      );
    }
    return new Response(null, { status: 204 });
  } catch (error) {
    if (error instanceof Error && "code" in error && error.code === "42501") {
      return new Response(null, { status: 401 });
    }
    // Never log credentials, connection strings, argv or raw API errors.
    console.error(
      "Build worker failed",
      error instanceof Error ? error.name : "unknown",
    );
    return new Response(null, { status: 503 });
  } finally {
    await sql.end({ timeout: 2 });
  }
}
if (import.meta.main) Deno.serve(handle);
