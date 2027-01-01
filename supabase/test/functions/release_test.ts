import {
  deepStrictEqual,
  equal,
  ok,
  rejects,
  throws,
} from "node:assert/strict";
import { createHmac } from "node:crypto";
import { database } from "../../functions/_shared/database.ts";
import { releaseWorkflows } from "../../functions/_shared/github_build.ts";
import { type Claim, runBuild } from "../../functions/build-worker/build.ts";
import {
  workflowEnvironment,
  workflowSteps,
} from "../../functions/build-worker/workflow.ts";
import { sync } from "../../functions/github-builds/index.ts";
import { handle } from "../../functions/github-webhook/index.ts";

Deno.test("Release grants follow the exact App, team, installation, repository and path", () => {
  const teamId = crypto.randomUUID();
  const repo = {
    appId: "77",
    teamId,
    installationId: 9,
    repositoryId: 42,
    fullName: "org/app",
  };
  const path = "openci/delivery.dart", legacy = "openci/legacy.dart";
  const target = `77:${teamId}:9:42:${path}`;
  const keys = [
    "GITHUB_APP_ID",
    "GITHUB_MIGRATION_APP",
    "GENUINECI_RELEASE_WORKFLOWS",
    "GENUINECI_RELEASE_TARGETS",
  ];
  const saved = keys.map((key) => [key, Deno.env.get(key)] as const);
  try {
    Deno.env.set("GITHUB_APP_ID", "77");
    Deno.env.delete("GITHUB_MIGRATION_APP");
    Deno.env.delete("GENUINECI_RELEASE_TARGETS");
    Deno.env.set("GENUINECI_RELEASE_WORKFLOWS", legacy);
    deepStrictEqual(releaseWorkflows(repo), [legacy]);
    Deno.env.set("GENUINECI_RELEASE_TARGETS", JSON.stringify([target]));
    deepStrictEqual(releaseWorkflows(repo), [path]);
    for (
      const changed of [
        { appId: "78" },
        { teamId: crypto.randomUUID() },
        { installationId: 19 },
        { repositoryId: 420 },
      ]
    ) deepStrictEqual(releaseWorkflows({ ...repo, ...changed }), []);
    for (
      const invalid of ["", "{}", "[1]", JSON.stringify([target + ":extra"])]
    ) {
      Deno.env.set("GENUINECI_RELEASE_TARGETS", invalid);
      throws(() => releaseWorkflows(repo), /Invalid release targets/);
    }
    Deno.env.set("GITHUB_MIGRATION_APP", `78:10:43:${teamId}`);
    Deno.env.delete("GENUINECI_RELEASE_TARGETS");
    deepStrictEqual(releaseWorkflows(repo), []);
    const reserved = {
      ...repo,
      appId: "78",
      installationId: 10,
      repositoryId: 43,
    };
    deepStrictEqual(releaseWorkflows(reserved), [legacy]);
    deepStrictEqual(
      releaseWorkflows({ ...reserved, teamId: crypto.randomUUID() }),
      [],
    );
    Deno.env.set("GENUINECI_RELEASE_TARGETS", JSON.stringify([target]));
    deepStrictEqual(releaseWorkflows(reserved), [legacy]);
    deepStrictEqual(releaseWorkflows(repo), [path]);
  } finally {
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
  }
});

Deno.test("Published releases pin the tag once and isolate delivery credentials by event", async () => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const sql = database(),
    worker = database(undefined, "genuineci_build_worker");
  const team = crypto.randomUUID(), member = crypto.randomUUID();
  const host = team + ".test", path = "openci/delivery.dart";
  const repository = { id: 42, full_name: "org/app" };
  const tag = "v1.2.3", commit = "a".repeat(40), base = "b".repeat(40);
  const settings = {
    GITHUB_APP_ID: "77",
    GITHUB_API_BASE_URL: "https://" + host + "/api/v3",
    GITHUB_WEBHOOK_SECRET: "fixture",
    GITHUB_MIGRATION_APP: `78:10:43:${member}`,
    GITHUB_MIGRATION_WEBHOOK_SECRET: "other-fixture",
    GENUINECI_RELEASE_WORKFLOWS: path + ",openci/disabled.dart",
    GENUINECI_RELEASE_TARGETS: JSON.stringify([
      `77:${team}:9:42:${path}`,
      `77:${team}:9:42:openci/disabled.dart`,
    ]),
    PLANNER_URL: "http://planner.test/plan",
  };
  const saved = Object.keys(settings).map((k) => [k, Deno.env.get(k)] as const);
  for (const [k, v] of Object.entries(settings)) Deno.env.set(k, v);
  const original = globalThis.fetch, deliveries: string[] = [];
  async function send(event: string, payload: object) {
    const id = crypto.randomUUID();
    deliveries.push(id);
    const body = JSON.stringify({
      installation: { id: 9 },
      repository,
      ...payload,
    });
    const response = await handle(
      new Request("http://localhost/github-webhook", {
        method: "POST",
        body,
        headers: {
          "x-github-event": event,
          "x-github-delivery": id,
          "x-hub-signature-256": "sha256=" +
            createHmac("sha256", settings.GITHUB_WEBHOOK_SECRET).update(body)
              .digest("hex"),
        },
      }),
    );
    equal(response.status, 204);
  }
  async function run(event: string, branch: string, expected: string[]) {
    const release = event === "release";
    const workflows = [{ path, source: "void main() {}" }];
    globalThis.fetch = (input, init) => {
      equal(String(input), settings.PLANNER_URL);
      deepStrictEqual(JSON.parse(init!.body as string), {
        event,
        branch,
        workflows,
        changedFiles: null,
      });
      return Promise.resolve(Response.json({
        workflows: [{
          path,
          name: "delivery",
          machine: "linux-medium",
          skipped: false,
          flutterVersion: null,
          cancelPreviousRuns: false,
        }],
      }));
    };
    await sync(sql, (_repo, source, enabled) => {
      equal(source.releaseId, release ? 12 : undefined);
      equal(source.headSha, release ? "" : commit);
      deepStrictEqual(enabled, [path]);
      return Promise.resolve({
        workflows,
        changedFiles: null,
        checkoutSha: commit,
        baseSha: event === "pull_request" ? base : null,
      });
    }, (_repo, check) => {
      equal(check.headSha, commit);
      return Promise.resolve(80);
    });
    const [wake] =
      await sql`update private.build_dispatch set wake_token=gen_random_uuid(),
      wake_until=now()+interval '30 seconds' where worker_url is null returning wake_token`;
    const [job] = await sql<
      Claim[]
    >`select * from private.claim_build(${wake.wake_token})`;
    equal(job?.team_id, team);
    const steps = await workflowSteps(worker, job);
    equal(Boolean(job.live_site), event === "push" && branch === "develop");
    equal(Boolean(steps[2].livePush), Boolean(job.live_site));
    equal(steps[3].argv.at(-1), commit);
    const { environment } = await workflowEnvironment(
      worker,
      job,
      steps.at(-1)!,
    );
    const context = JSON.parse(environment!.OPENCI_CONTEXT);
    ok(context.runNumber >= 30000);
    const [limits] =
      await sql`select timeout_seconds from public.build_jobs where id=${job.job_id}`;
    equal(limits.timeout_seconds, release ? 7200 : 3600);
    equal(context.event, release ? "push" : event);
    equal(context.tagName, release ? tag : undefined);
    equal(context.checkoutSha, commit);
    if (release) {
      equal(context.branch, "refs/tags/" + tag);
      equal(context.commitSha, commit);
      Deno.env.set("GENUINECI_RELEASE_TARGETS", "[]");
      await rejects(workflowSteps(worker, job), /Release workflow unavailable/);
      Deno.env.set(
        "GENUINECI_RELEASE_TARGETS",
        settings.GENUINECI_RELEASE_TARGETS,
      );
    }
    deepStrictEqual(
      Object.keys(environment!).filter((k) => k.startsWith("FIXTURE_")).sort(),
      expected,
    );
    await sql`update public.build_jobs set cancel_requested_at=now() where id=${job.job_id}`;
    await runBuild(worker, job, () => ({
      run: () => Promise.reject(Error("cancelled")),
      recover: () => Promise.reject(Error("unexpected recovery")),
    }), []);
  }
  try {
    const [state] = await sql`select worker_url is null and wake_token is null
      and (select worker_url is null from private.github_dispatch)
      and not exists(select from private.build_requests) as idle from private.build_dispatch`;
    ok(
      state.idle,
      "Use a fresh local Supabase instance with dispatch disabled",
    );
    await sql`insert into auth.users(id) values(${member})`;
    await sql`insert into public.teams(id,name) values(${team},'Delivery test')`;
    await sql`insert into private.build_number_floors values (${team},30000)`;
    await sql`insert into public.team_members(team_id,user_id) values(${team},${member})`;
    await sql`insert into public.github_repositories
      (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,default_branch,linux_ci,linux_workflows)
      values (${team},${host},77,9,42,1,'org/app','develop',true,array[${path}])`;
    for (
      const [name, event, workflow] of [
        ["FIXTURE_GENERAL", null, path],
        ["FIXTURE_HOSTING", "hosting", path],
        ["FIXTURE_RELEASE", "release", path],
        ["FIXTURE_OTHER", "release", "openci/other.dart"],
      ]
    ) {
      const [key] =
        await sql`select private.manage_team_secret(${member},${team},'create',null,${name},'dummy') as id`;
      if (event) {
        await sql`insert into private.delivery_secrets
        (secret_id,host,app_id,repository_id,workflows,event,production_branch)
        values (${key.id},${host},77,42,array[${workflow}],${event},${
          event === "hosting" ? "develop" : null
        })`;
      }
    }

    const release = {
      id: 12,
      tag_name: tag,
      draft: false,
      target_commitish: "develop",
    };
    await send("push", { ref: "refs/tags/" + tag, after: commit });
    await send("release", { action: "created", release });
    await send("release", {
      action: "published",
      release: { ...release, draft: true },
    });
    equal(
      (await sql`select from private.github_events where team_id=${team}`)
        .length,
      0,
    );
    // An identical path granted to a different repository or the migration
    // App must not trigger discovery on this installation.
    Deno.env.set(
      "GENUINECI_RELEASE_TARGETS",
      JSON.stringify([`77:${team}:9:41:${path}`]),
    );
    await send("release", {
      action: "published",
      release: { ...release, id: 11 },
    });
    let discoveries = 0;
    await sync(sql, () => {
      discoveries++;
      throw new Error("Unexpected release discovery");
    });
    equal(discoveries, 0);
    equal(
      (await sql`select due from private.github_events where team_id=${team}`)[
        0
      ].due,
      null,
    );
    equal(
      (await sql`select from public.build_jobs where team_id=${team}`).length,
      0,
    );
    Deno.env.set(
      "GENUINECI_RELEASE_TARGETS",
      settings.GENUINECI_RELEASE_TARGETS,
    );
    await send("release", { action: "published", release });
    await run("release", tag, ["FIXTURE_GENERAL", "FIXTURE_RELEASE"]);
    await send("release", { action: "published", release });
    const events =
      await sql`select source from private.github_events where team_id=${team} and source->>'releaseId'='12'`;
    equal(events.length, 1);
    equal(events[0].source.headSha, commit);
    await send("pull_request", {
      action: "opened",
      number: 7,
      pull_request: {
        head: { repo: repository, ref: "preview", sha: commit },
        base: { repo: repository, ref: "develop" },
      },
    });
    await run("pull_request", "develop", [
      "FIXTURE_GENERAL",
      "FIXTURE_HOSTING",
    ]);
    for (const branch of ["feature", "develop"]) {
      await send("push", { ref: "refs/heads/" + branch, after: commit });
      await run(
        "push",
        branch,
        branch === "develop"
          ? ["FIXTURE_GENERAL", "FIXTURE_HOSTING"]
          : ["FIXTURE_GENERAL"],
      );
    }
    // Simulate a live deploy already having a slot. The other deploy must
    // wait even when there is room for another VM.
    await sql.begin(async (tx) => {
      await tx`update private.build_dispatch set capacity=2,macos_capacity=null`;
      const [push] =
        await tx`select delivery_id from private.github_events where team_id=${team} and source->>'branch'='develop' and source->>'pullNumber' is null`;
      const create = async () =>
        (await tx`select private.schedule_workflow(${push.delivery_id},${path},'Hosting',null,${commit},null,false) id`)[
          0
        ].id;
      const first = await create(), second = await create();
      equal(
        (await tx`select job_id from private.next_build_request`)[0].job_id,
        first,
      );
      await tx`update private.build_requests set slot=1,run_id=gen_random_uuid() where job_id=${first}`;
      equal((await tx`select from private.next_build_request`).length, 0);
      await tx`update private.build_requests set live_site='another' where job_id=${first}`;
      equal(
        (await tx`select job_id from private.next_build_request`)[0].job_id,
        second,
      );
      throw new Error("rollback fixture");
    }).catch((err) => equal(err.message, "rollback fixture"));
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
    await sql`delete from pgmq.q_genuineci_builds where msg_id in
      (select message_id from private.build_requests where team_id=${team})`;
    await sql`delete from private.build_requests where team_id=${team}`;
    await sql`delete from public.teams where id=${team}`;
    if (deliveries.length) {
      await sql`delete from private.github_deliveries where delivery_id in ${
        sql(deliveries)
      }`;
    }
    await sql`delete from auth.users where id=${member}`;
    await Promise.all([sql.end(), worker.end()]);
  }
});
