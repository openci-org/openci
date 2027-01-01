import { deepStrictEqual, equal } from "node:assert/strict";
import { database } from "../../functions/_shared/github.ts";
import { authorize } from "../../functions/github-app/github.ts";

const verifier = "a".repeat(43);
const state = "w-" + verifier;

Deno.test("OAuth redirects only to the configured targets and uses S256", () => {
  Deno.env.set("GITHUB_APP_CLIENT_ID", "test");
  Deno.env.set("GITHUB_APP_ID", "77");
  Deno.env.set(
    "GITHUB_OAUTH_REDIRECT_URI",
    "https://example.test/github-app/callback",
  );
  Deno.env.set("GITHUB_DASHBOARD_URL", "https://dashboard.example.test");
  const start = authorize(
    new URL(
      "https://example.test/authorize?state=" + state + "&code_challenge=" +
        verifier,
    ),
  );
  equal(start.searchParams.get("code_challenge_method"), "S256");
  equal(start.searchParams.get("state"), state);
  const redirect = authorize(
    new URL(
      "https://example.test/callback?state=" + state +
        "&code=abc&return_to=https://other.test",
    ),
  );
  equal(
    redirect.href,
    "https://dashboard.example.test/github-auth.html#state=" + state +
      "&code=abc",
  );
  const mobile = authorize(
    new URL(
      "https://example.test/callback?state=n-" + verifier +
        "&error=access_denied",
    ),
  );
  equal(mobile.protocol, "genuineci:");
  equal(mobile.host, "github-auth");
  equal(mobile.hash, "#state=n-" + verifier + "&error=denied");
});

Deno.test("GitHub App sessions, repository claims and signed access revocation", async (t) => {
  const db = Deno.env.get("SUPABASE_DB_URL")!;
  equal(new URL(db).hostname, "127.0.0.1");
  const teamId = crypto.randomUUID(),
    other = crypto.randomUUID(),
    user = crypto.randomUUID();
  const delivery = crypto.randomUUID();
  const repoId = crypto.getRandomValues(new Uint32Array(1))[0] + 1;
  const sql = database();
  const host = user + ".github.test";
  const settings = {
    SUPABASE_URL: "http://127.0.0.1:54321",
    SUPABASE_ANON_KEY: "test",
    GITHUB_API_BASE_URL: "https://" + host + "/api/v3",
    GITHUB_WEBHOOK_SECRET: "test",
    GITHUB_APP_ID: "77",
    GITHUB_APP_SLUG: "test",
    GITHUB_APP_CLIENT_ID: "test",
    GITHUB_APP_CLIENT_SECRET: "secret",
    GITHUB_OAUTH_REDIRECT_URI: "https://example.test/github-app/callback",
  };
  for (const [k, v] of Object.entries(settings)) Deno.env.set(k, v);
  const app = await import("../../functions/github-app/index.ts");
  const webhook = await import("../../functions/github-webhook/index.ts");
  const original = globalThis.fetch;
  let canWrite = true;
  const repo = {
    id: repoId,
    owner: { id: 9 },
    full_name: "org/app",
    default_branch: "develop",
  };
  globalThis.fetch = (url, init) => {
    const path = new URL(String(url)).pathname;
    const respond = (body: unknown) => Promise.resolve(Response.json(body));
    if (path === "/auth/v1/user") return respond({ id: user });
    if (path === "/login/oauth/access_token") {
      equal((init?.body as URLSearchParams).get("code_verifier"), verifier);
      return respond({ access_token: "github-token", token_type: "bearer" });
    }
    if (path === "/api/v3/user/installations") {
      return respond({
        total_count: 1,
        installations: [
          { id: 6, app_id: 77, account: { id: 9 }, suspended_at: null },
        ],
      });
    }
    if (path === "/api/v3/user/installations/6/repositories") {
      return respond({
        total_count: 2,
        repositories: [
          { ...repo, permissions: { push: canWrite } },
          { ...repo, id: repoId + 1, permissions: { push: false } },
        ],
      });
    }
    throw Error(path);
  };
  function post(action: string, params: Record<string, unknown> = {}) {
    return app.handle(
      new Request("http://localhost/github-app", {
        method: "POST",
        headers: { authorization: "Bearer test" },
        body: JSON.stringify({
          action,
          teamId,
          code: "test",
          verifier,
          ...params,
        }),
      }),
    );
  }
  async function session(params: Record<string, unknown> = {}) {
    const response = await post("exchange", params);
    equal(response.status, 200);
    return await response.json();
  }
  const confirm = (reference: string, fields = {}) =>
    post("confirm", {
      reference,
      installationId: 6,
      repositoryId: repoId,
      ...fields,
    });
  async function revoked() {
    const [row] =
      await sql`select needs_authorization from public.github_repositories where team_id=${teamId}`;
    return row?.needs_authorization;
  }
  try {
    await sql`insert into auth.users(id) values (${user})`;
    await sql`insert into public.teams(id,name) values (${teamId},'Test'),(${other},'Other')`;
    equal((await post("exchange")).status, 403);
    await sql`insert into public.team_members(team_id,user_id) values (${teamId},${user}),(${other},${user})`;
    await sql`insert into private.ci_on_connect(host,app_id,macos,require_consent)
      values (${host},77,true,true)`;
    await t.step(
      "OAuth cannot claim the migration App's repository",
      async () => {
        const prior = Deno.env.get("GITHUB_MIGRATION_APP");
        try {
          Deno.env.set("GITHUB_MIGRATION_APP", `88:8:${repoId}:${other}`);
          const result = await session();
          deepStrictEqual(result.repositories, []);
          equal((await confirm(result.reference)).status, 409);
        } finally {
          if (prior === undefined) Deno.env.delete("GITHUB_MIGRATION_APP");
          else Deno.env.set("GITHUB_MIGRATION_APP", prior);
        }
      },
    );
    await t.step(
      "only write access, rechecked on confirm, no other team or replay",
      async () => {
        const s = await session();
        equal(s.repositories.length, 1);
        equal(s.repositories[0].fullName, "org/app");
        equal(JSON.stringify(s).includes("github-token"), false);
        equal((await confirm(s.reference, { teamId: other })).status, 403);
        equal(
          (await confirm(s.reference, { repositoryId: repoId + 1 })).status,
          409,
        );
        canWrite = false;
        equal((await confirm(s.reference, { ciConsent: true })).status, 409);
        canWrite = true;
        equal((await confirm(s.reference)).status, 428);
        equal((await confirm(s.reference, { ciConsent: "true" })).status, 428);
        equal(await revoked(), undefined);
        equal((await confirm(s.reference, { ciConsent: true })).status, 200);
        const [initial] =
          await sql`select linux_ci,linux_workflows,macos_workflows
            from public.github_repositories where team_id=${teamId}`;
        deepStrictEqual(initial, {
          linux_ci: true,
          linux_workflows: null,
          macos_workflows: null,
        });
        equal((await confirm(s.reference)).status, 403);
        const conflict = await session({ teamId: other });
        deepStrictEqual(conflict.repositories, []);
        equal(
          (await confirm(conflict.reference, {
            teamId: other,
            ciConsent: true,
          })).status,
          409,
        );
        equal(await revoked(), false);
      },
    );
    await t.step(
      "reject modified bytes, invalidate access, confirm renewal, ignore replay",
      async () => {
        await sql`update public.github_repositories set linux_ci=false
          where team_id=${teamId}`;
        const body = JSON.stringify({
          action: "removed",
          installation: { id: 6 },
          repositories_removed: [{ id: repoId }],
        });
        const enc = new TextEncoder();
        const key = await crypto.subtle.importKey(
          "raw",
          enc.encode("test"),
          { name: "HMAC", hash: "SHA-256" },
          false,
          ["sign"],
        );
        const sig = await crypto.subtle.sign("HMAC", key, enc.encode(body));
        const send = (content: string) =>
          webhook.handle(
            new Request("http://localhost/github-webhook", {
              method: "POST",
              body: content,
              headers: {
                "X-GitHub-Event": "installation_repositories",
                "X-GitHub-Delivery": delivery,
                "X-Hub-Signature-256": "sha256=" + new Uint8Array(sig).toHex(),
              },
            }),
          );
        equal((await send(body + " ")).status, 401);
        equal(await revoked(), false);
        equal((await send(body)).status, 204);
        equal(await revoked(), true);
        const cancelled = await session({ renewId: repoId });
        equal(
          (await post("cancel", { reference: cancelled.reference })).status,
          200,
        );
        equal((await confirm(cancelled.reference)).status, 403);
        const renewal = await session({ renewId: repoId });
        equal(await revoked(), true);
        equal((await confirm(renewal.reference)).status, 200);
        const again = await session();
        equal(
          (await confirm(again.reference, { ciConsent: true })).status,
          200,
        );
        const [renewed] = await sql`select linux_ci
          from public.github_repositories where team_id=${teamId}`;
        equal(renewed.linux_ci, false);
        equal((await send(body)).status, 204);
        equal(await revoked(), false);
      },
    );
    await t.step("empty candidates and expired authorization", async () => {
      canWrite = false;
      const empty = await session();
      deepStrictEqual(empty.repositories, []);
      canWrite = true;
      await sql`update private.github_authorizations set expires_at=now() where user_id=${user}`;
      equal((await confirm(empty.reference)).status, 403);
    });
    await t.step(
      "membership removal invalidates the unfinished session",
      async () => {
        const current = await session();
        await sql`delete from public.team_members where user_id=${user}`;
        await sql`insert into public.team_members(team_id,user_id) values (${teamId},${user})`;
        equal((await confirm(current.reference)).status, 403);
      },
    );
  } finally {
    globalThis.fetch = original;
    await sql`delete from private.ci_on_connect
      where host=${host}`;
    await sql`delete from private.github_deliveries where delivery_id=${delivery}`;
    await sql`delete from public.teams where id in (${teamId},${other})`;
    await sql`delete from auth.users where id=${user}`;
    await sql.end();
  }
});
