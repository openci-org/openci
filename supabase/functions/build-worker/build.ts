import type { database } from "../_shared/database.ts";
import { CleanupPending, type Exec, type incusVm } from "../_shared/incus.ts";
import { collectLogs } from "./logs.ts";

export type Sql = ReturnType<typeof database>;
export type Claim = {
  job_id: string;
  team_id: string;
  run_id: string;
  owner: string;
  deadline: Date;
  recovering: boolean;
  commands: string[][];
};

// The transition to recovering fences out a late worker. Never acknowledge
// the message or free its slot before Incus has confirmed removal.
async function finish(
  sql: Sql,
  claim: Claim,
  success: boolean,
  completed: Date,
) {
  const { job_id, run_id, recovering } = claim;
  await sql.begin(async (tx) => {
    const [request] = await tx`delete from private.build_requests
      where run_id=${run_id} and recovering=${recovering} returning message_id`;
    if (!request) return;
    await tx`select pgmq.delete('genuineci_builds',${request.message_id}::bigint)`;
    const [job] = await tx`update public.build_jobs set
      status=case
        when cancel_requested_at is not null then 'cancelled'
        when ${completed}::timestamptz >= ${claim.deadline} then 'timed_out'
        when ${success} then 'succeeded'
        else 'failed' end::public.build_status, finished_at=now()
      where id=${job_id} returning status`;
    if (!job) return; // The team was deleted while its VM was running.
    await tx`update public.build_runs set status=${job.status},finished_at=now() where id=${run_id}`;
    await tx`update public.build_steps set status=${job.status},finished_at=now()
      where run_id=${run_id} and status='running'`;
  });
}

async function steps(
  sql: Sql,
  claim: Claim,
  exec: Exec,
  secrets: string[],
  abort: AbortController,
) {
  const { team_id, run_id, commands } = claim;
  for (const [position, argv] of commands.entries()) {
    abort.signal.throwIfAborted();
    const [step] =
      await sql`insert into public.build_steps(team_id, run_id, position)
      select r.team_id,r.run_id,${position + 1} from private.build_requests r
      join public.build_jobs j on j.id=r.job_id
      where r.run_id=${run_id} and not r.recovering and j.cancel_requested_at is null
        and r.deadline > clock_timestamp() for update of r returning id`;
    if (!step) return false;
    const logs = collectLogs(secrets, async (sequence, entries) => {
      const inserted =
        await sql`insert into public.build_log_chunks(team_id,run_id,step_id,sequence,entries)
        select ${team_id},${run_id},${step.id},${sequence},${sql.json(entries)}
        from private.build_requests where run_id=${run_id} and not recovering for update`;
      if (!inserted.count) throw new Error("Lost build lease");
    }, abort);
    let code: number;
    try {
      code = await exec(
        ["/usr/sbin/runuser", "-u", "admin", "--", ...argv],
        logs.output,
      );
    } finally {
      await logs.finish();
    }
    abort.signal.throwIfAborted();
    await sql`update public.build_steps set exit_code=${code},finished_at=now(),
      status=${
      code === 0 ? "succeeded" : "failed"
    } where id=${step.id} and status='running'`;
    if (code !== 0) return false;
  }
  return true;
}

export async function runBuild(
  sql: Sql,
  claim: Claim,
  machine: (signal: AbortSignal) => ReturnType<typeof incusVm>,
  secrets: string[],
) {
  const abort = new AbortController();
  const vm = machine(abort.signal);
  if (claim.recovering) {
    await vm.recover();
    await finish(sql, claim, false, new Date());
    return;
  }
  let pending: Promise<void> | undefined;
  async function heartbeat() {
    const [job] =
      await sql`update private.build_requests r set heartbeat_at=now()
      from public.build_jobs j where j.id=r.job_id and r.run_id=${claim.run_id} and not r.recovering
      returning j.cancel_requested_at`;
    if (!job || job.cancel_requested_at) abort.abort();
  }
  const timer = setInterval(() => {
    if (abort.signal.aborted) return;
    pending ??= heartbeat().catch(() => abort.abort()).finally(() => {
      pending = undefined;
    });
  }, 5000);
  const deadline = setTimeout(
    () => abort.abort(),
    Math.max(0, claim.deadline.getTime() - Date.now()),
  );
  let success = false;
  let completed: Date | undefined;
  try {
    await heartbeat();
    abort.signal.throwIfAborted();
    success = await vm.run(async (exec) => {
      const result = await steps(sql, claim, exec, secrets, abort);
      completed = new Date();
      clearTimeout(deadline);
      return result;
    });
  } catch (error) {
    // A crash, a lost create reply or a failed delete all use the same reaper.
    if (error instanceof CleanupPending) throw error;
    // Never log raw API errors, command arguments or connection URLs.
    if (!abort.signal.aborted) {
      console.error("Build execution failed", claim.run_id);
    }
  } finally {
    clearInterval(timer);
    clearTimeout(deadline);
    await pending;
  }
  await finish(
    sql,
    claim,
    success && !abort.signal.aborted,
    completed ?? new Date(),
  );
}
