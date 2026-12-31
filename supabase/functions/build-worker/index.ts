import { database, env } from "../_shared/database.ts";
import { incusVm } from "../_shared/incus.ts";
import { orchardVm } from "../_shared/orchard.ts";
import { type Claim, runBuild, type Sql } from "./build.ts";

function machine(sql: Sql, claim: Claim, signal: AbortSignal) {
  const { run_id, owner } = claim;
  if (claim.machine === "macos-latest") {
    return orchardVm(
      {
        origin: env("ORCHARD_ORIGIN"),
        account: env("ORCHARD_ACCOUNT"),
        token: env("ORCHARD_TOKEN"),
        image: env("ORCHARD_IMAGE"),
        stepSource: env("ORCHARD_STEP_SOURCE"),
        uid: claim.orchard_uid,
        async remember(uid) {
          const saved =
            await sql`update private.build_requests set orchard_uid=${uid}
          where run_id=${run_id} and not recovering`;
          if (!saved.count) throw new Error("Lost build lease");
        },
      },
      run_id,
      owner,
      signal,
    );
  }
  return incusVm(
    {
      origin: env("INCUS_ORIGIN"),
      project: env("INCUS_PROJECT"),
      token: env("INCUS_TOKEN"),
      pool: env("INCUS_POOL"),
      profile: env("INCUS_PROFILE"),
      fingerprint: env("INCUS_IMAGE_FINGERPRINT"),
    },
    run_id,
    owner,
    signal,
  );
}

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
        (signal) => machine(sql, claim, signal),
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
