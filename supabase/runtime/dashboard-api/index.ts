declare const EdgeRuntime: {
  userWorkers: {
    create(
      options: Record<string, unknown>,
    ): Promise<{ fetch(request: Request): Promise<Response> }>;
  };
};

const github = "/functions/v1/github-app";
const secrets = "/functions/v1/team-secrets";
const workflowAI = "/functions/v1/workflow-ai";
const cache = "/functions/v1/build-cache";
const artifacts = "/functions/v1/build-artifacts";
const billing = "/functions/v1/billing";
const redirects = [
  github + "/authorize",
  github + "/callback",
  github + "/settings",
];

const githubEnv = [
  "SUPABASE_DB_URL",
  "GITHUB_APP_ID",
  "GITHUB_MIGRATION_APP",
  "GITHUB_APP_SLUG",
  "GITHUB_APP_CLIENT_ID",
  "GITHUB_APP_CLIENT_SECRET",
  "GITHUB_API_BASE_URL",
  "GITHUB_DASHBOARD_URL",
  "GITHUB_OAUTH_REDIRECT_URI",
];

export async function route(request: Request, runtime = EdgeRuntime) {
  const path = new URL(request.url).pathname;
  const auth = request.headers.get("authorization") ?? "";
  const session = /^Bearer \S+$/.test(auth);
  let service: string;
  let variables = ["SUPABASE_URL", "SUPABASE_ANON_KEY"];
  const post = request.method === "POST";
  const options = request.method === "OPTIONS";
  if (path === cache) {
    if (request.method !== "GET" && request.method !== "PUT") {
      return new Response(null, { status: 405 });
    }
    if (!/^Bearer [a-f0-9]{64}$/.test(auth)) {
      return new Response(null, { status: 401 });
    }
    service = "build-cache";
    variables = ["BUILD_CACHE_DB_URL", "BUILD_CACHE_SERVICE_KEY"];
  } else if (path === artifacts) {
    if (!["GET", "PUT", "POST", "OPTIONS"].includes(request.method)) {
      return new Response(null, { status: 405 });
    }
    if (!options && !session) return new Response(null, { status: 401 });
    service = "build-artifacts";
    variables.push("BUILD_ARTIFACT_DB_URL", "BUILD_ARTIFACT_SERVICE_KEY");
  } else if (
    [billing, billing + "/webhook", billing + "/verify"].includes(path)
  ) {
    if (!post && !(path === billing && options)) {
      return new Response(null, { status: 405 });
    }
    if (
      path === billing + "/webhook"
        ? !request.headers.get("stripe-signature")
        : post && !session
    ) {
      return new Response(null, { status: 401 });
    }
    service = "billing";
    variables.push(
      "BILLING_DB_URL",
      "STRIPE_SECRET_KEY",
      "STRIPE_WEBHOOK_SECRET",
      "BILLING_DASHBOARD_ORIGIN",
      "STRIPE_PORTAL_CONFIGURATION_ID",
    );
  } else if (redirects.includes(path)) {
    if (request.method !== "GET") return new Response(null, { status: 405 });
    service = "github-app";
    variables.push(...githubEnv);
  } else if (path === github || path === secrets || path === workflowAI) {
    if (!post && !options) return new Response(null, { status: 405 });
    if (post && !session) return new Response(null, { status: 401 });
    if (path === workflowAI) {
      service = "workflow-ai";
      variables.push("OPENAI_API_KEY", "WORKFLOW_AI_MODEL");
    } else {
      service = path === github ? "github-app" : "team-secrets";
      variables.push(
        ...(path === github ? githubEnv : ["TEAM_SECRETS_DB_URL"]),
      );
    }
  } else {
    return new Response(null, { status: 404 });
  }

  const streaming = path === cache || path === artifacts;
  const envVars = variables.flatMap((key) => {
    const value = Deno.env.get(key);
    return value ? [[key, value]] : [];
  });
  try {
    const worker = await runtime.userWorkers.create({
      servicePath: "/srv/supabase/functions/" + service,
      importMapPath: "/srv/supabase/deno.json",
      memoryLimitMb: 128,
      workerTimeoutMs: streaming ? 190000 : 60000,
      cpuTimeSoftLimitMs: streaming ? 10000 : 1000,
      cpuTimeHardLimitMs: streaming ? 20000 : 2000,
      envVars,
    });
    return await worker.fetch(request);
  } catch {
    // A worker failure can include the callback URL or secret request body.
    return new Response(null, { status: 503 });
  }
}

if (import.meta.main) Deno.serve((request) => route(request));
