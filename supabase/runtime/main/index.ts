// Private entrypoint for the dedicated self-hosted Edge Runtime (--policy
// per_request). Each worker awaits exactly one job at a time.
declare const EdgeRuntime: {
  applySupabaseTag(request: Request, task: Request): void;
  userWorkers: {
    create(
      options: Record<string, unknown>,
    ): Promise<{ fetch(request: Request): Promise<Response> }>;
  };
};

const envVars = [
  "SUPABASE_DB_URL",
  "INCUS_ORIGIN",
  "INCUS_PROJECT",
  "INCUS_TOKEN",
  "INCUS_POOL",
  "INCUS_PROFILE",
  "INCUS_IMAGE_FINGERPRINT",
  "BUILD_LOG_SECRETS",
].flatMap((key) => {
  const value = Deno.env.get(key);
  return value ? [[key, value]] : [];
});

Deno.serve(async (request) => {
  const authorization = request.headers.get("authorization");
  if (
    request.method !== "POST" ||
    new URL(request.url).pathname !== "/build-worker" ||
    !authorization?.match(/^Bearer [a-f0-9-]{36}$/)
  ) {
    return new Response(null, { status: 401 });
  }
  const worker = await EdgeRuntime.userWorkers.create({
    servicePath: "/srv/supabase/functions/build-worker",
    importMapPath: "/srv/supabase/deno.json",
    memoryLimitMb: 128,
    workerTimeoutMs: (24 * 60 + 5) * 60 * 1000,
    cpuTimeSoftLimitMs: 110000,
    cpuTimeHardLimitMs: 120000,
    envVars,
  });
  // pg_net needs a fast acknowledgement. Detach the worker request from
  // the caller's socket and keep its response pending until cleanup finishes.
  const task = new Request("http://localhost/build-worker", {
    method: "POST",
    headers: { authorization },
  });
  EdgeRuntime.applySupabaseTag(request, task);
  worker.fetch(task).then(async (response) => {
    await response.body?.cancel();
    if (!response.ok) console.error("Build worker returned", response.status);
  }).catch(() => console.error("Build worker interrupted"));
  return new Response(null, { status: 202 });
});
