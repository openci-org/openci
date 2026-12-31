import { type database, githubApp, positiveId } from "../_shared/github.ts";
import type { Source as BuildSource } from "../_shared/github_build.ts";

function branch(name: unknown): name is string {
  return typeof name === "string" && name.length > 0 && name.length <= 1024 &&
    !/[\s\p{Cc}]/u.test(name);
}

function revision(value: unknown): value is string {
  return typeof value === "string" && /^(?!0{40}$)[0-9a-f]{40}$/.test(value);
}

// Fork PRs need a separate trusted workflow policy. Ignore tags, deletes and
// bot check updates as well. Never enqueue arbitrary webhook-supplied argv.
export async function receiveBuild(
  sql: ReturnType<typeof database>,
  delivery: string,
  event: string,
  payload: Record<string, unknown>,
) {
  const { host, appId } = githubApp();
  const repo = payload.repository as { id?: number; full_name?: string } | null;
  const installation = payload.installation as
    | { id?: number; app_id?: number }
    | null;
  if (
    !positiveId(repo?.id) || !positiveId(installation?.id) ||
    typeof repo.full_name !== "string" ||
    (installation.app_id != null && String(installation.app_id) !== appId)
  ) return 400;
  let source: BuildSource;
  const closed = event === "pull_request" && payload.action === "closed";
  if (event === "push") {
    if (
      payload.deleted || typeof payload.ref !== "string" ||
      !payload.ref.startsWith("refs/heads/")
    ) return 204;
    const name = payload.ref.slice("refs/heads/".length);
    if (!branch(name) || !revision(payload.after)) return 400;
    source = {
      branch: name,
      headSha: payload.after,
      pullNumber: null,
      beforeSha: revision(payload.before) ? payload.before : null,
    };
  } else {
    if (
      !closed &&
      !["opened", "reopened", "synchronize"].includes(String(payload.action))
    ) return 204;
    type Ref = { repo?: { id?: number }; ref?: string; sha?: string };
    const pr = payload.pull_request as { head?: Ref; base?: Ref } | null;
    if (pr?.head?.repo?.id !== repo.id || pr?.base?.repo?.id !== repo.id) {
      return 204;
    }
    if (
      !positiveId(payload.number) || !branch(pr.base.ref) ||
      !branch(pr.head.ref) ||
      !revision(pr.head.sha)
    ) return 400;
    source = {
      branch: pr.base.ref,
      headBranch: pr.head.ref,
      headSha: pr.head.sha,
      pullNumber: payload.number,
      beforeSha: null,
    };
  }
  await sql.begin(async (tx) => {
    const [target] = await tx`select * from public.github_repositories
      where host=${host} and app_id=${appId} and repository_id=${repo.id!}
      and installation_id=${installation.id!} and full_name=${repo.full_name!}
      and linux_ci and not needs_authorization for update`;
    if (!target) return;
    const [first] = await tx`insert into private.github_deliveries(delivery_id)
        values (${delivery}) on conflict do nothing returning 1`;
    if (!first) return;
    const previous =
      event === "pull_request" && payload.action === "synchronize" &&
        revision(payload.before)
        ? payload.before
        : null;
    if (closed || previous) {
      // A late delivery must not discard discovery of a newer revision.
      await tx`update private.github_events set due=null where team_id=${target.team_id}
        and host=${host} and app_id=${appId} and repository_id=${repo.id!}
        and source->>'pullNumber'=${
        String(source.pullNumber)
      } and due is not null and (${closed} or source->>'headSha'=${previous})`;
    }
    if (closed) {
      await tx`update public.build_jobs j set cancel_requested_at=now(),
        status=case when status='queued' then 'cancelled' else status end,
        finished_at=case when status='queued' then now() end
        from private.github_builds b join private.active_events e using(delivery_id)
        where b.job_id=j.id and j.status in ('queued','running') and j.team_id=${target.team_id}
        and e.host=${host} and e.app_id=${appId} and e.repository_id=${repo.id!}
        and j.pull_request_number=${source.pullNumber}`;
      return;
    }
    await tx`insert into private.github_events
      (delivery_id,team_id,host,app_id,repository_id,installation_id,full_name,source)
      values (${delivery},${target.team_id},${host},${appId},${repo.id!},
              ${installation.id!},${repo.full_name!},${tx.json(source)})`;
  });
  return 204;
}
