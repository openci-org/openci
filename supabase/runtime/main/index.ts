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
  "BUILD_WORKER_DB_URL",
  "GITHUB_APP_ID",
  "GITHUB_APP_PRIVATE_KEY",
  "GITHUB_MIGRATION_APP",
  "GITHUB_MIGRATION_APP_PRIVATE_KEY",
  "GITHUB_API_BASE_URL",
  "GITHUB_DASHBOARD_URL",
  "PLANNER_URL",
  "GENUINECI_FORK_WORKFLOWS",
  "GENUINECI_RELEASE_TARGETS",
  "GENUINECI_RELEASE_WORKFLOWS",
  "GENUINECI_PR_QR_TARGETS",
  "INCUS_ORIGIN",
  "INCUS_PROJECT",
  "INCUS_TOKEN",
  "INCUS_POOL",
  "INCUS_PROFILE",
  "INCUS_IMAGE_FINGERPRINT",
  "ORCHARD_ORIGIN",
  "ORCHARD_ACCOUNT",
  "ORCHARD_TOKEN",
  "ORCHARD_IMAGE",
  "BUILD_LOG_SECRETS",
  "BUILD_CACHE_URL",
  "BUILD_ARTIFACT_URL",
  "LIGHTNING_WORKFLOWS",
  "LIGHTNING_APK_SHA256",
  "LIGHTNING_IOS_SHA256",
].flatMap((key) => {
  const value = Deno.env.get(key);
  // An empty scoped list must never restore legacy path-wide release grants.
  if (key === "GENUINECI_RELEASE_TARGETS" && value === "") return [[key, "[]"]];
  return value ? [[key, value]] : [];
});

if (Deno.env.get("BUILD_ARTIFACT_URL")) {
  envVars.push([
    "GOLDEN_STEP_SOURCE",
    await Deno.readTextFile(
      "/srv/supabase/functions/build-worker/golden_step.dart",
    ),
  ]);
}

if (Deno.env.get("ORCHARD_ORIGIN")) {
  envVars.push([
    "ORCHARD_STEP_SOURCE",
    await Deno.readTextFile(
      "/srv/supabase/functions/build-worker/orchard_step.dart",
    ),
  ]);
}

Deno.serve(async (request) => {
  const path = new URL(request.url).pathname;
  const authorization = request.headers.get("authorization");
  if (
    request.method !== "POST" ||
    (path !== "/github-builds" && path !== "/build-worker") ||
    !authorization?.match(/^Bearer [a-f0-9-]{36}$/)
  ) {
    return new Response(null, { status: 401 });
  }
  const worker = await EdgeRuntime.userWorkers.create({
    servicePath: "/srv/supabase/functions" + path,
    importMapPath: "/srv/supabase/deno.json",
    memoryLimitMb: 128,
    workerTimeoutMs: (24 * 60 + 5) * 60 * 1000,
    cpuTimeSoftLimitMs: 110000,
    cpuTimeHardLimitMs: 120000,
    envVars: path === "/github-builds"
      ? envVars.filter(([k]) =>
        !k.startsWith("INCUS_") && !k.startsWith("ORCHARD_") &&
        k !== "BUILD_LOG_SECRETS" &&
        k !== "BUILD_CACHE_URL" && k !== "BUILD_ARTIFACT_URL" &&
        k !== "GOLDEN_STEP_SOURCE" && !k.startsWith("LIGHTNING_") &&
        k !== "BUILD_WORKER_DB_URL" && k !== "GENUINECI_PR_QR_TARGETS"
      )
      : envVars.filter(([k]) =>
        k !== "GITHUB_DASHBOARD_URL" &&
        (k !== "SUPABASE_DB_URL" || !Deno.env.get("BUILD_WORKER_DB_URL"))
      ),
  });
  // pg_net needs a fast acknowledgement. Detach the worker request from
  // the caller's socket and keep its response pending until cleanup finishes.
  const task = new Request("http://localhost" + path, {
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
