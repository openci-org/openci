import { database, env, githubApp, positiveId } from "../_shared/github.ts";
import { authorize, candidates, exchange, Failure } from "./github.ts";

const sql = database();
const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, apikey, x-client-info, content-type, x-region",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
  "Referrer-Policy": "no-referrer",
};

async function userId(request: Request): Promise<string> {
  const authorization = request.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) throw new Failure(401);
  const response = await fetch(env("SUPABASE_URL") + "/auth/v1/user", {
    headers: { Authorization: authorization, apikey: env("SUPABASE_ANON_KEY") },
    redirect: "error",
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Failure(401);
  const user = await response.json();
  if (!user.id || user.is_anonymous) throw new Failure(401);
  return user.id;
}

async function connect(request: Request) {
  const user = await userId(request);
  const {
    action,
    teamId,
    code,
    verifier,
    renewId,
    reference,
    repositoryId,
    installationId,
  } = await request.json();
  if (
    typeof teamId !== "string" ||
    !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(teamId)
  ) throw new Failure(400);
  const { host, appId } = githubApp();
  const [member] =
    await sql`select 1 from public.team_members where team_id=${teamId} and user_id=${user}`;
  if (!member) throw new Failure(403);

  let key = reference;
  if (action === "exchange") {
    if (
      typeof code !== "string" || typeof verifier !== "string" ||
      (renewId != null && !positiveId(renewId))
    ) throw new Failure(400);
    if (renewId != null) {
      const [current] = await sql`select 1 from public.github_repositories
        where team_id=${teamId} and host=${host} and app_id=${appId} and repository_id=${renewId}`;
      if (!current) throw new Failure(403);
    }
    const token = await exchange(code, verifier);
    const renewal = renewId ?? null;
    key = crypto.randomUUID() + crypto.randomUUID();
    await sql`delete from private.github_authorizations where expires_at<=now()`;
    await sql`insert into private.github_authorizations
        (key_hash,user_id,team_id,host,app_id,renew_id,credential)
      values (extensions.digest(${key}::text,'sha256'),${user},${teamId},${host},${appId},${renewal},
        extensions.pgp_sym_encrypt(${token},${key}))`;
  } else if (
    !["candidates", "confirm", "cancel"].includes(action) ||
    typeof key !== "string" || key.length !== 72
  ) {
    throw new Failure(400);
  }

  const session = sql`key_hash=extensions.digest(${key}::text,'sha256')
    and user_id=${user} and team_id=${teamId} and host=${host} and app_id=${appId} and expires_at>now()`;
  if (action === "cancel") {
    await sql`delete from private.github_authorizations where ${session}`;
    return {};
  }
  const [auth] =
    await sql`select extensions.pgp_sym_decrypt(credential,${key}) as token,renew_id
    from private.github_authorizations where ${session}`;
  if (!auth) throw new Failure(403);
  // Re-enumerate on confirmation. The Dashboard only supplies the two IDs.
  const repos = await candidates(auth.token);
  if (action === "confirm") {
    const repo = repos.find((r) =>
      r.repositoryId === repositoryId && r.installationId === installationId
    );
    if (
      !repo || (auth.renew_id && String(repo.repositoryId) !== auth.renew_id)
    ) throw new Failure(409);
    await sql.begin(async (tx) => {
      const [consumed] =
        await tx`delete from private.github_authorizations where ${session} returning 1`;
      if (!consumed) throw new Failure(403);
      const [saved] = await tx`insert into public.github_repositories as current
         (host,app_id,team_id,installation_id,repository_id,owner_id,full_name,default_branch)
        values (${host},${appId},${teamId},${repo.installationId},${repo.repositoryId},
          ${repo.ownerId},${repo.fullName},${repo.defaultBranch})
        on conflict(host,app_id,repository_id) do update set
          installation_id=excluded.installation_id,full_name=excluded.full_name,
          default_branch=excluded.default_branch,needs_authorization=false,verified_at=now()
        where current.team_id=excluded.team_id and current.owner_id=excluded.owner_id
        returning 1`;
      if (!saved) throw new Failure(409);
    });
    return { repository: repo };
  }

  const ids = repos.map((repo) => repo.repositoryId);
  const claims =
    await sql`select repository_id,owner_id,team_id from public.github_repositories
    where host=${host} and app_id=${appId} and repository_id=any(${
      sql.array(ids)
    }::bigint[])`;
  const [active] =
    await sql`select 1 from private.github_authorizations where ${session}`;
  if (!active) throw new Failure(403);
  const claimed = new Map(claims.map((c) => [c.repository_id, c]));
  const eligible = repos.filter((repo) => {
    const claim = claimed.get(String(repo.repositoryId));
    if (
      auth.renew_id && (auth.renew_id !== String(repo.repositoryId) || !claim)
    ) return false;
    return !claim ||
      (claim.team_id === teamId && claim.owner_id === String(repo.ownerId));
  });
  return {
    reference: key,
    repositories: eligible,
  };
}

export async function handle(request: Request) {
  try {
    if (request.method === "OPTIONS") return new Response(null, { headers });
    if (request.method === "GET") {
      const location = authorize(new URL(request.url));
      return new Response(null, {
        status: 302,
        headers: { ...headers, Location: location.href },
      });
    }
    if (request.method !== "POST") throw new Failure(405);
    return Response.json(await connect(request), { headers });
  } catch (error) {
    const status = error instanceof Failure ? error.status : 503;
    return Response.json({ error: "github_connection_failed" }, {
      status,
      headers,
    });
  }
}
if (import.meta.main) Deno.serve(handle);
