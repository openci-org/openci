import { hasStatus, type GitHubRequest } from "./pull_request_comment.js";

export type CheckTarget = {
  sha: string;
  pullRequest?: {
    number: number;
    isForkPullRequest: boolean;
    headSha: string;
    baseSha: string;
    baseBranch: string;
    pullsUrl: string;
  };
};
export type PendingCheckTarget = {
  sha: null;
  reason: "obsolete" | "pending" | "base_changed";
  pullRequest?: CheckTarget["pullRequest"];
};

type Repository = { owner: string; repo: string };
type PullRequest = NonNullable<CheckTarget["pullRequest"]>;
type PullRequestIdentity = Omit<PullRequest, "baseSha" | "baseBranch">;
type Scope = "unique" | "shared" | "pending";
const sharedCommit = Symbol("shared PR commit");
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
): Promise<{ merge: Scope; sharedHead: boolean; sourceOpen: boolean; baseBranch?: string }> {
  let associated = true;
  let includesSource = false;
  let baseBranch: string | undefined;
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
        baseBranch = other.base.ref;
        const headId = other.head.repo?.id;
        const baseId = other.base.repo?.id;
        includesSource =
          headId != null && baseId != null && (headId !== baseId) === pr.isForkPullRequest;
        continue;
      }
      sharedHead = true;
      if (!mergeSha) continue;
      if (other.merge_commit_sha === mergeSha)
        return { merge: "shared", sharedHead, sourceOpen: includesSource, baseBranch };
      if (other.base.sha !== pr.baseSha || other.merge_commit_sha) continue;
      const { data } = await request("GET /repos/{owner}/{repo}/pulls/{pull_number}", {
        ...repo,
        pull_number: other.number,
      });
      if (data.state !== "open" || data.head.sha !== pr.headSha || data.base.sha !== pr.baseSha)
        continue;
      if (data.merge_commit_sha === mergeSha)
        return { merge: "shared", sharedHead, sourceOpen: includesSource, baseBranch };
      if (data.mergeable !== false && !data.merge_commit_sha) pending = true;
    }
    if (pulls.length < 100) {
      if (!associated || includesSource)
        return {
          merge: pending ? "pending" : "unique",
          sharedHead,
          sourceOpen: includesSource,
          baseBranch,
        };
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
  {
    expectedSha,
    reason = "This pull request's test merge is no longer current.",
    beforeWrite,
  }: { expectedSha?: string; reason?: string; beforeWrite?: WriteOptions["beforeWrite"] } = {},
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
    check.head_sha === expectedSha ||
    (check.status === "completed" && check.conclusion !== "cancelled")
  )
    return;
  const cancelled: CheckUpdate = {
    status: "completed",
    conclusion: "cancelled",
    output: { title: check.name, summary: reason },
  };
  if (check.status !== "completed") {
    await beforeWrite?.();
    await request("PATCH /repos/{owner}/{repo}/check-runs/{check_run_id}", {
      ...repo,
      check_run_id: BigInt(savedId),
      ...cancelled,
    });
  }
  // Older executions also published a second check on the head. Close it on
  // redelivery even if the original cancellation already succeeded.
  if (check.head_sha !== headSha)
    await writeCommitCheck(
      request,
      appId,
      repo,
      { sha: headSha },
      `${check.name} (PR run)`,
      `pr-head:${number}:${savedId}`,
      null,
      cancelled,
      { existingOnly: true, beforeWrite },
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

// A newly opened, conflicting PR can share a head after another run finished.
// There is no merge check to publish, but an earlier head result is now ambiguous.
export async function retireAmbiguousHeadCheck(
  request: GitHubRequest,
  appId: string,
  repo: Repository,
  pr: PullRequestIdentity,
  workflow: string,
  beforeWrite?: WriteOptions["beforeWrite"],
) {
  const { sharedHead, sourceOpen } = await pullRequestScopes(request, repo, pr);
  if (sharedHead && sourceOpen)
    await writeCommitCheck(
      request,
      appId,
      repo,
      { sha: pr.headSha, pullRequest: pr },
      workflow,
      "",
      null,
      null,
      { kind: "head", scopeState: "shared", existingOnly: true, beforeWrite },
    );
}

// GitHub may build a child on the parent's test merge instead of the direct
// branch tip. Until its merge is known, a local result cannot cover that stack.
async function hasOpenParent(request: GitHubRequest, repo: Repository, baseBranch: string) {
  const { data } = await request("GET /repos/{owner}/{repo}/pulls", {
    ...repo,
    state: "open",
    head: `${repo.owner}:${baseBranch}`,
    per_page: 1,
  });
  return data.length > 0;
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
  options: WriteOptions & { legacyHeadKey?: string; localMergeResult?: boolean } = {},
): Promise<string | null> {
  const pr = target.pullRequest;
  if (!pr) {
    if (target.sha !== null) {
      const id = await writeCommitCheck(
        request,
        appId,
        repo,
        target,
        name,
        externalId,
        savedId,
        update,
        options,
      );
      return typeof id === "string" ? id : null;
    }
    if (target.reason === "pending" && options.retryPending)
      throw new Error("Pull request test merge is pending");
    return null;
  }

  const scopes = await pullRequestScopes(request, repo, pr, target.sha ?? undefined);
  if (scopes.baseBranch && scopes.baseBranch !== pr.baseBranch) {
    // A new target branch can start a separate job on this same head.
    if (savedId)
      await retirePullRequestCheck(request, repo, appId, pr.number, pr.headSha, savedId, {
        beforeWrite: options.beforeWrite,
      });
    return null;
  }
  // checkTarget has revalidated the pinned base and head. A direct local
  // merge can finish on a unique PR head even if GitHub's merge stays stale.
  const pending = target.sha === null && target.reason === "pending";
  const localMerge =
    pending &&
    options.localMergeResult &&
    scopes.sourceOpen &&
    !scopes.sharedHead &&
    !(await hasOpenParent(request, repo, pr.baseBranch));
  const revision = target.sha
    ? `[test merge \`${target.sha}\`](${new URL(`commit/${target.sha}`, pr.pullsUrl).href})`
    : `head \`${pr.headSha}\`${localMerge ? " (local merge)" : ""}`;
  const summary = `${update.output.summary}\n\nPR #${pr.number} · base \`${pr.baseSha}\` · ${revision}`;
  const result = { ...update, output: { ...update.output, summary } };

  // A saved merge check from an earlier release must finish on its original SHA.
  // Looking it up by external ID also recovers a lost creation response.
  const writeMerge = async (existingOnly?: boolean) => {
    if (target.sha === null) return null;
    const id = await writeCommitCheck(
      request,
      appId,
      repo,
      target,
      name,
      externalId,
      savedId,
      result,
      {
        ...options,
        existingOnly,
        scopeState: scopes.merge,
      },
    );
    if (typeof id === "string") {
      // Older local runs and path exclusions could publish a head mirror before obtaining a merge check ID.
      const keys = options.legacyHeadKey ? [options.legacyHeadKey, id] : [id];
      for (const key of keys)
        await writeCommitCheck(
          request,
          appId,
          repo,
          { sha: pr.headSha },
          `${name} (PR run)`,
          `pr-head:${pr.number}:${key}`,
          null,
          result,
          { beforeWrite: options.beforeWrite, existingOnly: true },
        );
    }
    return id;
  };
  if (!scopes.sharedHead && target.sha !== null) {
    const previous = await writeMerge(true);
    if (previous !== null) return previous === sharedCommit ? null : previous;
  }

  // A skip can wait without publishing a check, but a shared head may already
  // carry a passing result that belongs to another PR.
  if (pending && update.conclusion === "skipped" && !scopes.sharedHead) {
    if (options.retryPending) throw new Error("Pull request test merge is pending");
    return null;
  }
  const waitForMerge =
    pending && !localMerge && (update.conclusion === "success" || update.conclusion === "neutral");
  const headUpdate: CheckUpdate = waitForMerge
    ? {
        ...result,
        conclusion: "action_required",
        output: {
          ...result.output,
          summary: `${summary}\n\nWaiting for GitHub to verify the test merge.`,
        },
      }
    : result;
  const headId = await writeCommitCheck(
    request,
    appId,
    repo,
    { sha: pr.headSha, pullRequest: pr },
    name,
    externalId,
    savedId,
    headUpdate,
    {
      ...options,
      kind: "head",
      scopeState: scopes.sharedHead ? "shared" : "unique",
      preserveCompleted: waitForMerge,
    },
  );
  if (localMerge && typeof headId === "string") return headId;
  if (pending && update.status === "completed") {
    // An unsaved ID schedules reconciliation. The attempt's external ID finds
    // this same head check when GitHub makes the merge available.
    if (options.retryPending) throw new Error("Pull request test merge is pending");
    return null;
  }
  if (headId !== sharedCommit) return headId;
  const mergeId = await writeMerge(options.existingOnly);
  return typeof mergeId === "string" ? mergeId : null;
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
    preserveCompleted = false,
  }: WriteOptions & { scopeState?: Scope; kind?: "merge" | "head"; preserveCompleted?: boolean },
): Promise<string | null | typeof sharedCommit> {
  // GitHub cannot change head_sha on a check saved for an earlier test merge.
  const scope = target.pullRequest ? `pr:${target.pullRequest.number}:` : "";
  const qualifiedId = scope + externalId;
  const sharedId = `shared-pr-${kind}:${target.sha}`;
  const prior: { id: number | bigint; conclusion?: string | null; external_id?: string | null }[] =
    [];
  let id: number | bigint | undefined =
    !target.pullRequest && savedId ? BigInt(savedId) : undefined;
  let alreadyCompleted = false;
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
        if (
          scope &&
          (check.external_id === sharedId || /^pr:[1-9][0-9]*:/u.test(check.external_id ?? ""))
        ) {
          prior.push(check);
          if (!check.external_id?.startsWith(scope)) scopeState = "shared";
        }
        if (
          !id &&
          (check.external_id === qualifiedId ||
            (String(check.id) === savedId && (!scope || check.external_id?.startsWith(scope))))
        ) {
          id = check.id;
          alreadyCompleted = check.status === "completed";
        }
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
      conclusion: "action_required" as const,
      external_id: sharedId,
      details_url: target.pullRequest!.pullsUrl,
      output: {
        title: name,
        summary:
          kind === "head"
            ? "Multiple pull requests share this head commit. See the check on each pull request’s test merge."
            : "Multiple pull requests share this test merge. See the individual OpenCI results. Update the branch and rerun to obtain a separate required check.",
      },
    };
    if (kind === "merge" && !prior.length && !existingOnly) {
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
    return sharedCommit;
  }
  if (!update || (!id && existingOnly)) return null;
  if (id && alreadyCompleted && (preserveCompleted || update.status !== "completed"))
    return String(id);
  if (id) {
    await beforeWrite?.();
    await request("PATCH /repos/{owner}/{repo}/check-runs/{check_run_id}", {
      ...repo,
      check_run_id: id,
      ...(kind === "head" && { external_id: qualifiedId }),
      ...update,
    });
    return String(id);
  }
  if (savedId && target.pullRequest) {
    await retirePullRequestCheck(
      request,
      repo,
      appId,
      target.pullRequest.number,
      target.pullRequest.headSha,
      savedId,
      { expectedSha: target.sha, beforeWrite },
    );
  }
  await beforeWrite?.();
  const { data } = await request("POST /repos/{owner}/{repo}/check-runs", {
    ...repo,
    name,
    head_sha: target.sha,
    external_id: qualifiedId,
    ...update,
  });
  return String(data.id);
}
