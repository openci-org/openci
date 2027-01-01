// This service is the only internet-facing part of the standalone CI stack.
declare const EdgeRuntime: {
  userWorkers: {
    create(
      options: Record<string, unknown>,
    ): Promise<{ fetch(request: Request): Promise<Response> }>;
  };
};

const envVars = [
  "GITHUB_APP_ID",
  "GITHUB_API_BASE_URL",
  "GITHUB_WEBHOOK_SECRET",
  "GITHUB_MIGRATION_APP",
  "GITHUB_MIGRATION_WEBHOOK_SECRET",
  "SUPABASE_DB_URL",
].flatMap((key) => {
  const value = Deno.env.get(key);
  return value ? [[key, value]] : [];
});

export async function route(request: Request) {
  if (new URL(request.url).pathname !== "/functions/v1/github-webhook") {
    return new Response(null, { status: 404 });
  }
  if (request.method !== "POST") return new Response(null, { status: 405 });
  if (!request.headers.has("x-hub-signature-256")) {
    return new Response(null, { status: 401 });
  }
  // The receiver verifies the signature over the unmodified request body.
  const worker = await EdgeRuntime.userWorkers.create({
    servicePath: "/srv/supabase/functions/github-webhook",
    importMapPath: "/srv/supabase/deno.json",
    memoryLimitMb: 128,
    workerTimeoutMs: 10000,
    cpuTimeSoftLimitMs: 1000,
    cpuTimeHardLimitMs: 2000,
    envVars,
  });
  return await worker.fetch(request);
}

if (import.meta.main) Deno.serve(route);
