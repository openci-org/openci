import { setTimeout as delay } from "node:timers/promises";
import { workflowEnvironment, workflowSteps } from "./workflow.ts";
import { githubApp } from "../_shared/github.ts";
import { type Preview, readPreview } from "../_shared/hosting_preview.ts";
import {
  checkoutToken,
  currentPreview,
  currentPush,
  revokeToken,
} from "../_shared/github_build.ts";
import type { database } from "../_shared/database.ts";
import { CleanupPending, type Exec, type incusVm } from "../_shared/incus.ts";
import { collectLogs } from "./logs.ts";
import { qrDir, readQr } from "./qr_output.ts";
import { postQr } from "./qr_comment.ts";

export type Sql = ReturnType<typeof database>;
export type Claim = {
  machine: "linux-medium" | "linux-large" | "macos-latest";
  orchard_uid: string | null;
  live_site?: string | null;
  job_id: string;
  team_id: string;
  run_id: string;
  owner: string;
  deadline: Date;
  recovering: boolean;
  commands: string[][];
};

// The transition to recovering fences out a late worker. Never acknowledge
// the message or free its slot before the VM backend has confirmed removal.
async function finish(
  sql: Sql,
  claim: Claim,
  success: boolean,
  completed: Date,
  preview?: Preview,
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
    if (preview && job.status === "succeeded") {
      await tx`update private.github_builds set preview=${
        tx.json(preview)
      } where job_id=${job_id}`;
    }
    await tx`update public.build_runs set status=${job.status},finished_at=now() where id=${run_id}`;
    await tx`update public.build_steps set status=${job.status},finished_at=now()
      where run_id=${run_id} and status='running'`;
  });
}

const asAdmin = ["/usr/sbin/runuser", "-u", "admin", "--"];

// incus-agent can accept commands before guest DNS is ready. Probe the Git
// host without credentials and never retry the actual fetch or user code.
async function resolveGitHost(exec: Exec, signal: AbortSignal, mac: boolean) {
  const host = new URL(githubApp().web).hostname;
  if (mac) {
    for (let attempt = 1;; attempt++) {
      signal.throwIfAborted();
      // dscacheutil exits successfully even when the lookup returns no data.
      let found = false;
      const code = await exec(
        ["/usr/bin/dscacheutil", "-q", "host", "-a", "name", host],
        (_, data) => {
          if (data.length) found = true;
        },
      );
      if (code === 0 && found) return 0;
      if (attempt === 8) return 2;
      await delay(500, undefined, { signal });
    }
  }
  const probe = [
    ...asAdmin,
    "/usr/bin/timeout",
    "3",
    "/usr/bin/getent",
    "ahosts",
    host,
  ];
  for (let attempt = 1;; attempt++) {
    signal.throwIfAborted();
    const code = await exec(probe, () => {});
    if (attempt === 8 || (code !== 2 && code !== 124)) return code;
    await delay(500, undefined, { signal });
  }
}

async function steps(
  sql: Sql,
  claim: Claim,
  exec: Exec,
  secrets: string[],
  abort: AbortController,
) {
  const { team_id, run_id } = claim;
  const mac = claim.machine === "macos-latest";
  const steps = await workflowSteps(sql, claim);
  let preview: Preview | undefined;
  for (const [position, command] of steps.entries()) {
    abort.signal.throwIfAborted();
    const [step] =
      await sql`insert into public.build_steps(team_id, run_id, position)
      select r.team_id,r.run_id,${position + 1} from private.build_requests r
      join public.build_jobs j on j.id=r.job_id
      where r.run_id=${run_id} and not r.recovering and j.cancel_requested_at is null
        and r.deadline > clock_timestamp() for update of r returning id`;
    if (!step) return false;
    // Only the final Dart invocation is eligible, after acquiring its lease.
    const { environment, masks } = await workflowEnvironment(
      sql,
      claim,
      command,
    );
    abort.signal.throwIfAborted();
    let code = command.fetch
      ? await resolveGitHost(exec, abort.signal, mac)
      : 0;
    abort.signal.throwIfAborted();
    const repo = command.fetch && command.fetch !== "anonymous" && code === 0
      ? command.fetch
      : null;
    const stalePreview = repo && command.previewPull &&
      !await currentPreview(repo, command.previewPull);
    const token = repo && !stalePreview ? await checkoutToken(repo) : null;
    const basic = token ? btoa("x-access-token:" + token) : null;
    const logs = collectLogs(
      token && basic ? [...secrets, token, basic] : [...secrets, ...masks],
      async (sequence, entries) => {
        const inserted =
          await sql`insert into public.build_log_chunks(team_id,run_id,step_id,sequence,entries)
        select ${team_id},${run_id},${step.id},${sequence},${sql.json(entries)}
        from private.build_requests where run_id=${run_id} and not recovering for update`;
        if (!inserted.count) throw new Error("Lost build lease");
      },
      abort,
    );
    try {
      if (
        stalePreview || (command.livePush && token && repo &&
          !await currentPush(
            repo,
            token,
            command.livePush.source,
            command.livePush.path,
          ))
      ) {
        logs.output(
          "stderr",
          new TextEncoder().encode(
            stalePreview
              ? "The PR changed or closed. Refusing to overwrite its preview.\n"
              : "Production branch advanced. Refusing to deploy an older revision.\n",
          ),
        );
        code = 1;
      } else if (code !== 0) {
        logs.output(
          "stderr",
          new TextEncoder().encode(
            "Cannot resolve the GitHub host in the build VM.\n",
          ),
        );
      } else {
        // Keep the existing lease-bound Dart step number. Preparation and
        // collection run without workflow credentials, never as root.
        const guest: Exec = (argv, output) =>
          exec(mac ? argv : [...asAdmin, ...argv], output);
        if (command.qr) {
          code = await guest(["/bin/mkdir", "-m", "700", qrDir], () => {});
        }
        if (code === 0) {
          code = await exec(
            mac ? command.argv : [...asAdmin, ...command.argv],
            logs.output,
            {
              cwd: command.cwd,
              ...(command.stdin ? { stdin: command.stdin } : {}),
              environment: basic
                ? {
                  GIT_AUTH_HEADER: "Authorization: Basic " + basic,
                  GIT_TERMINAL_PROMPT: "0",
                }
                : environment,
            },
          );
        }
        if (code === 0 && command.qr) {
          try {
            const codes = await readQr(guest, command.qr.hosts, [
              ...secrets,
              ...masks,
            ]);
            await postQr(sql, claim, command.qr, codes, abort.signal);
          } catch {
            code = 1;
            logs.output(
              "stderr",
              new TextEncoder().encode(
                "Cannot publish PR QR output. Check allowed hosts, GitHub App permissions and the openci/pr-qr branch rules.\n",
              ),
            );
          }
        }
        if (code === 0 && command.preview) {
          try {
            preview = await readPreview(
              (argv, output) => exec([...asAdmin, ...argv], output),
              command.preview,
            );
          } catch {
            code = 1;
            logs.output(
              "stderr",
              new TextEncoder().encode(
                "Cannot read the Firebase Hosting preview URL and expiry.\n",
              ),
            );
          }
        }
      }
    } finally {
      await Promise.all([logs.finish(), token && revokeToken(token)]);
    }
    abort.signal.throwIfAborted();
    await sql`update public.build_steps set exit_code=${code},finished_at=now(),
      status=${
      code === 0 ? "succeeded" : "failed"
    } where id=${step.id} and status='running'`;
    if (code !== 0) return false;
  }
  return { preview };
}

export async function runBuild(
  sql: Sql,
  claim: Claim,
  machine: (signal: AbortSignal) => ReturnType<typeof incusVm>,
  secrets: string[],
) {
  const abort = new AbortController();
  if (claim.recovering) {
    await machine(abort.signal).recover();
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
  let preview: Preview | undefined;
  let completed: Date | undefined;
  try {
    await heartbeat();
    abort.signal.throwIfAborted();
    success = await machine(abort.signal).run(async (exec) => {
      const result = await steps(sql, claim, exec, secrets, abort);
      if (result) preview = result.preview;
      completed = new Date();
      clearTimeout(deadline);
      return !!result;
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
    preview,
  );
}
