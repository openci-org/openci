import { database, env, githubApp } from "../_shared/github.ts";
import {
  type Check,
  discover,
  forkWorkflows,
  publishCheck,
  type Repo,
} from "../_shared/github_build.ts";
import type { Source as BuildSource } from "../_shared/github_build.ts";

type Sql = ReturnType<typeof database>;
type Event = {
  delivery_id: string;
  team_id: string;
  full_name: string;
  installation_id: string;
  repository_id: string;
  source: BuildSource;
};
function repository(
  row: Pick<Event, "full_name" | "repository_id" | "installation_id">,
): Repo {
  return {
    fullName: row.full_name,
    installationId: Number(row.installation_id),
    repositoryId: Number(row.repository_id),
  };
}

type Plan = {
  path: string;
  name: string;
  machine: "linux-medium" | "linux-large" | "macos-latest";
  flutterVersion: string | null;
  cancelPreviousRuns: boolean;
  skipped: boolean;
};

// Claim briefly. Do not hold a transaction across GitHub discovery and parsing.
// The final UPDATE fences out a superseded delivery or an expired lease.
async function planNext(sql: Sql, read: typeof discover) {
  const { appId, host } = githubApp();
  const [event] = await sql<
    (Event & { attempts: number })[]
  >`update private.github_events set
    attempts=attempts+1, due=now()+interval '3 minutes' where delivery_id=(
      select delivery_id from private.active_events where due<=now() and attempts<8
        and host=${host} and app_id=${appId} order by due limit 1 for update of active_events skip locked)
      returning *`;
  if (!event) return;
  const { source, delivery_id: id, attempts } = event;
  const fork = source.forkRepositoryId !== undefined;
  const release = source.releaseId !== undefined;
  try {
    // Discover both platforms before the planner identifies the machine.
    // A null Linux list keeps discovery unrestricted, never macOS execution.
    const [settings] =
      await sql`select linux_workflows, case when linux_workflows is not null
        then linux_workflows || macos_workflows end as paths
        from private.active_events where delivery_id=${id}`;
    if (!settings) return;
    const enabled = release
      ? (Deno.env.get("GENUINECI_RELEASE_WORKFLOWS") ?? "").split(",")
        .map((path) => path.trim()).filter((path) =>
          path && settings.paths?.includes(path)
        )
      : fork
      ? forkWorkflows().filter((p) =>
        settings.linux_workflows === null ||
        settings.linux_workflows.includes(p)
      )
      : settings.paths;
    if ((fork || release) && !enabled.length) {
      await sql`update private.github_events set due=null
        where delivery_id=${id} and attempts=${attempts}`;
      return;
    }
    const { workflows, changedFiles, checkoutSha, baseSha } = await read(
      repository(event),
      source,
      enabled,
    );
    const response = await fetch(env("PLANNER_URL"), {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(15000),
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        event: release
          ? "release"
          : source.pullNumber === null
          ? "push"
          : "pull_request",
        branch: source.branch,
        ...(fork ? { fork: true } : {}),
        workflows,
        changedFiles,
      }),
    });
    if (!response.ok) {
      await response.body?.cancel();
      throw new Error("Planner rejected input");
    }
    const result: { workflows: Plan[] } = await response.json();
    const paths = new Set(workflows.map((w) => w.path));
    await sql.begin(async (tx) => {
      // Pin the resolved release SHA atomically with its complete plan.
      if (release) source.headSha = checkoutSha;
      const [valid] =
        await tx`update private.github_events set due=null,source=${
          tx.json(source)
        }
        where delivery_id=${id} and attempts=${attempts} and due is not null returning 1`;
      if (!valid) return;
      const [repo] =
        await tx`select linux_workflows,macos_workflows from private.active_events where delivery_id=${id}`;
      if (!repo) return;
      for (const workflow of result.workflows) {
        const {
          path,
          name,
          machine,
          flutterVersion,
          skipped,
          cancelPreviousRuns,
        } = workflow;
        if (
          !["linux-medium", "linux-large", "macos-latest"].includes(machine)
        ) {
          throw new Error("Invalid machine");
        }
        if (fork && machine === "macos-latest") continue;
        const allowed = machine === "macos-latest"
          ? repo.macos_workflows
          : repo.linux_workflows;
        if (allowed !== null && !allowed.includes(path)) continue;
        if (
          !paths.delete(path) || typeof skipped !== "boolean" ||
          typeof cancelPreviousRuns !== "boolean" ||
          !/^openci\/(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_.-]+\.dart$/.test(path) ||
          (flutterVersion !== null && !/^\d+\.\d+\.\d+$/.test(flutterVersion))
        ) throw new Error("Invalid plan");
        if (cancelPreviousRuns && source.pullNumber !== null && !skipped) {
          await tx`update public.build_jobs j set cancel_requested_at=now(),
            status=case when status='queued' then 'cancelled' else status end,
            finished_at=case when status='queued' then now() end
            from private.github_builds b join private.active_events e using(delivery_id)
            where b.job_id=j.id and e.host=${host} and e.app_id=${appId}
              and e.repository_id=${event.repository_id} and j.team_id=${event.team_id}
              and e.received_at < (select received_at from private.github_events where delivery_id=${id})
              and j.pull_request_number=${source.pullNumber} and b.workflow_path=${path}
              and j.head_sha<>${source.headSha} and j.status in ('queued','running')`;
        }
        await tx`select private.schedule_workflow(${id},${path},${name},${flutterVersion},
          ${checkoutSha},${baseSha},${skipped},${machine})`;
      }
    });
  } catch {
    await sql`update private.github_events set due=now()+make_interval(secs=>5 * 2^attempts)
      where delivery_id=${id} and attempts=${attempts} and due is not null`;
    console.error("Workflow discovery failed", id, attempts);
  }
}

// A job can finish while a queued/running update is in flight. Serialize only
// publishers, never the job. Keep a newer transition pending after an old ACK.
async function syncCheck(
  sql: Sql,
  jobId: string,
  publish: typeof publishCheck,
) {
  const { appId, host } = githubApp();
  await sql.begin(async (tx) => {
    const [lock] =
      await tx`select pg_try_advisory_xact_lock(hashtextextended(${jobId},0)) acquired`;
    if (!lock.acquired) return;
    const [row] = await tx<
      (Event & {
        workflow_name: string;
        head_sha: string;
        check_id: string | null;
        status: Check["status"];
        preview: Check["preview"];
      })[]
    >`
      select e.*,j.workflow_name,j.head_sha,j.status,b.check_id,b.preview from private.github_builds b
      join private.linked_events e using(delivery_id) join public.build_jobs j on j.id=b.job_id
      where b.job_id=${jobId} and b.due<=now() and b.attempts<8 and e.host=${host} and e.app_id=${appId}`;
    if (!row) return;
    try {
      const checkId = await publish(repository(row), {
        name: `GenuineCI / ${row.workflow_name}`,
        headSha: row.head_sha,
        jobId,
        checkId: row.check_id ? Number(row.check_id) : null,
        status: row.status,
        ...(row.preview ? { preview: row.preview } : {}),
      });
      // Read status in a fresh snapshot after any racing trigger commits.
      await tx`select 1 from private.github_builds where job_id=${jobId} for update`;
      await tx`update private.github_builds b set check_id=${checkId},
        due=case when j.status=${row.status} then null else now() end,attempts=0
        from public.build_jobs j where j.id=b.job_id and b.job_id=${jobId}`;
    } catch {
      await tx`update private.github_builds set attempts=attempts+1,
        due=now()+make_interval(secs=>10 * 2^attempts) where job_id=${jobId}`;
      console.error("Check update failed", jobId);
    }
  });
}
export async function sync(sql: Sql, read = discover, publish = publishCheck) {
  await planNext(sql, read);
  const { appId, host } = githubApp();
  const jobs =
    await sql`select job_id from private.github_builds b join private.linked_events e using(delivery_id)
    where b.due<=now() and b.attempts<8 and e.host=${host} and e.app_id=${appId}
    order by b.due limit 5`;
  for (const row of jobs) await syncCheck(sql, row.job_id, publish);
}

export async function handle(request: Request) {
  const token = request.headers.get("authorization")?.match(
    /^Bearer ([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/,
  )?.[1];
  if (request.method !== "POST" || !token) {
    return new Response(null, { status: 401 });
  }
  const sql = database();
  try {
    const [valid] =
      await sql`update private.github_dispatch set wake_token=null,wake_until=null
      where wake_token=${token} and wake_until>now() returning 1`;
    if (!valid) return new Response(null, { status: 401 });
    await sync(sql);
    return new Response(null, { status: 204 });
  } finally {
    await sql.end({ timeout: 2 });
  }
}
if (import.meta.main) Deno.serve(handle);
