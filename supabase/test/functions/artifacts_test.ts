import { deepStrictEqual, equal, ok, rejects } from "node:assert/strict";
import { createHash } from "node:crypto";
import { database } from "../../functions/_shared/database.ts";
import { handle, validAction } from "../../functions/build-artifacts/index.ts";
import {
  workflowEnvironment,
  workflowSteps,
} from "../../functions/build-worker/workflow.ts";
import type { Claim } from "../../functions/build-worker/build.ts";

const sha = (value: string | Uint8Array) =>
  createHash("sha256").update(value).digest("hex");
const url = "https://ci.test/functions/v1/build-artifacts";

Deno.test("rejects unsafe Golden commands, path traversal and partial snapshots", () => {
  const request = {
    teamId: crypto.randomUUID(),
    repository: "org/repo",
    action: "upload",
    requestId: "c".repeat(32),
    package: ".",
    flutter: "3.50.3",
    size: 4,
    sha: sha("data"),
  };
  ok(validAction(request));
  for (
    const invalid of [
      { package: "../other" },
      { package: "app/.git/config" },
      { size: 129 * 1024 * 1024 + 1 },
      { base: "f".repeat(40) },
      { flutter: "../bin" },
      { requestId: "bad" },
      { teamId: 2 },
    ]
  ) {
    equal(validAction({ ...request, ...invalid }), false);
  }
});

Deno.test("Golden snapshot to queue to isolated render to member-only result; artifact writes stop with the lease", async () => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const db = database(), discard = new Error("rollback");
  const savedFetch = globalThis.fetch;
  const prevURL = Deno.env.get("BUILD_ARTIFACT_URL");
  const prevSource = Deno.env.get("GOLDEN_STEP_SOURCE");
  Deno.env.set("BUILD_ARTIFACT_URL", url);
  Deno.env.set("GOLDEN_STEP_SOURCE", "void main(){}");
  const objects = new Map<string, Uint8Array>();
  globalThis.fetch = async (input, init) => {
    const target = String(input);
    ok(target.startsWith("http://storage:5000/object/"));
    equal(
      new Headers(init?.headers).get("authorization"),
      "Bearer service-key",
    );
    equal(init?.redirect, "error");
    const key = target.split("/").at(-1)!;
    if (init?.method === "POST") {
      equal(new Headers(init.headers).get("x-upsert"), "false");
      objects.set(
        key,
        new Uint8Array(await new Response(init.body).arrayBuffer()),
      );
      return new Response(null, { status: 200 });
    }
    return new Response(objects.get(key) as Uint8Array<ArrayBuffer>);
  };
  try {
    await rejects(
      db.begin(async (tx) => {
        const sql = tx as unknown as typeof db;
        const [dispatch] =
          await sql`update private.build_dispatch set capacity=10 where worker_url is null
        and not exists(select from private.build_requests) returning capacity`;
        ok(dispatch, "use a local database with disabled dispatch");
        const user = crypto.randomUUID(),
          other = crypto.randomUUID(),
          team = crypto.randomUUID();
        await sql`insert into auth.users(id) values(${user}),(${other})`;
        await sql`insert into public.teams(id,name) values(${team},'Artifact')`;
        await sql`insert into public.team_members(team_id,user_id) values(${team},${user})`;
        const repo = "org/" + team;
        await sql`insert into public.github_repositories
        (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,default_branch,linux_ci)
        values(${team},'github.com',113377,7,9,1,${repo},'main',true)`;
        async function call(
          method: string,
          query = "",
          body?: string,
          token?: string,
          uid = user,
          checksum?: string,
        ) {
          await sql`set local role genuineci_artifact_api`;
          const result = await handle(
            new Request(url + query, {
              method,
              body,
              headers: {
                ...(token ? { authorization: "Bearer " + token } : {}),
                ...(body
                  ? {
                    "content-length": String(body.length),
                    "x-genuineci-sha256": checksum ?? sha(body),
                  }
                  : {}),
              },
            }),
            sql,
            "service-key",
            () => Promise.resolve(token ? null : uid),
          );
          await sql`reset role`;
          return result;
        }
        const base = {
          teamId: team,
          repository: repo,
          package: ".",
          base: null,
          flutter: "3.50.3",
          requestId: "f".repeat(32),
          size: 4,
          sha: sha("data"),
        };
        async function post(action: string) {
          const response = await call(
            "POST",
            "",
            JSON.stringify({ ...base, action }),
          );
          equal(response.status, 200);
          return response.json();
        }
        equal((await post("prepare")).uid, user);
        const [privileges] = await sql`select has_function_privilege(
          'genuineci_artifact_api','private.golden_transfer(uuid,jsonb)','execute') as bypass`;
        equal(privileges.bypass, false);
        await sql`update private.billing_settings set mode='test',verify_url='http://invalid.test'`;
        deepStrictEqual(await post("upload"), { status: "CARD_REQUIRED" });
        equal(
          (await sql`select from private.golden_requests where team_id=${team}`)
            .length,
          0,
        );
        await sql`update private.billing_settings set mode='shadow'`;
        const input = (await post("upload")).url;
        equal(
          (await call("PUT", "?file=" + input, "data", undefined, other))
            .status,
          403,
        );
        equal((await call("PUT", "?file=" + input, "evil")).status, 409);
        equal((await call("PUT", "?file=" + input, "data")).status, 201);
        equal((await call("PUT", "?file=" + input, "data")).status, 204);
        equal((await call("GET", "?file=" + input)).status, 403);
        await sql`update private.billing_settings set mode='test'`;
        deepStrictEqual(await post("start"), { status: "CARD_REQUIRED" });
        equal(
          (await sql`select from private.build_requests where team_id=${team}`)
            .length,
          0,
        );
        await sql`update private.billing_settings set mode='self_hosted'`;
        const job = (await post("start")).id;
        equal((await post("start")).id, job);
        equal((await post("status")).status, "QUEUED");
        await sql`update private.billing_settings set mode='test'`;
        equal((await post("status")).status, "CARD_REQUIRED");
        await sql`insert into private.billing_accounts(team_id,mode,customer_id,session_id,
          consent_by,consent_at,terms,registered,verified_at)
          values(${team},'test','cus_fixture','cs_fixture',${user},now(),
            'ci-jpy1-tax-included-monthly-v1',true,now()-interval '1 hour')`;
        // A registered account waiting for a fresh check is distinct from a
        // missing card. The queue independently rejects stale authorization.
        equal((await post("status")).status, "QUEUED");
        equal((await sql`select * from private.next_build_request`).length, 0);
        await sql`update private.billing_accounts set verified_at=null where team_id=${team}`;
        equal((await post("status")).status, "CARD_REQUIRED");
        await sql`delete from private.billing_accounts where team_id=${team}`;
        await sql`update private.billing_settings set mode='self_hosted'`;

        async function claim(position: number) {
          const [wake] =
            await sql`update private.build_dispatch set wake_token=gen_random_uuid(),
          wake_until=now()+interval '30 seconds' returning wake_token`;
          const [row] =
            await sql`select * from private.claim_build(${wake.wake_token})`;
          await sql`insert into public.build_steps(team_id,run_id,position) values(${team},${row.run_id},${position})`;
          return row as Claim;
        }
        const run = await claim(2);
        equal(run.job_id, job);
        const steps = await workflowSteps(sql, run);
        equal(steps.length, 2);
        equal(steps[0].stdin, "void main(){}");
        equal(steps[1].useSecrets, undefined);
        await sql`set local role genuineci_build_worker`;
        const { environment, masks } = await workflowEnvironment(
          sql,
          run,
          steps[1],
        );
        await sql`reset role`;
        const token = environment!.OPENCI_ARTIFACT_TOKEN;
        ok(masks.has(token));
        equal(environment!.OPENCI_GOLDEN_PACKAGE, ".");
        equal(await (await call("GET", "", undefined, token)).text(), "data");
        equal((await call("PUT", "", "result", token)).status, 201);
        equal((await post("status")).status, "RUNNING");
        await sql`update public.build_jobs set status='succeeded' where id=${job}`;
        await sql`update private.billing_settings set mode='test'`;
        const done = await post("status");
        equal(done.status, "SUCCESS");
        await sql`update private.billing_settings set mode='self_hosted'`;
        equal(
          (await call("GET", "?file=" + done.url, undefined, undefined, other))
            .status,
          403,
        );
        equal(await (await call("GET", "?file=" + done.url)).text(), "result");

        const delivery = crypto.randomUUID(),
          headSha = "a".repeat(40),
          path = "genuineci/ci.dart";
        await sql`insert into private.github_deliveries(delivery_id) values(${delivery})`;
        await sql`insert into private.github_events(delivery_id,team_id,host,app_id,installation_id,repository_id,full_name,source)
        values(${delivery},${team},'github.com',113377,7,9,${repo},${
          sql.json({ branch: "main", headSha, pullNumber: null })
        })`;
        await sql`select private.schedule_workflow(${delivery},${path},'test',null,${headSha},null,false)`;
        const ci = await claim(6);
        const key = "c".repeat(64);
        const issued =
          await sql`select * from private.issue_artifacts(${ci.run_id},${ci.owner},${
            sha(key)
          })`;
        equal(issued.length, 1);
        equal((await call("PUT", "?name=app.apk", "content", key)).status, 201);
        const list = JSON.stringify({ action: "list", runId: ci.run_id });
        const { files } = await (await call("POST", "", list)).json();
        deepStrictEqual(files.map((file: { name: string }) => file.name), [
          "app.apk",
        ]);
        equal(
          await (await call("GET", "?file=" + files[0].id)).text(),
          "content",
        );
        equal(
          (await call(
            "GET",
            "?file=" + files[0].id,
            undefined,
            undefined,
            other,
          )).status,
          403,
        );
        await sql`update public.build_jobs set cancel_requested_at=now() where id=${ci.job_id}`;
        const active =
          await sql`select from private.artifact_leases where artifact_hash=${
            sha(key)
          }`;
        equal(active.length, 0);
        await sql`update private.artifact_files set expires_at=now() where id=${
          files[0].id
        }`;
        equal((await call("GET", "?file=" + files[0].id)).status, 403);

        // Both Hosting previews create the output directory before invoking
        // the workflow. The setup step has no artifact bearer.
        await sql`update public.github_repositories set full_name='openci-org/openci' where team_id=${team}`;
        const preview = crypto.randomUUID();
        await sql`insert into private.github_deliveries(delivery_id) values(${preview})`;
        await sql`insert into private.github_events(delivery_id,team_id,host,app_id,installation_id,repository_id,full_name,source)
          values(${preview},${team},'github.com',113377,7,9,'openci-org/openci',${
          sql.json({ branch: "main", headSha, pullNumber: 42 })
        })`;
        for (
          const path of [
            "genuineci/apps/dashboard/web/hosting.dart",
            "openci/apps/website/website_cicd.dart",
          ]
        ) {
          await sql`select private.schedule_workflow(${preview},${path},'preview',null,${headSha},${headSha},false)`;
          const job = await claim(6);
          const issue = () =>
            sql`select * from private.issue_artifacts(${job.run_id},${job.owner},${
              sha(path)
            })`;
          equal((await issue()).length, 0);
          await sql`update public.build_steps set status='succeeded' where run_id=${job.run_id}`;
          await sql`insert into public.build_steps(team_id,run_id,position) values(${team},${job.run_id},7)`;
          equal((await issue()).length, 1);
        }
        throw discard;
      }),
      discard,
    );
  } finally {
    globalThis.fetch = savedFetch;
    for (
      const [name, value] of [["BUILD_ARTIFACT_URL", prevURL], [
        "GOLDEN_STEP_SOURCE",
        prevSource,
      ]] as const
    ) {
      if (value === undefined) Deno.env.delete(name);
      else Deno.env.set(name, value);
    }
    await db.end({ timeout: 2 });
  }
});
