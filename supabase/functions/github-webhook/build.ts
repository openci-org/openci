// deno-lint-ignore no-import-prefix -- Keep the pinned webhook dependency local to this handler.
import * as octokit from "npm:@octokit/webhooks@14.4.0";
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
  const result = await parseBuild(
    { id: delivery, name: event, payload } as octokit.EmitterWebhookEvent,
    repo.id,
    repo.private === false,
  );
  if (typeof result === "number") return result;
  const { source, previous, pullNumber } = result;
  const closed = source === null;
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

type BuildRequest = {
  source: BuildSource | null;
  pullNumber: number | null;
  previous: string | null;
};

// The caller verifies the signature. Octokit routes actions but does not validate input.
async function parseBuild(
  event: octokit.EmitterWebhookEvent,
  repoId: number,
  isPublic: boolean,
): Promise<BuildRequest | 204 | 400> {
  if ("action" in event.payload && typeof event.payload.action !== "string") {
    return 204;
  }
  const hooks = octokit.createEventHandler({});
  let result: BuildRequest | 204 | 400 = 204;
  function enqueue(source: BuildSource, previous: string | null = null) {
    result = { source, pullNumber: source.pullNumber, previous };
  }

  hooks.on("release.published", ({ payload: { release } }) => {
    if (release?.draft !== false) return;
    if (!positiveId(release.id) || !branch(release.tag_name)) {
      result = 400;
      return;
    }
    // Resolve the published tag in the private planner, never target_commitish.
    enqueue({
      releaseId: release.id,
      branch: release.tag_name,
      headSha: "",
      pullNumber: null,
      beforeSha: null,
    });
  });

  hooks.on("push", ({ payload: { deleted, ref, after, before } }) => {
    if (deleted || typeof ref !== "string" || !ref.startsWith("refs/heads/")) {
      return;
    }
    const name = ref.slice("refs/heads/".length);
    if (!branch(name) || !revision(after)) {
      result = 400;
      return;
    }
    enqueue({
      branch: name,
      headSha: after,
      pullNumber: null,
      beforeSha: revision(before) ? before : null,
    });
  });

  hooks.on("pull_request.closed", ({ payload }) => {
    // Deleted forks can have a null head repository.
    if (payload.pull_request?.base?.repo?.id !== repoId) return;
    result = positiveId(payload.number)
      ? { source: null, pullNumber: payload.number, previous: null }
      : 400;
  });

  hooks.on([
    "pull_request.opened",
    "pull_request.reopened",
    "pull_request.synchronize",
    "pull_request.edited",
  ], ({ payload }) => {
    if (
      payload.action === "edited" && !branch(payload.changes?.base?.ref?.from)
    ) return;
    const pr = payload.pull_request;
    if (pr?.base?.repo?.id !== repoId || !positiveId(pr?.head?.repo?.id)) {
      return;
    }
    const fork = pr.head.repo.id !== repoId;
    if (fork && !isPublic) return;
    if (
      !positiveId(payload.number) || !branch(pr.base.ref) ||
      !branch(pr.head.ref) || !revision(pr.head.sha)
    ) {
      result = 400;
      return;
    }
    enqueue(
      {
        branch: pr.base.ref,
        headBranch: pr.head.ref,
        headSha: pr.head.sha,
        ...(fork ? { forkRepositoryId: pr.head.repo.id } : {}),
        pullNumber: payload.number,
        beforeSha: null,
      },
      payload.action === "synchronize" && revision(payload.before)
        ? payload.before
        : null,
    );
  });
  await hooks.receive(event);
  return result;
}
