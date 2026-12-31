import { deepStrictEqual, equal, ok, rejects } from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { database } from "../../functions/_shared/database.ts";
import type { Exec } from "../../functions/_shared/incus.ts";
import { type Claim, runBuild } from "../../functions/build-worker/build.ts";
import { receiveBuild } from "../../functions/github-webhook/build.ts";

Deno.test("Only the claimed workflow receives its granted Vault values", async () => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const sql = database(),
    worker = database(undefined, "genuineci_build_worker"),
    writer = database(undefined, "genuineci_secret_writer");
  const team = crypto.randomUUID(),
    other = crypto.randomUUID(),
    user = crypto.randomUUID();
  const host = team + ".example.test", delivery = crypto.randomUUID();
  const settings = {
    GITHUB_APP_ID: "77",
    GITHUB_API_BASE_URL: "https://" + host + "/api/v3",
    GITHUB_APP_PRIVATE_KEY: generateKeyPairSync("rsa", { modulusLength: 2048 })
      .privateKey.export({ type: "pkcs8", format: "pem" }).toString(),
  };
  const saved = new Map(Object.keys(settings).map((k) => [k, Deno.env.get(k)]));
  for (const [k, v] of Object.entries(settings)) Deno.env.set(k, v);
  const original = globalThis.fetch;
  const sha = "a".repeat(40);
  const path = "openci/apps/dashboard/ci.dart";
  const key = "FIREBASE_OPTIONS_DART_BASE64", value = "fixture-only-value";
  let revoked = false, checked = false;
  globalThis.fetch = (input, init) => {
    const url = new URL(String(input));
    equal(url.host, host);
    if (url.pathname.endsWith("/access_tokens")) {
      return Promise.resolve(Response.json({ token: "test-token" }));
    }
    if (url.pathname.endsWith("/branches/develop")) {
      checked = true;
      return Promise.resolve(
        Response.json({ name: "develop", protected: true, commit: { sha } }),
      );
    }
    equal(url.pathname, "/api/v3/installation/token");
    equal(init?.method, "DELETE");
    revoked = true;
    return Promise.resolve(new Response(null, { status: 204 }));
  };
  async function create(name: string, target = team) {
    const [row] =
      await writer`select private.manage_team_secret(${user},${target},'create',null,${name},${value}) as id`;
    return row.id as string;
  }
  async function grant(
    id: string,
    event = "push",
    branch = "develop",
    workflow = path,
    installation = 9,
  ) {
    await sql`insert into private.workflow_secret_grants
      (secret_id,host,app_id,repository_id,installation_id,workflow_path,branch,event)
      values (${id},${host},77,42,${installation},${workflow},${branch},${event})`;
  }
  try {
    const [state] = await sql`select worker_url is null and wake_token is null
      and not exists(select from private.build_requests) as idle from private.build_dispatch`;
    ok(
      state.idle,
      "Use a fresh local Supabase instance with dispatch disabled",
    );
    await rejects(worker`select owner from private.build_requests`, {
      code: "42501",
    });
    await rejects(
      writer`select decrypted_secret from vault.decrypted_secrets limit 0`,
      { code: "42501" },
    );
    await sql`insert into auth.users(id) values(${user})`;
    await sql`insert into public.teams(id,name) values(${team},'Test'),(${other},'Other')`;
    await sql`insert into public.team_members(team_id,user_id) values(${team},${user}),(${other},${user})`;
    await sql`insert into public.github_repositories
      (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,default_branch,linux_ci)
      values (${team},${host},77,9,42,1,'org/app','develop',true)`;
    const main = await create(key);
    await grant(main);
    await grant(await create("OTHER_TEAM", other));
    await grant(await create("PR_ONLY"), "pull_request");
    await grant(await create("WRONG_BRANCH"), "push", "release");
    await grant(
      await create("WRONG_PATH"),
      "push",
      "develop",
      "openci/other.dart",
    );
    await grant(await create("REINSTALLED"), "push", "develop", path, 10);
    const rotated = await create("ROTATED"), renamed = await create("RENAMED");
    await grant(rotated);
    await grant(renamed);
    await writer`select private.manage_team_secret(${user},${team},'update',${renamed},'NEW_KEY',null)`;
    const [binding] =
      await sql`select 1 from private.workflow_secret_grants where secret_id=${renamed}`;
    equal(binding, undefined);
    await receiveBuild(sql, delivery, "push", {
      installation: { id: 9 },
      repository: { id: 42, full_name: "org/app" },
      ref: "refs/heads/develop",
      after: sha,
    });
    await writer`select private.manage_team_secret(${user},${team},'update',${rotated},'ROTATED','new-value')`;
    await grant(await create("TOO_LATE"));
    await sql`select private.schedule_workflow(${delivery},${path},'Dashboard','3.50.3',${sha},null,false)`;
    const [wake] =
      await sql`update private.build_dispatch set wake_token=gen_random_uuid(),
       wake_until=now()+interval '30 seconds' where worker_url is null returning wake_token`;
    const [run] = await worker<
      Claim[]
    >`select * from private.claim_build(${wake.wake_token})`;
    equal(run.team_id, team);
    const count = async (owner: string, protectedHead: boolean) =>
      (await worker`
      select name from private.build_secrets(${run.job_id},${run.run_id},${owner},${protectedHead})`)
        .length;
    equal(await count(crypto.randomUUID(), true), 0);
    equal(await count(run.owner, false), 0);
    equal(await count(run.owner, true), 1);
    await sql`update private.build_requests set heartbeat_at=now()-interval '3 minutes' where run_id=${run.run_id}`;
    equal(await count(run.owner, true), 0);
    let invoked = false;
    const exec: Exec = (argv, output, options) => {
      const env = options?.environment ?? {};
      ok(!JSON.stringify(argv).includes(value));
      if (argv.includes("checkout")) ok(revoked);
      if (argv.includes(path)) {
        ok(checked);
        equal(env[key], value);
        equal(env.GIT_AUTH_HEADER, undefined);
        invoked = true;
        for (
          const part of [value.slice(0, 4), value.slice(4), " " + btoa(value)]
        ) {
          output("stdout", new TextEncoder().encode(part));
        }
      } else {
        ok(!Object.values(env).includes(value));
      }
      return Promise.resolve(0);
    };
    await runBuild(worker, run, () => ({
      run: (work) => work(exec),
      recover: () => Promise.reject(Error("unexpected recovery")),
    }), []);
    ok(invoked);
    const [job] =
      await sql`select status from public.build_jobs where id=${run.job_id}`;
    equal(job.status, "succeeded");
    const logs =
      await sql`select entries from public.build_log_chunks where run_id=${run.run_id} order by sequence`;
    deepStrictEqual(
      logs.flatMap((r) => r.entries).map((e) => e.text).join(""),
      "*** ***",
    );
    equal(await count(run.owner, true), 0);
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
    await sql`delete from pgmq.q_genuineci_builds where msg_id in
      (select message_id from private.build_requests where team_id=${team})`;
    await sql`delete from private.build_requests where team_id=${team}`;
    await sql`delete from public.teams where id in (${team},${other})`;
    await sql`delete from private.github_deliveries where delivery_id=${delivery}`;
    await sql`delete from auth.users where id=${user}`;
    await Promise.all([sql.end(), worker.end(), writer.end()]);
  }
});
