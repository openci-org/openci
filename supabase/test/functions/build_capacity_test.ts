import { equal, ok, rejects } from "node:assert/strict";
import { database } from "../../functions/_shared/database.ts";

Deno.test("Incus and Orchard claim the oldest eligible job within the runtime limit", async () => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const db = database();
  const rollback = new Error("discard fixtures");
  try {
    await rejects(
      db.begin(async (sql) => {
        const [state] = await sql`update private.build_dispatch set capacity=1
          where worker_url is null and wake_token is null and macos_capacity is null
          and not exists(select from private.build_requests) returning capacity`;
        ok(state, "Use a fresh local Supabase instance with dispatch disabled");
        const team = crypto.randomUUID();
        await sql`insert into public.teams(id,name) values(${team},'Capacity')`;

        async function enqueue(machine: string) {
          const [job] =
            await sql`select private.enqueue_build(${team},'[["dart","test"]]') id`;
          await sql`update private.build_requests set machine=${machine} where job_id=${job.id}`;
          return job.id;
        }
        async function claim() {
          const [wake] =
            await sql`update private.build_dispatch set wake_token=gen_random_uuid(),
            wake_until=now()+interval '30 seconds' returning wake_token`;
          await sql`set local role genuineci_build_worker`;
          const [row] =
            await sql`select * from private.claim_build(${wake.wake_token})`;
          await sql`reset role`;
          return row;
        }
        async function release(job: string) {
          const [row] =
            await sql`delete from private.build_requests where job_id=${job}
            and slot is not null returning message_id`;
          await sql`select pgmq.delete('genuineci_builds',${row.message_id}::bigint)`;
        }

        // Start in shared mode, then reserve slots without moving existing leases.
        const linux = await enqueue("linux-medium");
        const large = await enqueue("linux-large");
        const mac = await enqueue("macos-latest");
        equal((await claim()).job_id, linux);
        equal(await claim(), undefined);
        await sql`update private.build_dispatch set capacity=2, macos_capacity=1`;
        const firstMac = await claim();
        equal(firstMac.job_id, mac);
        const [skipped] =
          await sql`select q.read_ct from pgmq.q_genuineci_builds q
          join private.build_requests r on r.message_id=q.msg_id where r.job_id=${large}`;
        equal(skipped.read_ct, 0);

        // Clean cancelled, deleted and orphaned entries even with no free VM.
        const cancelled = await enqueue("macos-latest");
        await sql`update public.build_jobs set status='cancelled' where id=${cancelled}`;
        const deleted = await enqueue("linux-medium");
        await sql`delete from public.build_jobs where id=${deleted}`;
        const [orphan] = await sql`select pgmq.send('genuineci_builds',
          jsonb_build_object('job',gen_random_uuid())) message_id`;
        equal(await claim(), undefined);
        equal(await claim(), undefined);
        equal(await claim(), undefined);
        equal(
          (await sql`select from private.build_requests where job_id in (${cancelled},${deleted})`)
            .length,
          0,
        );
        equal(
          (await sql`select from pgmq.q_genuineci_builds where msg_id=${orphan.message_id}::bigint`)
            .length,
          0,
        );

        // A lost heartbeat keeps the slot until recovery has removed that VM.
        const nextMac = await enqueue("macos-latest");
        const lastLinux = await enqueue("linux-medium");
        await sql`update private.build_requests set heartbeat_at=now()-interval '3 minutes'
          where job_id=${mac}`;
        const recovery = await claim();
        ok(recovery.recovering);
        equal(recovery.run_id, firstMac.run_id);
        equal(await claim(), undefined);
        await release(linux);
        equal((await claim()).job_id, large);
        equal((await sql`select * from private.next_build_request`).length, 0);
        await sql`update private.build_dispatch set capacity=3`;
        equal((await claim()).job_id, lastLinux);

        // A resize never overcommits the runtime, even with a live slot > capacity.
        await sql`update private.build_dispatch set capacity=2`;
        await release(mac);
        equal(await claim(), undefined);
        await release(large);
        equal((await claim()).job_id, nextMac);
        throw rollback;
      }),
      (err) => err === rollback,
    );
  } finally {
    await db.end();
  }
});
