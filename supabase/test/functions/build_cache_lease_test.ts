import { equal, match, notEqual, ok, rejects } from "node:assert/strict";
import { database } from "../../functions/_shared/database.ts";

Deno.test("Lightning grants follow the live PR step and pin its secret versions", async () => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const db = database();
  const rollback = new Error("discard fixtures");
  try {
    await rejects(
      db.begin(async (sql) => {
        const [state] = await sql`update private.build_dispatch set capacity=16
        where worker_url is null and wake_token is null
        and not exists(select from private.build_requests) returning capacity`;
        ok(state, "Use a fresh local Supabase instance with dispatch disabled");
        const team = crypto.randomUUID(), user = crypto.randomUUID();
        const host = team + ".example.test";
        const path = "openci/mobile.dart";
        await sql`insert into auth.users(id) values(${user})`;
        await sql`insert into public.teams(id,name) values(${team},'Cache')`;
        await sql`insert into public.team_members(team_id,user_id) values(${team},${user})`;
        await sql`insert into public.github_repositories
        (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,
          default_branch,linux_ci,linux_workflows,macos_workflows)
        values (${team},${host},77,9,42,1,'org/app','main',true,array[${path}],array[${path}])`;
        const [secret] = await sql`select private.manage_team_secret(
        ${user},${team},'create',null,'CONFIG','first') as id`;
        let count = 0;
        async function build(
          machine = "linux-medium",
          branch = "main",
          push = false,
        ) {
          const delivery = crypto.randomUUID(), headSha = "a".repeat(40);
          const source = { branch, headSha, pullNumber: push ? null : ++count };
          await sql`insert into private.github_deliveries(delivery_id) values(${delivery})`;
          await sql`insert into private.github_events
          (delivery_id,team_id,host,app_id,installation_id,repository_id,full_name,source)
          values (${delivery},${team},${host},77,9,42,'org/app',${
            sql.json(source)
          })`;
          await sql`select private.schedule_workflow(${delivery},${path},'Mobile','3.50.3',
          ${push ? headSha : "b".repeat(40)},${
            push ? null : "c".repeat(40)
          },false,${machine})`;
          const [wake] =
            await sql`update private.build_dispatch set wake_token=gen_random_uuid(),
          wake_until=now()+interval '30 seconds' returning wake_token`;
          const [run] =
            await sql`select * from private.claim_build(${wake.wake_token})`;
          const hash = crypto.randomUUID().replaceAll("-", "").repeat(2);
          async function issue(owner = run.owner) {
            await sql`set local role genuineci_build_worker`;
            const [row] = await sql`select private.issue_build_cache(
            ${run.job_id},${run.run_id},${owner},${hash}) as issued`;
            await sql`reset role`;
            return row.issued;
          }
          equal(await issue(), false);
          await sql`insert into public.build_steps(team_id,run_id,position)
          values(${team},${run.run_id},6)`;
          equal(await issue(crypto.randomUUID()), false);
          equal(await issue(), !push);
          equal(await issue(), false);
          return { run_id: run.run_id, job_id: run.job_id, hash };
        }
        async function lookup(hash: string) {
          await sql`set local role genuineci_cache_reader`;
          const [row] =
            await sql`select * from private.lookup_build_cache(${hash})`;
          await sql`reset role`;
          return row;
        }
        const first = await build();
        const { scope, platform } = await lookup(first.hash);
        match(scope, /^[a-f0-9]{64}$/);
        equal(platform, "android");
        equal(await lookup("f".repeat(64)), undefined);
        equal((await lookup((await build()).hash)).scope, scope);
        notEqual(
          (await lookup((await build("linux-medium", "release")).hash)).scope,
          scope,
        );
        const mac = await build("macos-latest");
        const ios = await lookup(mac.hash);
        equal(ios.platform, "ios");
        notEqual(ios.scope, scope);
        await build("linux-medium", "main", true);

        // A release-only binding, even for this exact workflow, is not a
        // native input. A change in which credentials the PR receives is.
        const [deliveryKey] = await sql`select private.manage_team_secret(
          ${user},${team},'create',null,'DELIVERY','one') as id`;
        await sql`insert into private.delivery_secrets
          (secret_id,host,app_id,repository_id,workflows,event)
          values (${deliveryKey.id},${host},77,42,array[${path}],'release')`;
        equal((await lookup((await build()).hash)).scope, scope);
        await sql`select private.manage_team_secret(
          ${user},${team},'update',${deliveryKey.id},'DELIVERY','two')`;
        equal((await lookup((await build()).hash)).scope, scope);
        await sql`update private.delivery_secrets set event='hosting',
          production_branch='main',workflows=array['openci/other.dart']
          where secret_id=${deliveryKey.id}`;
        equal((await lookup((await build()).hash)).scope, scope);
        await sql`update private.delivery_secrets set workflows=array[${path}]
          where secret_id=${deliveryKey.id}`;
        const withHosting = (await lookup((await build()).hash)).scope;
        notEqual(withHosting, scope);
        await sql`select private.manage_team_secret(
          ${user},${team},'update',${deliveryKey.id},'DELIVERY','three')`;
        notEqual((await lookup((await build()).hash)).scope, withHosting);
        await sql`update private.delivery_secrets set repository_id=43
          where secret_id=${deliveryKey.id}`;
        equal((await lookup((await build()).hash)).scope, scope);

        await sql`select private.manage_team_secret(${user},${team},'update',${secret.id},'CONFIG','second')`;
        equal((await lookup(first.hash)).scope, scope);
        const rotated = (await lookup((await build()).hash)).scope;
        notEqual(rotated, scope);
        await sql`select private.manage_team_secret(${user},${team},'delete',${secret.id},null,null)`;
        notEqual((await lookup((await build()).hash)).scope, rotated);

        await sql`update public.github_repositories set linux_workflows=null where team_id=${team}`;
        equal(await lookup(first.hash), undefined);
        await sql`update public.github_repositories set linux_workflows=array[${path}] where team_id=${team}`;
        equal((await lookup(first.hash)).scope, scope);
        await sql`update public.build_steps set status='succeeded' where run_id=${first.run_id}`;
        equal(await lookup(first.hash), undefined);
        await sql`update public.build_jobs set cancel_requested_at=now() where id=${mac.job_id}`;
        equal(await lookup(mac.hash), undefined);
        const stale = await build();
        await sql`update private.build_requests set heartbeat_at=now()-interval '3 minutes'
        where run_id=${stale.run_id}`;
        equal(await lookup(stale.hash), undefined);
        throw rollback;
      }),
      (err) => err === rollback,
    );
  } finally {
    await db.end();
  }
});
