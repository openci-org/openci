import { deepStrictEqual, equal, ok, rejects } from "node:assert/strict";
import { database } from "../../functions/_shared/database.ts";
import { type Claim, runBuild } from "../../functions/build-worker/build.ts";
import { CleanupPending, type Exec } from "../../functions/_shared/incus.ts";
import { handle } from "../../functions/build-worker/index.ts";

Deno.test("The worker rejects public requests, including an arbitrary command", async () => {
  const post = new Request("http://localhost/build-worker", {
    method: "POST",
    body: '{"command":["true"]}',
  });
  equal((await handle(post)).status, 401);
  equal((await handle(new Request(post.url))).status, 405);
});

Deno.test("Queue, leases, ordered steps, cancellation and crash recovery", async (t) => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const sql = database(), team = crypto.randomUUID();
  const enqueue = async () => {
    const [job] =
      await sql`select private.enqueue_build(${team},'[["dart","test"],["last"]]') id`;
    return job.id;
  };
  async function token() {
    const [row] =
      await sql`update private.build_dispatch set wake_token=gen_random_uuid(),
      wake_until=now()+interval '30 seconds' where worker_url is null returning wake_token`;
    return row.wake_token;
  }
  const claim = async (wake: string) =>
    (await sql<Claim[]>`select * from private.claim_build(${wake})`)[0];
  const status = async (id: string) =>
    (await sql`select status from public.build_jobs where id=${id}`)[0].status;
  const run = async (row: Claim, exec: Exec) =>
    await runBuild(sql, row, () => ({
      run: (work) => work(exec),
      recover: () => Promise.reject(new Error("unexpected recovery")),
    }), ["mask-me"]);
  try {
    const [settings] = await sql`select capacity,worker_url is null as disabled,
      (select count(*)::int from private.build_requests) as pending from private.build_dispatch`;
    ok(
      settings.disabled && settings.capacity === 1 && !settings.pending,
      "Use a fresh local Supabase instance with dispatch disabled",
    );
    await sql`insert into public.teams(id,name) values(${team},'Worker test')`;
    await t.step(
      "Reject invalid argv and deadlines before adding messages",
      async () => {
        await rejects(
          sql`select private.enqueue_build(${team},'[["dart",2]]')`,
        );
        await rejects(
          sql`select private.enqueue_build(${team},'[["dart"]]',86401)`,
        );
      },
    );
    await t.step(
      "One-use wake-up and one slot prevent duplicate work",
      async () => {
        const first = await enqueue(), second = await enqueue();
        const wake = await token();
        const results = await Promise.allSettled([claim(wake), claim(wake)]);
        const winners = results.filter((r) => r.status === "fulfilled");
        equal(winners.length, 1);
        const row = winners[0].value;
        equal(row.job_id, first);
        equal(await claim(await token()), undefined);
        equal(await status(second), "queued");
        const calls: string[][] = [];
        await run(row, (argv, out) => {
          calls.push([...argv]);
          out("stdout", new TextEncoder().encode("mask-me"));
          return Promise.resolve(calls.length === 1 ? 0 : 7);
        });
        equal(await status(first), "failed");
        deepStrictEqual(calls.map((args) => args.slice(4)), [["dart", "test"], [
          "last",
        ]]);
        const chunks =
          await sql`select s.exit_code,c.sequence,c.entries from public.build_steps s
        join public.build_log_chunks c on c.step_id=s.id where s.run_id=${row.run_id} order by s.position`;
        deepStrictEqual(
          chunks.map((r) => [r.exit_code, r.sequence, r.entries[0].text]),
          [[0, 1, "***"], [7, 1, "***"]],
        );
        const next = await claim(await token());
        equal(next.job_id, second);
        await run(next, () => Promise.resolve(0));
        equal(await status(second), "succeeded");
      },
    );
    await t.step("A missing VM configuration releases the slot", async () => {
      const id = await enqueue();
      await runBuild(sql, await claim(await token()), () => {
        throw new Error("Missing VM configuration");
      }, []);
      equal(await status(id), "failed");
      equal(await claim(await token()), undefined);
    });
    await t.step("A cancel between steps prevents the next exec", async () => {
      const id = await enqueue(), current = await claim(await token());
      let calls = 0;
      await run(current, async () => {
        calls++;
        await sql`update public.build_jobs set cancel_requested_at=now() where id=${id}`;
        return 0;
      });
      equal(calls, 1);
      equal(await status(id), "cancelled");
    });
    await t.step("A cancelled queue message never starts a VM", async () => {
      const id = await enqueue();
      await sql`update public.build_jobs set status='cancelled' where id=${id}`;
      equal(await claim(await token()), undefined);
      const rows =
        await sql`select id from public.build_runs where job_id=${id}`;
      equal(rows.length, 0);
    });
    await t.step(
      "The deadline aborts a stalled command and releases its slot",
      async () => {
        const [job] =
          await sql`select private.enqueue_build(${team},'[["sleep","60"]]',1) id`;
        const current = await claim(await token());
        await runBuild(sql, current, (signal) => ({
          run: (work) =>
            work(() =>
              new Promise((_, reject) => {
                signal.addEventListener("abort", () => reject(signal.reason), {
                  once: true,
                });
              })
            ),
          recover: () => Promise.reject(new Error("unexpected recovery")),
        }), []);
        equal(await status(job.id), "timed_out");
        const [step] =
          await sql`select status, exit_code from public.build_steps where run_id=${current.run_id}`;
        equal(step.status, "timed_out");
        equal(step.exit_code, null);
      },
    );
    await t.step(
      "A cleanup failure keeps the slot until a reaper succeeds",
      async () => {
        const id = await enqueue(), current = await claim(await token());
        await rejects(
          run(current, () => Promise.reject(new CleanupPending())),
          CleanupPending,
        );
        equal(await status(id), "running");
        await sql`update private.build_requests set heartbeat_at=now()-interval '3 minutes' where job_id=${id}`;
        const orphan = await claim(await token());
        ok(orphan.recovering);
        equal(orphan.owner, current.owner);
        equal(orphan.run_id, current.run_id);
        await run(current, () => Promise.resolve(0));
        equal(await status(id), "running");
        let recovered = false;
        await runBuild(sql, orphan, () => ({
          run: () => Promise.reject(new Error("must never rerun a lost job")),
          recover: () => {
            recovered = true;
            return Promise.resolve();
          },
        }), []);
        ok(recovered);
        equal(await status(id), "failed");
        const [remaining] =
          await sql`select count(*)::int n from pgmq.q_genuineci_builds`;
        equal(remaining.n, 0);
      },
    );
  } finally {
    await sql`delete from pgmq.q_genuineci_builds where msg_id in
      (select message_id from private.build_requests where team_id=${team})`;
    await sql`delete from private.build_requests where team_id=${team}`;
    await sql`delete from public.teams where id=${team}`;
    await sql.end();
  }
});
