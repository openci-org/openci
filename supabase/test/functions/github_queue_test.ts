import { deepStrictEqual, equal, ok, rejects } from "node:assert/strict";
import { createHmac, generateKeyPairSync } from "node:crypto";
import { database } from "../../functions/_shared/database.ts";
import type { Check } from "../../functions/_shared/github_build.ts";
import type { Exec } from "../../functions/_shared/incus.ts";
import { type Claim, runBuild } from "../../functions/build-worker/build.ts";
import { workflowSteps } from "../../functions/build-worker/workflow.ts";
import { postQr } from "../../functions/build-worker/qr_comment.ts";
import { qrDir } from "../../functions/build-worker/qr_output.ts";
import { sync } from "../../functions/github-builds/index.ts";
import { handle } from "../../functions/github-webhook/index.ts";

for (const root of ["genuineci", "openci"]) {
  Deno.test(`Signed PR to Linux and macOS, Checks, pinned retry and revocation (${root})`, () =>
    signedPR(root));
}

Deno.test("Migration delivery, Checks, checkout, retry and removal stay on the original App", () =>
  signedPR("genuineci", true));

async function signedPR(root: string, migrating = false) {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const sql = database(),
    worker = database(undefined, "genuineci_build_worker"),
    team = crypto.randomUUID(),
    member = crypto.randomUUID();
  const host = team + ".example.test",
    delivery = crypto.randomUUID(),
    macDelivery = crypto.randomUUID(),
    removal = crypto.randomUUID(),
    fork = crypto.randomUUID();
  const key = generateKeyPairSync("rsa", { modulusLength: 2048 })
    .privateKey.export({ type: "pkcs8", format: "pem" }).toString();
  const settings: Record<string, string> = {
    GITHUB_APP_ID: migrating ? "88" : "77",
    GITHUB_API_BASE_URL: "https://" + host + "/api/v3",
    GITHUB_APP_PRIVATE_KEY: migrating ? "unused-primary-key" : key,
    GITHUB_WEBHOOK_SECRET: migrating ? "primary" : "fixture",
    ...(migrating
      ? {
        GITHUB_MIGRATION_APP: "77:9:42:" + team,
        GITHUB_MIGRATION_APP_PRIVATE_KEY: key,
        GITHUB_MIGRATION_WEBHOOK_SECRET: "fixture",
      }
      : {}),
    PLANNER_URL: "http://planner.test/plan",
    BUILD_CACHE_URL: "https://ci.example.test/functions/v1/build-cache",
    LIGHTNING_WORKFLOWS: root + "/supabase/ci.dart",
    GENUINECI_FORK_WORKFLOWS: root + "/supabase/ci.dart",
    GENUINECI_PR_QR_TARGETS: JSON.stringify({
      ["77:" + team + ":9:42:" + root + "/macos.dart"]: ["tester.example.test"],
      ["77:" + team + ":9:42:" + root + "/supabase/ci.dart"]: [
        "tester.example.test",
      ],
    }),
    LIGHTNING_APK_SHA256: "f".repeat(64),
  };
  const saved = new Map(Object.keys(settings).map((k) => [k, Deno.env.get(k)]));
  for (const [k, v] of Object.entries(settings)) Deno.env.set(k, v);
  const original = globalThis.fetch;
  const headSha = "a".repeat(40),
    baseSha = "b".repeat(40),
    checkoutSha = "c".repeat(40);
  const repository = { id: 42, full_name: "org/app", private: false };
  const path = root + "/supabase/ci.dart", name = "ci: Supabase";
  const macPath = root + "/macos.dart";
  const workflows = [path, macPath].map((path) => ({
    path,
    source: "void main() {}",
  }));
  const changedFiles = ["supabase/config.toml"];
  const token = "test-checkout-token", basic = btoa("x-access-token:" + token);
  let revoked = false, probes = 0;
  let planningFork = false;
  globalThis.fetch = (input, init) => {
    const url = new URL(String(input));
    if (url.href === settings.PLANNER_URL) {
      deepStrictEqual(JSON.parse(init!.body as string), {
        event: "pull_request",
        ...(planningFork ? { fork: true } : {}),
        branch: "develop",
        workflows: planningFork ? workflows.slice(0, 1) : workflows,
        changedFiles,
      });
      return Promise.resolve(
        Response.json({
          workflows: [{
            path,
            name,
            machine: "linux-large",
            flutterVersion: "3.50.3",
            cancelPreviousRuns: true,
            skipped: false,
          }, {
            path: macPath,
            name: "macOS",
            machine: "macos-latest",
            flutterVersion: "3.50.3",
            cancelPreviousRuns: true,
            skipped: false,
          }],
        }),
      );
    }
    equal(url.host, host);
    if (url.pathname === "/api/v3/app/installations/9/access_tokens") {
      equal(probes, 3);
      deepStrictEqual(JSON.parse(init!.body as string), {
        repository_ids: [42],
        permissions: { contents: "read" },
      });
      return Promise.resolve(Response.json({ token }));
    }
    equal(url.pathname, "/api/v3/installation/token");
    equal(init?.method, "DELETE");
    equal(new Headers(init.headers).get("authorization"), "Bearer " + token);
    revoked = true;
    return Promise.resolve(new Response(null, { status: 204 }));
  };
  async function send(
    id = delivery,
    secret = "fixture",
    app_id?: number,
    expected = 204,
  ) {
    const remove = id === removal;
    const head = id === fork
      ? { id: 43, full_name: "outside/app" }
      : repository;
    const body = JSON.stringify({
      installation: { id: 9, app_id },
      repository,
      ...(remove ? { action: "removed", repositories_removed: [repository] } : {
        action: "opened",
        number: 3,
        pull_request: {
          head: { repo: head, ref: "feature", sha: headSha },
          base: { repo: repository, ref: "develop" },
        },
      }),
    });
    const response = await handle(
      new Request("http://localhost/github-webhook", {
        method: "POST",
        body,
        headers: {
          "x-github-delivery": id,
          "x-github-event": remove
            ? "installation_repositories"
            : "pull_request",
          "x-hub-signature-256": "sha256=" +
            createHmac("sha256", secret).update(body)
              .digest("hex"),
        },
      }),
    );
    equal(response.status, expected);
  }
  const checks: Check[] = [];
  const flush = (expected: string[] | null = null) =>
    sync(sql, (repo, source, enabled) => {
      equal(repo.appId, "77");
      equal(repo.teamId, team);
      equal(source.headSha, headSha);
      equal(source.forkRepositoryId, planningFork ? 43 : undefined);
      deepStrictEqual(enabled, expected);
      return Promise.resolve({
        workflows: planningFork ? workflows.slice(0, 1) : workflows,
        changedFiles,
        checkoutSha,
        baseSha,
      });
    }, (repo, check) => {
      equal(repo.appId, "77");
      equal(repo.teamId, team);
      checks.push(check);
      return Promise.resolve(15);
    });
  const claim = () =>
    sql.begin(async (tx) => {
      const [wake] =
        await tx`update private.build_dispatch set wake_token=gen_random_uuid(),
      wake_until=now()+interval '30 seconds' where worker_url is null returning wake_token`;
      const [row] = await tx<
        Claim[]
      >`select * from private.claim_build(${wake.wake_token})`;
      equal(row.team_id, team);
      return row;
    });
  const retry = (user: string, job: string) =>
    sql.begin(async (tx) => {
      await tx`set local role authenticated`;
      await tx`select set_config('request.jwt.claim.sub',${user},true)`;
      const [row] = await tx`select public.retry_build(${job}) id`;
      return row.id;
    });
  async function cancel(row: Claim) {
    await sql`update public.build_jobs set cancel_requested_at=now() where id=${row.job_id}`;
    await runBuild(worker, row, () => ({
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
    await sql`insert into public.teams(id,name) values(${team},'GitHub queue test')`;
    await sql`insert into public.team_members(team_id,user_id) values(${team},${member})`;
    await sql`insert into public.github_repositories
      (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,default_branch,linux_ci)
      values (${team},${host},77,9,42,1,'org/app','develop',true)`;
    await sql`select private.manage_team_secret(${member},${team},'create',null,'DEPLOY_TOKEN','sample')`;
    if (migrating) {
      await send(delivery, "primary", 77, 400);
      await send(delivery, "fixture", 88, 400);
      await send(delivery, "primary");
      Deno.env.set("GITHUB_MIGRATION_APP", "77:9:42:" + crypto.randomUUID());
      await send();
      Deno.env.set("GITHUB_MIGRATION_APP", settings.GITHUB_MIGRATION_APP);
      Deno.env.set("GITHUB_MIGRATION_WEBHOOK_SECRET", "primary");
      await send(delivery, "primary", undefined, 503);
      Deno.env.set("GITHUB_MIGRATION_WEBHOOK_SECRET", "fixture");
      equal(
        (await sql`select 1 from private.github_deliveries where delivery_id=${delivery}`)
          .length,
        0,
      );
    }
    await send();
    await flush();
    await rejects(
      sql`select private.schedule_workflow(${delivery},${path},'CI',null,
        ${checkoutSha},${baseSha},false,'macos-latest')`,
      { code: "P0002" },
    );
    await send();
    await flush();
    const run = await claim();
    equal(run.machine, "linux-large");
    await sql`update public.github_repositories set linux_workflows=array[${path}] where team_id=${team}`;
    await flush();
    const commands: string[][] = [];
    const exec: Exec = (argv, output, options) => {
      if (argv.includes(qrDir)) {
        deepStrictEqual(argv.slice(0, 4), [
          "/usr/sbin/runuser",
          "-u",
          "admin",
          "--",
        ]);
        equal(options?.environment, undefined);
        ok(argv.includes("/bin/mkdir") || argv.includes("/usr/bin/find"));
        return Promise.resolve(0);
      }
      if (argv.includes("/usr/bin/getent")) {
        deepStrictEqual(argv, [
          "/usr/sbin/runuser",
          "-u",
          "admin",
          "--",
          "/usr/bin/timeout",
          "3",
          "/usr/bin/getent",
          "ahosts",
          host,
        ]);
        equal(options?.environment, undefined);
        return Promise.resolve([2, 124, 0][probes++]);
      }
      commands.push(argv.slice(4));
      const env = options?.environment;
      if (argv.includes("fetch")) {
        equal(env?.GIT_AUTH_HEADER, "Authorization: Basic " + basic);
        output("stderr", new TextEncoder().encode(token + " " + basic));
      } else {
        equal(env?.GIT_AUTH_HEADER, undefined);
      }
      if (argv.includes("checkout")) ok(revoked);
      equal(env?.DEPLOY_TOKEN, argv.includes(path) ? "sample" : undefined);
      if (!argv.includes(path)) equal(env?.OPENCI_CACHE_TOKEN, undefined);
      if (argv.includes(path)) {
        equal(env?.OPENCI_PR_QR_OUTPUT, qrDir);
        equal(env?.OPENCI_CACHE_BACKEND, "supabase");
        equal(env?.OPENCI_CACHE_URL, settings.BUILD_CACHE_URL);
        equal(env?.OPENCI_LIGHTNING_SHA256, settings.LIGHTNING_APK_SHA256);
        ok(/^[0-9a-f]{64}$/.test(env!.OPENCI_CACHE_TOKEN));
        output("stdout", new TextEncoder().encode(env!.OPENCI_CACHE_TOKEN));
        equal(env?.JAVA_HOME, "/usr/lib/jvm/java-17-openjdk-amd64");
        ok(env?.PATH.split(":").includes(env.JAVA_HOME + "/bin"));
        equal(env?.GRADLE_OPTS, "-Dorg.gradle.jvmargs=-Xmx3g");
        const context = JSON.parse(env!.OPENCI_CONTEXT);
        deepStrictEqual([
          context.event,
          context.headSha,
          context.baseSha,
          context.checkoutSha,
          context.runNumber,
        ], ["pull_request", headSha, baseSha, checkoutSha, 1]);
      }
      return Promise.resolve(0);
    };
    await runBuild(
      sql,
      run,
      () => ({
        run: (work) => work(exec),
        recover: () => Promise.reject(Error("unexpected recovery")),
      }),
      [],
    );
    // Turning off new builds must still let pending Check updates drain.
    await sql`update public.github_repositories set linux_ci=false where team_id=${team}`;
    await rejects(retry(member, run.job_id), { code: "42501" });
    await flush();
    deepStrictEqual(
      checks,
      ["queued", "running", "succeeded"].map((status, i) => ({
        name: `GenuineCI / ${name}`,
        headSha,
        jobId: run.job_id,
        checkId: i ? 15 : null,
        status,
      })),
    );
    equal(commands[2].at(-1), checkoutSha);
    deepStrictEqual(commands[3], ["git", "checkout", "--detach", checkoutSha]);
    deepStrictEqual(commands.at(-1), [
      "/home/admin/fvm/versions/3.50.3/bin/dart",
      "run",
      path,
    ]);
    const logs =
      await sql`select c.entries from public.build_log_chunks c join public.build_steps s
        on s.id=c.step_id where c.run_id=${run.run_id} order by s.position`;
    deepStrictEqual(logs.map((log) => log.entries[0].text), ["*** ***", "***"]);

    await sql`update public.github_repositories set linux_ci=true,linux_workflows=null where team_id=${team}`;
    await rejects(retry(crypto.randomUUID(), run.job_id), { code: "42501" });
    const id = await retry(member, run.job_id);
    const next = await claim();
    equal(next.job_id, id);
    equal(next.machine, run.machine);
    const steps = await workflowSteps(sql, next);
    deepStrictEqual(steps[2].fetch, {
      appId: "77",
      teamId: team,
      repositoryId: 42,
      installationId: 9,
      fullName: "org/app",
    });
    if (migrating) {
      Deno.env.set("GITHUB_MIGRATION_APP", "77:10:42:" + team);
      await rejects(workflowSteps(sql, next), /expired/);
      Deno.env.set("GITHUB_MIGRATION_APP", settings.GITHUB_MIGRATION_APP);
      await send(removal, "primary");
      await workflowSteps(sql, next);
    }
    equal(steps[3].argv.at(-1), checkoutSha);
    equal(steps.at(-1)?.environment?.OPENCI_RUN_NUMBER, "2");
    await send(removal);
    const [secret] =
      await sql`select name from private.build_secrets(${next.job_id},${next.run_id},${next.owner})`;
    equal(secret, undefined);
    await rejects(workflowSteps(sql, next), /expired/);
    await rejects(retry(member, run.job_id), { code: "42501" });

    await cancel(next);
    // Even if the planner also returns an approved macOS path, only the
    // explicitly enabled fork job runs. Check both worker and SQL guards.
    await sql`update public.github_repositories set needs_authorization=false,
      linux_workflows=array[${path}],macos_workflows=array[${macPath}] where team_id=${team}`;
    planningFork = true;
    await send(fork);
    await flush([path]);
    planningFork = false;
    const outside = await claim();
    equal(outside.machine, "linux-large");
    const forkSteps = await workflowSteps(worker, outside);
    deepStrictEqual(forkSteps[2].argv.slice(-3), [
      "origin",
      checkoutSha,
      baseSha,
    ]);
    equal(forkSteps[2].fetch, "anonymous");
    equal(forkSteps.at(-1)?.environment?.OPENCI_PR_QR_OUTPUT, "");
    equal(forkSteps.at(-1)?.qr, undefined);
    equal(
      forkSteps[2].argv.some((arg) => arg.includes("GIT_AUTH_HEADER")),
      false,
    );
    deepStrictEqual(forkSteps[4].argv, [
      "git",
      "restore",
      "--source=" + baseSha,
      "--worktree",
      "--",
      root,
    ]);
    equal(forkSteps.at(-1)?.argv.at(-1), path);
    ok(forkSteps.every((step) => !step.useSecrets && !step.lightning));
    const { job_id, run_id, owner } = outside;
    const [leak] =
      await worker`select name from private.build_secrets(${job_id},${run_id},${owner})`;
    equal(leak, undefined);
    Deno.env.delete("GENUINECI_FORK_WORKFLOWS");
    await rejects(workflowSteps(worker, outside), /Fork workflow unavailable/);
    Deno.env.set("GENUINECI_FORK_WORKFLOWS", path);
    const guest: Exec = async (argv, _output, options) => {
      const env = options?.environment;
      equal(env?.GIT_AUTH_HEADER, undefined);
      equal(env?.OPENCI_CACHE_TOKEN, undefined);
      equal(env?.DEPLOY_TOKEN, undefined);
      if (argv.includes("pub")) {
        // Test the grant while step six (normally eligible) is running.
        const [cache] = await worker`select private.issue_build_cache(
          ${job_id},${run_id},${owner},${"8".repeat(64)}) as issued`;
        equal(cache.issued, false);
      }
      return 0;
    };
    await runBuild(worker, outside, () => ({
      run: (work) => work(guest),
      recover: () => Promise.reject(Error("unexpected recovery")),
    }), []);
    const [completed] =
      await sql`select status from public.build_jobs where id=${job_id}`;
    equal(completed.status, "succeeded");

    // A null Linux filter did not opt into macOS. Approve one macOS path,
    // then verify that switching platforms cannot reuse the other's grant.
    await sql`update public.github_repositories set needs_authorization=false,
      linux_workflows='{}',macos_workflows=array[${macPath}] where team_id=${team}`;
    await send(macDelivery);
    await flush([macPath]);
    const mac = await claim();
    equal(mac.machine, "macos-latest");
    const secretCount = async () =>
      (await worker`select name from private.build_secrets(${mac.job_id},${mac.run_id},${mac.owner})`)
        .length;
    equal(await secretCount(), 1);
    const last = (await workflowSteps(worker, mac)).at(-1)!;
    deepStrictEqual(last.argv, [
      "/Users/admin/fvm/versions/3.50.3/bin/dart",
      "run",
      macPath,
    ]);
    equal(last.cwd, "/Users/admin/openci-build");
    equal(last.environment?.JAVA_HOME, undefined);
    equal(last.environment?.GRADLE_OPTS, undefined);
    equal(last.environment?.HOME, "/Users/admin");
    equal(last.environment?.OPENCI_PR_QR_OUTPUT, qrDir);
    ok(last.qr);
    const post = () =>
      postQr(worker, mac, last.qr!, [{
        url: "https://tester.example.test/app",
        lang: "en",
        width: 180,
        height: 180,
      }], new AbortController().signal);
    let issued = 0;
    globalThis.fetch = (input, init) => {
      const { pathname } = new URL(String(input));
      if (pathname === "/api/v3/app/installations/9/access_tokens") {
        issued++;
        deepStrictEqual(JSON.parse(init!.body as string), {
          repository_ids: [42],
          permissions: { contents: "write", pull_requests: "write" },
        });
        return Promise.resolve(Response.json({ token: "qr-only" }));
      }
      equal(new Headers(init?.headers).get("authorization"), "Bearer qr-only");
      if (pathname === "/api/v3/repos/org/app/pulls/3") {
        return Promise.resolve(Response.json({ state: "closed" }));
      }
      equal(pathname, "/api/v3/installation/token");
      equal(init?.method, "DELETE");
      return Promise.resolve(new Response(null, { status: 204 }));
    };
    await post();
    equal(issued, 1);
    await sql`update public.github_repositories set macos_workflows='{}',
      linux_workflows=null where team_id=${team}`;
    equal(await secretCount(), 0);
    await rejects(post(), /grant expired/);
    equal(issued, 1);
    await rejects(workflowSteps(worker, mac), /expired/);
    await cancel(mac);
    await rejects(retry(member, mac.job_id), { code: "42501" });
    await sql`update public.github_repositories set macos_workflows=array[${macPath}] where team_id=${team}`;
    const macRetryId = await retry(member, mac.job_id);
    const macRetry = await claim();
    equal(macRetry.job_id, macRetryId);
    equal(macRetry.machine, mac.machine);
    const uid = crypto.randomUUID();
    await worker`update private.build_requests set orchard_uid=${uid}
      where run_id=${macRetry.run_id} and not recovering`;
    await sql`delete from public.teams where id=${team}`;
    await sql`update private.build_requests set heartbeat_at=now()-interval '3 minutes'
      where job_id=${macRetryId}`;
    const orphan = await claim();
    ok(orphan.recovering);
    equal(orphan.machine, mac.machine);
    equal(orphan.orchard_uid, uid);
    equal(orphan.run_id, macRetry.run_id);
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
    await sql`delete from private.github_deliveries where delivery_id in (${delivery},${macDelivery},${removal},${fork})`;
    await sql`delete from auth.users where id=${member}`;
    await Promise.all([sql.end(), worker.end()]);
  }
}

Deno.test("Only enabled workflows run, a late revision cannot supersede a newer PR", async () => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const { receiveBuild } = await import(
    "../../functions/github-webhook/build.ts"
  );
  const sql = database(), team = crypto.randomUUID(), host = team + ".test";
  const old = "a".repeat(40),
    head = "b".repeat(40),
    repository = { id: 8, full_name: "owner/app", private: false };
  const ids = Array.from({ length: 11 }, () => crypto.randomUUID());
  const send = (i: number, kind: string, payload: object) =>
    receiveBuild(sql, "77", ids[i], kind, {
      repository,
      installation: { id: 9 },
      ...payload,
    });
  const pr = (action: string, sha: string, repo = repository) => ({
    action,
    number: 1,
    before: old,
    pull_request: {
      head: { sha, ref: "feature", repo },
      base: { ref: "main", repo: repository },
    },
  });
  const settings = {
    GITHUB_APP_ID: "77",
    GITHUB_MIGRATION_APP: "78:20:21:" + crypto.randomUUID(),
    GITHUB_API_BASE_URL: "https://" + host + "/api/v3",
    PLANNER_URL: "http://planner.test/plan",
    GENUINECI_FORK_WORKFLOWS: "",
  };
  const saved = Object.keys(settings).map((k) => [k, Deno.env.get(k)] as const);
  for (const [k, v] of Object.entries(settings)) Deno.env.set(k, v);
  const original = globalThis.fetch;
  const paths = ["openci/ci.dart", "openci/deploy.dart"];
  globalThis.fetch = () =>
    Promise.resolve(Response.json({
      workflows: paths.map((path) => ({
        name: path,
        path,
        machine: "linux-medium",
        skipped: true,
        cancelPreviousRuns: true,
        flutterVersion: null,
      })),
    }));
  try {
    await sql`insert into public.teams(id,name) values(${team},'CI filters')`;
    await sql`insert into public.github_repositories
      (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,default_branch,linux_workflows)
      values (${team},${host},77,9,8,1,'owner/app','main',array['openci/ci.dart'])`;
    const push = { ref: "refs/heads/main", after: head };
    await send(0, "push", push);
    await send(5, "push", { ...push, installation: { id: 999 } });
    await sql`update public.github_repositories set linux_ci=true where team_id=${team}`;
    await send(0, "push", push);
    // Only the matching paused delivery was consumed. The unknown installation
    // cannot reserve the delivery ID used by the legitimate push below.
    equal(
      (await sql`select from private.github_events where team_id=${team}`)
        .length,
      0,
    );
    await send(
      1,
      "pull_request",
      pr("opened", head, { ...repository, id: 66 }),
    );
    await sync(sql, () => Promise.reject(Error("Forks must be opted in")));
    await send(2, "push", { ...push, deleted: true });
    await send(3, "pull_request", pr("opened", old));
    await send(4, "pull_request", pr("synchronize", head));
    await send(5, "push", push);
    const due =
      await sql`select source from private.active_events where team_id=${team} and due is not null order by received_at`;
    deepStrictEqual(due.map((r) => [r.source.pullNumber, r.source.headSha]), [[
      1,
      head,
    ], [null, head]]);
    for (let n = 0; n < 2; n++) {
      await sync(sql, (repo, _source, enabled) => {
        equal(repo.appId, "77");
        equal(repo.teamId, team);
        deepStrictEqual(enabled, [paths[0]]);
        return Promise.resolve({
          workflows: [{ path: paths[0], source: "" }],
          changedFiles: [],
          checkoutSha: head,
          baseSha: null,
        });
      }, () => Promise.resolve(91));
    }
    const jobs =
      await sql`select workflow_name,status from public.build_jobs where team_id=${team}`;
    equal(jobs.length, 2);
    ok(
      jobs.every((j) => j.workflow_name === paths[0] && j.status === "skipped"),
    );

    // Only a base change replans an edited PR. Retargeting a fork preserves
    // its identity, even if the head later disappears before closure.
    const changes = { base: { ref: { from: "previous" } } };
    await send(6, "pull_request", {
      ...pr("edited", head),
      changes: { title: { from: "old title" } },
    });
    await send(7, "pull_request", { ...pr("edited", head), changes });
    await send(8, "pull_request", {
      ...pr("edited", head, { ...repository, id: 66 }),
      changes,
      number: 2,
    });
    const pending = async () =>
      (await sql`select source from private.active_events
        where team_id=${team} and due is not null order by source->>'pullNumber'`)
        .map(({ source }) => [source.pullNumber, source.forkRepositoryId]);
    deepStrictEqual(await pending(), [[1, undefined], [2, 66]]);
    await send(9, "pull_request", {
      action: "closed",
      number: 2,
      pull_request: { head: { repo: null }, base: { repo: repository } },
    });
    deepStrictEqual(await pending(), [[1, undefined]]);
    await send(10, "pull_request", pr("closed", head));
    deepStrictEqual(await pending(), []);
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
    await sql`delete from public.teams where id=${team}`;
    await sql`delete from private.github_deliveries where delivery_id in ${
      sql(ids)
    }`;
    await sql.end();
  }
});
