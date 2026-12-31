declare const EdgeRuntime: {
  userWorkers: {
    create(
      options: Record<string, unknown>,
    ): Promise<{ fetch(request: Request): Promise<Response> }>;
  };
};

const github = "/functions/v1/github-app";
const secrets = "/functions/v1/team-secrets";
const redirects = [
  github + "/authorize",
  github + "/callback",
  github + "/settings",
];

const githubEnv = [
  "SUPABASE_DB_URL",
  "GITHUB_APP_ID",
  "GITHUB_APP_SLUG",
  "GITHUB_APP_CLIENT_ID",
  "GITHUB_APP_CLIENT_SECRET",
  "GITHUB_API_BASE_URL",
  "GITHUB_DASHBOARD_URL",
  "GITHUB_OAUTH_REDIRECT_URI",
];

export async function route(request: Request, runtime = EdgeRuntime) {
  const path = new URL(request.url).pathname;
  if (redirects.includes(path)) {
    if (request.method !== "GET") return new Response(null, { status: 405 });
  } else if (path === github || path === secrets) {
    if (request.method === "POST") {
      // The function verifies the session with Auth and checks team membership.
      if (!/^Bearer \S+$/.test(request.headers.get("authorization") ?? "")) {
        return new Response(null, { status: 401 });
      }
    } else if (request.method !== "OPTIONS") {
      return new Response(null, { status: 405 });
    }
  } else {
    return new Response(null, { status: 404 });
  }

  const secretWriter = path === secrets;
  const envVars = [
    "SUPABASE_URL",
    "SUPABASE_ANON_KEY",
    ...(secretWriter ? ["TEAM_SECRETS_DB_URL"] : githubEnv),
  ].flatMap((key) => {
    const value = Deno.env.get(key);
    return value ? [[key, value]] : [];
  });
  try {
    const worker = await runtime.userWorkers.create({
      servicePath: "/srv/supabase/functions/" +
        (secretWriter ? "team-secrets" : "github-app"),
      importMapPath: "/srv/supabase/deno.json",
      memoryLimitMb: 128,
      workerTimeoutMs: 60000,
      cpuTimeSoftLimitMs: 1000,
      cpuTimeHardLimitMs: 2000,
      envVars,
    });
    return await worker.fetch(request);
  } catch {
    // A worker failure can include the callback URL or secret request body.
    return new Response(null, { status: 503 });
  }
}

if (import.meta.main) Deno.serve((request) => route(request));
