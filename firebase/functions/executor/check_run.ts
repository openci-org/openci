import { hasStatus, type GitHubRequest } from "./pull_request_comment.js";

export type CheckTarget = {
  sha: string;
  pullRequest?: { number: number; headSha: string; baseSha: string; pullsUrl: string };
};
export type PendingCheckTarget = {
  sha: null;
  reason: "obsolete" | "pending" | "base_changed";
  pullRequest?: CheckTarget["pullRequest"];
};

type Repository = { owner: string; repo: string };
type PullRequest = NonNullable<CheckTarget["pullRequest"]>;
type PullRequestIdentity = Omit<PullRequest, "baseSha">;
type Scope = "unique" | "shared" | "pending";
type WriteOptions = {
  beforeWrite?: () => void | Promise<void>;
  retryPending?: boolean;
  existingOnly?: boolean;
};

// GitHub checks belong to a SHA. If even the synthetic merge is shared,
// only a conversation comment can safely carry the result of a single PR.
async function pullRequestScopes(
  request: GitHubRequest,
  repo: Repository,
  pr: PullRequestIdentity & { baseSha?: string },
  mergeSha?: string,
): Promise<{ merge: Scope; sharedHead: boolean; sourceOpen: boolean }> {
  let associated = true;
  let includesSource = false;
  let pending = false;
  let sharedHead = false;
  for (let page = 1; ; page++) {
    const pagination = { ...repo, per_page: 100, page };
    const { data: pulls } = associated
      ? await request("GET /repos/{owner}/{repo}/commits/{commit_sha}/pulls", {
          ...pagination,
          commit_sha: pr.headSha,
        })
      : await request("GET /repos/{owner}/{repo}/pulls", { ...pagination, state: "open" });
    for (const other of pulls) {
      if (other.state !== "open" || other.head.sha !== pr.headSha) continue;
      if (other.number === pr.number) {
        includesSource = other.head.repo?.id != null && other.head.repo.id === other.base.repo?.id;
        continue;
      }
      sharedHead = true;
      if (!mergeSha) continue;
      if (other.merge_commit_sha === mergeSha)
        return { merge: "shared", sharedHead, sourceOpen: includesSource };
      if (other.base.sha !== pr.baseSha || other.merge_commit_sha) continue;
      const { data } = await request("GET /repos/{owner}/{repo}/pulls/{pull_number}", {
        ...repo,
        pull_number: other.number,
      });
      if (data.state !== "open" || data.head.sha !== pr.headSha || data.base.sha !== pr.baseSha)
        continue;
      if (data.merge_commit_sha === mergeSha)
        return { merge: "shared", sharedHead, sourceOpen: includesSource };
      if (data.mergeable !== false && !data.merge_commit_sha) pending = true;
    }
    if (pulls.length < 100) {
      if (!associated || includesSource)
        return { merge: pending ? "pending" : "unique", sharedHead, sourceOpen: includesSource };
      // On the default branch the commit endpoint can return only the merged
      // PR that introduced the commit. Inspect open PRs in that case.
      associated = false;
      page = 0;
    }
  }
}

export async function retirePullRequestCheck(
  request: GitHubRequest,
  repo: Repository,
  appId: string,
  number: number,
  headSha: string,
  savedId: string,
  expectedSha?: string,
  reason = "This pull request's test merge is no longer current.",
) {
  const { data: check } = await request("GET /repos/{owner}/{repo}/check-runs/{check_run_id}", {
    ...repo,
    check_run_id: BigInt(savedId),
  }).catch((error: unknown) => {
    if (hasStatus(error, 404)) return { data: null };
    throw error;
  });
  if (
    !check ||
    String(check.app?.id) !== appId ||
    !check.external_id?.startsWith(`pr:${number}:`) ||
    check.head_sha === headSha ||
    check.head_sha === expectedSha ||
    (check.status === "completed" && check.conclusion !== "cancelled")
  )
    return;
  const cancelled: CheckUpdate = {
    status: "completed",
    conclusion: "cancelled",
    output: { title: check.name, summary: reason },
  };
  if (check.status !== "completed")
    await request("PATCH /repos/{owner}/{repo}/check-runs/{check_run_id}", {
      ...repo,
      check_run_id: BigInt(savedId),
      ...cancelled,
    });
  // Revocation can be redelivered after either write. Only close the head
  // record for this particular merge check, even when a newer attempt exists.
  await writeCommitCheck(
    request,
    appId,
    repo,
    { sha: headSha },
    headCheckName(check.name),
    `pr-head:${number}:${savedId}`,
    null,
    {
      ...cancelled,
      output: {
        title: check.name,
        summary: `${reason}\n\nPR #${number} · test merge \`${check.head_sha}\``,
      },
    },
    { existingOnly: true },
  );
}

export type CheckUpdate = {
  status: "queued" | "in_progress" | "completed";
  conclusion?:
    | "success"
    | "failure"
    | "cancelled"
    | "timed_out"
    | "neutral"
    | "skipped"
    | "action_required";
  started_at?: string;
  completed_at?: string;
  details_url?: string;
  output: { title: string; summary: string };
};

// Keep the ordinary required workflow name on the verified test merge. A head
// record describes a past run even after the base advances or another PR opens.
function headCheckName(workflow: string) {
  return `${workflow} (PR run)`;
}

// A newly opened, conflicting PR can share a head after another run finished.
// There is no merge check to publish, but an earlier head result is now ambiguous.
export async function retireAmbiguousHeadCheck(
  request: GitHubRequest,
  appId: string,
  repo: Repository,
  pr: PullRequestIdentity,
  workflow: string,
) {
  const { sharedHead, sourceOpen } = await pullRequestScopes(request, repo, pr);
  if (sharedHead && sourceOpen)
    await writeCommitCheck(
      request,
      appId,
      repo,
      { sha: pr.headSha, pullRequest: pr },
      headCheckName(workflow),
      "",
      null,
      null,
      { kind: "head", scopeState: "shared", existingOnly: true },
    );
}

async function writePullRequestHeadCheck(
  request: GitHubRequest,
  appId: string,
  repo: Repository,
  pr: PullRequest,
  name: string,
  key: string,
  update: CheckUpdate,
  options: WriteOptions,
  merge?: { sha: string; id: string | null; sharedHead: boolean },
) {
  const shared = merge?.sharedHead ?? (await pullRequestScopes(request, repo, pr)).sharedHead;
  const revision = merge?.id
    ? `[test merge \`${merge.sha}\`](${new URL(`runs/${merge.id}`, pr.pullsUrl).href})`
    : `PR head \`${pr.headSha}\``;
  return writeCommitCheck(
    request,
    appId,
    repo,
    { sha: pr.headSha, pullRequest: pr },
    headCheckName(name),
    key,
    null,
    {
      ...update,
      output: {
        ...update.output,
        title: `PR #${pr.number} · ${update.output.title}`,
        summary: `${update.output.summary}\n\nPR #${pr.number} · base \`${pr.baseSha}\` · ${revision}`,
      },
    },
    { ...options, scopeState: shared ? "shared" : "unique", kind: "head" },
  );
}

export async function writeCheckRun(
  request: GitHubRequest,
  appId: string,
  repo: Repository,
  target: CheckTarget | PendingCheckTarget,
  name: string,
  externalId: string,
  savedId: string | null | undefined,
  update: CheckUpdate,
  options: WriteOptions & { headKey?: string } = {},
): Promise<string | null> {
  const pr = target.pullRequest;
  if (target.sha === null) {
    if (pr && options.headKey)
      await writePullRequestHeadCheck(
        request,
        appId,
        repo,
        pr,
        name,
        options.headKey,
        update,
        options,
      );
    if (target.reason === "pending" && options.retryPending)
      throw new Error("Pull request test merge is pending");
    return null;
  }
  const scopes = pr ? await pullRequestScopes(request, repo, pr, target.sha) : undefined;
  const id = await writeCommitCheck(
    request,
    appId,
    repo,
    target,
    name,
    externalId,
    savedId,
    update,
    { ...options, scopeState: scopes?.merge },
  );
  if (pr && scopes && (id || scopes.sharedHead)) {
    await writePullRequestHeadCheck(
      request,
      appId,
      repo,
      pr,
      name,
      options.headKey ?? id ?? "",
      update,
      options,
      { sha: target.sha, id, sharedHead: scopes.sharedHead },
    );
  }
  return id;
}

async function writeCommitCheck(
  request: GitHubRequest,
  appId: string,
  repo: Repository,
  target: { sha: string; pullRequest?: PullRequestIdentity },
  name: string,
  externalId: string,
  savedId: string | null | undefined,
  update: CheckUpdate | null,
  {
    beforeWrite,
    retryPending,
    existingOnly,
    scopeState = "unique",
    kind = "merge",
  }: WriteOptions & { scopeState?: Scope; kind?: "merge" | "head" },
): Promise<string | null> {
  // A stored PR check can predate this reporting scheme or belong to a previous
  // test merge. GitHub cannot change its head_sha with PATCH.
  const prefix = kind === "head" ? "pr-head" : "pr";
  const ownedId = kind === "head" ? /^pr-head:[1-9][0-9]*:/u : /^pr:[1-9][0-9]*:/u;
  const scope = target.pullRequest ? `${prefix}:${target.pullRequest.number}:` : "";
  const qualifiedId = scope + externalId;
  const sharedId = `shared-pr-${kind}:${target.sha}`;
  const prior: { id: number | bigint; conclusion?: string | null; external_id?: string | null }[] =
    [];
  let id: number | bigint | undefined =
    !target.pullRequest && savedId ? BigInt(savedId) : undefined;
  if (!id) {
    for (let page = 1; ; page++) {
      const { data } = await request("GET /repos/{owner}/{repo}/commits/{ref}/check-runs", {
        ...repo,
        ref: target.sha,
        check_name: name,
        filter: "all",
        per_page: 100,
        page,
      });
      for (const check of data.check_runs) {
        if (String(check.app?.id) !== appId || (scope && check.head_sha !== target.sha)) continue;
        if (scope && (check.external_id === sharedId || ownedId.test(check.external_id ?? ""))) {
          prior.push(check);
          if (!check.external_id?.startsWith(scope)) scopeState = "shared";
        }
        if (
          check.external_id === qualifiedId ||
          (String(check.id) === savedId && (!scope || check.external_id?.startsWith(scope)))
        )
          id ??= check.id;
      }
      if (!scope && id) break;
      if (page * 100 >= data.total_count) break;
      if (page >= 20) throw new Error("Check reconciliation limit exceeded");
    }
  }
  if (scopeState === "pending") {
    if (retryPending) throw new Error("Pull request test merge is pending");
    return null;
  }
  if (scopeState === "shared") {
    // Keep GitHub evaluating the test merge even if the head has a green push
    // Check. A second PR can also open after the first Check already passed.
    const sharedUpdate = {
      status: "completed" as const,
      conclusion: kind === "head" ? ("neutral" as const) : ("action_required" as const),
      external_id: sharedId,
      details_url: target.pullRequest!.pullsUrl,
      output: {
        title: name,
        summary:
          kind === "head"
            ? "Multiple pull requests share this head commit. Each pull request has its own test merge and OpenCI results."
            : "Multiple pull requests share this test merge. See the individual OpenCI results. Update the branch and rerun to obtain a separate required check.",
      },
    };
    if (!prior.length && !existingOnly) {
      await beforeWrite?.();
      await request("POST /repos/{owner}/{repo}/check-runs", {
        ...repo,
        name,
        head_sha: target.sha,
        ...sharedUpdate,
      });
    }
    for (const check of prior) {
      if (check.conclusion === sharedUpdate.conclusion && check.external_id === sharedId) continue;
      await beforeWrite?.();
      await request("PATCH /repos/{owner}/{repo}/check-runs/{check_run_id}", {
        ...repo,
        check_run_id: check.id,
        ...sharedUpdate,
      });
    }
    return null;
  }
  if (!update) return null;
  await beforeWrite?.();
  if (id) {
    await request("PATCH /repos/{owner}/{repo}/check-runs/{check_run_id}", {
      ...repo,
      check_run_id: id,
      ...update,
    });
    return String(id);
  }
  if (existingOnly) return null;
  if (savedId && target.pullRequest) {
    await retirePullRequestCheck(
      request,
      repo,
      appId,
      target.pullRequest.number,
      target.pullRequest.headSha,
      savedId,
      target.sha,
    );
    await beforeWrite?.();
  }
  const { data } = await request("POST /repos/{owner}/{repo}/check-runs", {
    ...repo,
    name,
    head_sha: target.sha,
    external_id: qualifiedId,
    ...update,
  });
  return String(data.id);
}
