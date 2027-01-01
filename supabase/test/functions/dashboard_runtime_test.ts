import { deepStrictEqual, equal } from "node:assert/strict";
import { route } from "../../runtime/dashboard-api/index.ts";

const base = "https://ci.example.test/functions/v1/";
const session = { authorization: "Bearer session" };

const runtime = {
  userWorkers: {
    create(options: Record<string, unknown>) {
      const env = options.envVars as string[][];
      return Promise.resolve({
        fetch(request: Request) {
          return Promise.resolve(Response.json({
            path: options.servicePath,
            env: env.map(([key]) => key),
            url: request.url,
            session: request.headers.get("authorization"),
          }));
        },
      });
    },
  },
};

Deno.test("Dashboard rejects other workers, unsupported methods and missing sessions", async () => {
  for (
    const path of [
      "github-builds",
      "build-worker",
      "github-webhook",
      "github-app/other",
      "team-secrets/callback",
      "workflow-ai/other",
    ]
  ) {
    const request = new Request(base + path, {
      method: "POST",
      headers: session,
    });
    equal((await route(request, runtime)).status, 404);
  }
  for (const path of ["github-app", "team-secrets", "workflow-ai", "billing"]) {
    equal((await route(new Request(base + path), runtime)).status, 405);
    for (const authorization of ["", "Basic token", "Bearer "]) {
      const request = new Request(base + path, {
        method: "POST",
        headers: { authorization },
      });
      equal((await route(request, runtime)).status, 401);
    }
    const preflight = new Request(base + path, { method: "OPTIONS" });
    equal((await route(preflight, runtime)).status, 200);
  }
});

Deno.test("Only browser redirects accept GET and preserve the OAuth query", async () => {
  for (const path of ["authorize", "callback", "settings"]) {
    const url = base + "github-app/" + path + "?state=test&code=test";
    const result = await (await route(new Request(url), runtime)).json();
    equal(result.path, "/srv/supabase/functions/github-app");
    equal(result.url, url);
    const post = new Request(url, { method: "POST", headers: session });
    equal((await route(post, runtime)).status, 405);
  }
});

Deno.test("Dashboard forwards the user JWT and isolates worker credentials", async () => {
  const auth = ["SUPABASE_URL", "SUPABASE_ANON_KEY"];
  const github = [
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
  const secrets = ["TEAM_SECRETS_DB_URL"];
  const workflowAI = ["GEMINI_API_KEY", "WORKFLOW_AI_MODEL"];
  const cache = ["BUILD_CACHE_DB_URL", "BUILD_CACHE_SERVICE_KEY"];
  const artifacts = ["BUILD_ARTIFACT_DB_URL", "BUILD_ARTIFACT_SERVICE_KEY"];
  const billing = [
    "BILLING_DB_URL",
    "BILLING_DASHBOARD_ORIGIN",
    "STRIPE_SECRET_KEY",
    "STRIPE_WEBHOOK_SECRET",
    "STRIPE_PORTAL_CONFIGURATION_ID",
  ];
  const keys = [
    ...auth,
    ...github,
    ...secrets,
    ...workflowAI,
    ...cache,
    ...billing,
    ...artifacts,
    "GITHUB_WEBHOOK_SECRET",
    "GITHUB_MIGRATION_WEBHOOK_SECRET",
    "GITHUB_MIGRATION_APP_PRIVATE_KEY",
    "INCUS_TOKEN",
  ];
  const previous = keys.map((key) => Deno.env.get(key));
  try {
    for (const key of keys) Deno.env.set(key, "test");
    const url = base + "build-cache";
    equal(
      (await route(new Request(url, { headers: session }), runtime)).status,
      401,
    );
    for (const method of ["GET", "PUT", "POST"]) {
      const request = new Request(url, {
        method,
        headers: { authorization: "Bearer " + "a".repeat(64) },
      });
      const response = await route(request, runtime);
      if (method === "POST") equal(response.status, 405);
      else {
        const result = await response.json();
        equal(result.path, "/srv/supabase/functions/build-cache");
        deepStrictEqual(result.env, cache);
      }
    }
    for (
      const [path, allowed] of Object.entries({
        "github-app": github,
        "team-secrets": secrets,
        "workflow-ai": workflowAI,
        "build-artifacts": artifacts,
        billing,
      })
    ) {
      const request = new Request(base + path, {
        method: "POST",
        headers: session,
      });
      const result = await (await route(request, runtime)).json();
      equal(result.path, "/srv/supabase/functions/" + path);
      equal(result.session, session.authorization);
      deepStrictEqual(result.env.sort(), [...auth, ...allowed].sort());
    }
  } finally {
    keys.forEach((key, index) => {
      const value = previous[index];
      if (value === undefined) Deno.env.delete(key);
      else Deno.env.set(key, value);
    });
  }
});

Deno.test("Artifact and Stripe callbacks require the correct authentication", async () => {
  for (const method of ["GET", "PUT", "POST"]) {
    const url = base + "build-artifacts?name=test.apk";
    equal((await route(new Request(url, { method }), runtime)).status, 401);
    const response = await route(
      new Request(url, { method, headers: session }),
      runtime,
    );
    equal((await response.json()).url, url);
  }
  for (const suffix of ["webhook", "verify"]) {
    const url = base + "billing/" + suffix;
    const headers = suffix === "webhook"
      ? { "stripe-signature": "fixture" }
      : session;
    equal(
      (await route(new Request(url, { method: "POST" }), runtime)).status,
      401,
    );
    const result = await route(
      new Request(url, { method: "POST", headers }),
      runtime,
    );
    equal((await result.json()).path, "/srv/supabase/functions/billing");
  }
});
