import { receiveBuild } from "./build.ts";
import { database, env, githubApp, positiveId } from "../_shared/github.ts";
const sql = database();

// The signature is the only selector. Installation payloads need not carry
// an app_id, and neither a request header nor an unsigned body is trusted.
async function signedBy(body: ArrayBuffer, signature: string) {
  if (!/^sha256=[0-9a-f]{64}$/.test(signature)) return;
  const { appId, migration } = githubApp();
  const primary = env("GITHUB_WEBHOOK_SECRET");
  const secondary = migration
    ? env("GITHUB_MIGRATION_WEBHOOK_SECRET")
    : undefined;
  if (secondary === primary) {
    throw new Error("GitHub webhook secrets must differ");
  }
  const bytes = Uint8Array.from(
    signature.slice(7).match(/../g)!,
    (pair) => parseInt(pair, 16),
  );
  async function verify(secret: string) {
    const key = await crypto.subtle.importKey(
      "raw",
      new TextEncoder().encode(secret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["verify"],
    );
    return await crypto.subtle.verify("HMAC", key, bytes, body);
  }
  const [first, second] = await Promise.all([
    verify(primary),
    secondary ? verify(secondary) : false,
  ]);
  if (first === second) return;
  return first ? appId : migration?.appId;
}

export async function handle(request: Request) {
  const reply = (status: number) => new Response(null, { status });
  if (request.method !== "POST") return reply(405);
  const delivery = request.headers.get("x-github-delivery");
  const event = request.headers.get("x-github-event");
  if (!delivery || delivery.length > 255 || !event) return reply(400);
  try {
    const body = await request.arrayBuffer();
    const appId = await signedBy(
      body,
      request.headers.get("x-hub-signature-256") ?? "",
    );
    if (!appId) return reply(401);
    const payload = JSON.parse(new TextDecoder().decode(body));
    if (event === "push" || event === "pull_request" || event === "release") {
      return reply(await receiveBuild(sql, appId, delivery, event, payload));
    }
    const all = event === "installation" &&
      ["deleted", "suspend"].includes(payload.action);
    const removed = event === "installation_repositories" &&
      payload.action === "removed";
    if (!all && !removed) return reply(204);
    const { migration, host } = githubApp();
    const installation = payload.installation;
    if (
      !positiveId(installation?.id) ||
      (installation.app_id != null && String(installation.app_id) !== appId)
    ) return reply(400);
    const ids = removed && Array.isArray(payload.repositories_removed)
      ? payload.repositories_removed.map((r: { id: number }) => r.id)
      : [];
    if (removed && (!ids.length || !ids.every(positiveId))) return reply(400);
    const secondary = migration?.appId === appId;
    if (secondary !== (migration?.installationId === installation.id)) {
      return reply(204);
    }

    // Record and invalidate in one transaction. A redelivery after a successful
    // reauthorization must not invalidate that repository a second time.
    await sql.begin(async (tx) => {
      const [first] =
        await tx`insert into private.github_deliveries(delivery_id)
        values (${delivery}) on conflict do nothing returning 1`;
      if (!first) return;
      const reserved = !migration
        ? tx``
        : secondary
        ? tx`and team_id=${migration.teamId} and repository_id=${migration.repositoryId}`
        : tx`and repository_id<>${migration.repositoryId}`;
      await tx`update public.github_repositories set needs_authorization=true
        where host=${host} and app_id=${appId} and installation_id=${installation.id}
        ${reserved} ${all ? tx`` : tx`and repository_id in ${tx(ids)}`}`;
    });
    return reply(204);
  } catch (error) {
    return reply(error instanceof SyntaxError ? 400 : 503);
  }
}
if (import.meta.main) Deno.serve(handle);
