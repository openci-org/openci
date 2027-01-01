import {
  type database,
  githubApp,
  permitsBuild,
  positiveId,
} from "../_shared/github.ts";
import type { Source as BuildSource } from "../_shared/github_build.ts";

function branch(name: unknown): name is string {
  return typeof name === "string" && name.length > 0 && name.length <= 1024 &&
    !/[\s\p{Cc}]/u.test(name);
}

function revision(value: unknown): value is string {
  return typeof value === "string" && /^(?!0{40}$)[0-9a-f]{40}$/.test(value);
}

// Only a signed repository identity determines whether this is a fork.
// Never enqueue arbitrary webhook-supplied argv.
export async function receiveBuild(
  sql: ReturnType<typeof database>,
  appId: string,
  delivery: string,
  event: string,
  payload: Record<string, unknown>,
) {
  const { host } = githubApp();
  const repo = payload.repository as {
    id?: number;
    full_name?: string;
    private?: boolean;
  } | null;
  const installation = payload.installation as
    | { id?: number; app_id?: number }
    | null;
  if (
    !positiveId(repo?.id) || !positiveId(installation?.id) ||
    typeof repo.full_name !== "string" ||
    (installation.app_id != null && String(installation.app_id) !== appId)
  ) return 400;
  let source: BuildSource | null;
  const closed = event === "pull_request" && payload.action === "closed";
  const pullNumber = event === "pull_request" && positiveId(payload.number)
    ? payload.number
    : null;
  if (event === "release") {
    const release = payload.release as
      | { id?: number; tag_name?: string; draft?: boolean }
      | null;
    if (payload.action !== "published" || release?.draft !== false) return 204;
    if (!positiveId(release.id) || !branch(release.tag_name)) return 400;
    // Only the private planner can resolve the published tag. Never build
    // target_commitish, which is often just a moving branch name.
    source = {
      releaseId: release.id,
      branch: release.tag_name,
      headSha: "",
      pullNumber: null,
      beforeSha: null,
    };
  } else if (event === "push") {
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
  } else if (closed) {
    // Deleted forks can have a null head repository. Cancellation needs only
    // the verified target and PR number and never creates a new build.
    const pr = payload.pull_request as { base?: { repo?: { id?: number } } };
    if (pr?.base?.repo?.id !== repo.id) return 204;
    if (!pullNumber) return 400;
    source = null;
  } else {
    const changes = payload.changes as { base?: { ref?: { from?: string } } };
    const retarget = payload.action === "edited" &&
      branch(changes?.base?.ref?.from);
    if (
      !retarget &&
      !["opened", "reopened", "synchronize"].includes(String(payload.action))
    ) return 204;
    type Ref = { repo?: { id?: number }; ref?: string; sha?: string };
    const pr = payload.pull_request as { head?: Ref; base?: Ref } | null;
    if (pr?.base?.repo?.id !== repo.id || !positiveId(pr?.head?.repo?.id)) {
      return 204;
    }
    if (pr.head.repo.id !== repo.id && repo.private !== false) return 204;
    if (
      !pullNumber || !branch(pr.base.ref) ||
      !branch(pr.head.ref) ||
      !revision(pr.head.sha)
    ) return 400;
    source = {
      branch: pr.base.ref,
      headBranch: pr.head.ref,
      headSha: pr.head.sha,
      ...(pr.head.repo.id !== repo.id
        ? { forkRepositoryId: pr.head.repo.id }
        : {}),
      pullNumber,
      beforeSha: null,
    };
  }
  await sql.begin(async (tx) => {
    const [target] =
      await tx`select team_id,linux_ci,needs_authorization from public.github_repositories
      where host=${host} and app_id=${appId} and repository_id=${repo.id!}
      and installation_id=${installation.id!} and full_name=${repo.full_name!}
      for update`;
    if (
      !target ||
      !permitsBuild({
        appId,
        teamId: target.team_id,
        installationId: installation.id!,
        repositoryId: repo.id!,
      })
    ) return;
    // Remember only the ID of a matched delivery received while CI is paused.
    // Redelivery after a cutover must not run a past release or stale commit.
    const [first] = await tx`insert into private.github_deliveries(delivery_id)
        values (${delivery}) on conflict do nothing returning 1`;
    if (!first || !target.linux_ci || target.needs_authorization) return;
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
        String(pullNumber)
      } and due is not null and (${closed} or source->>'headSha'=${previous})`;
    }
    if (source === null) {
      await tx`update public.build_jobs j set cancel_requested_at=now(),
        status=case when status='queued' then 'cancelled' else status end,
        finished_at=case when status='queued' then now() end
        from private.github_builds b join private.active_events e using(delivery_id)
        where b.job_id=j.id and j.status in ('queued','running') and j.team_id=${target.team_id}
        and e.host=${host} and e.app_id=${appId} and e.repository_id=${repo.id!}
        and j.pull_request_number=${pullNumber}`;
      return;
    }
    await tx`insert into private.github_events
      (delivery_id,team_id,host,app_id,repository_id,installation_id,full_name,source)
      values (${delivery},${target.team_id},${host},${appId},${repo.id!},
              ${installation.id!},${repo.full_name!},${
      tx.json(source)
    }) on conflict do nothing`;
  });
  return 204;
}
