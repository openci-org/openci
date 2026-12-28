import { warn } from "firebase-functions/logger";
import { PullRequestCheckoutError, type MergeReadinessDiagnostics } from "./checkout_error.js";
import {
  retireAmbiguousHeadCheck,
  retirePullRequestCheck,
  writeCheckRun,
  type CheckTarget,
  type PendingCheckTarget,
} from "./check_run.js";
import {
  qrPublicationFailure,
  publishPullRequestQrCodes,
  type PullRequestQrCode,
} from "./pull_request_qr.js";
import {
  hasStatus,
  pullRequestCommentTarget,
  updatePullRequestComment,
  type GitHubRequest,
  type WithCommentLease,
} from "./pull_request_comment.js";
import {
  queuedCheckExternalId,
  type Context,
  type Dispatch,
  type Job,
  type Outcome,
  type CheckoutPlan,
} from "./model.js";
import type { SkippedCheck } from "../skipped_checks.js";
import { dashboardOrigin, dashboardRunUrl } from "../links.js";

const installationPermissions = {
  checkout: { contents: "read" },
  checks: { checks: "write" },
  pr_checks: { checks: "write", pull_requests: "read" },
  pull_request: { pull_requests: "read", contents: "read" },
  pr_comment: { contents: "read", pull_requests: "write" },
  pr_qr: { contents: "write", pull_requests: "write" },
} as const;

const checkoutVerificationTimeoutMs = 30_000;

type CheckoutJob = Pick<
  Job,
  | "githubBaseUrl"
  | "installationId"
  | "repositoryId"
  | "owner"
  | "repo"
  | "pullRequestNumber"
  | "isForkPullRequest"
  | "commitSha"
  | "branch"
>;
type PullRequestBase = { baseSha: string; baseBranch: string };
type CheckDispatch = Pick<
  Dispatch,
  | "checkRunId"
  | "runId"
  | "teamId"
  | "resultAt"
  | "updatedAt"
  | "failureSummary"
  | "pullRequestBaseSha"
  | "pullRequestBaseBranch"
  | "pullRequestMergeSha"
>;
type ResolvedCheckTarget = (CheckTarget & { baseMergeSha?: string }) | PendingCheckTarget;

async function readBaseSha(
  request: GitHubRequest,
  repo: { owner: string; repo: string },
  branch: string,
  signal: AbortSignal,
) {
  const ref = `heads/${branch}`;
  const { data } = await request("GET /repos/{owner}/{repo}/git/ref/{ref}", {
    ...repo,
    ref,
    request: { signal },
  }).catch(() => {
    signal.throwIfAborted();
    throw new PullRequestCheckoutError("unavailable");
  });
  if (
    data.ref !== `refs/${ref}` ||
    data.object?.type !== "commit" ||
    !/^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(data.object.sha ?? "")
  )
    throw new Error("Untrusted pull request base ref");
  return data.object.sha;
}

async function readMergeBase(
  request: GitHubRequest,
  repo: { owner: string; repo: string },
  mergeSha: string,
  headSha: string,
  signal: AbortSignal,
): Promise<string | undefined> {
  const { data: commit } = await request("GET /repos/{owner}/{repo}/git/commits/{commit_sha}", {
    ...repo,
    commit_sha: mergeSha,
    request: { signal },
  }).catch((error: unknown) => {
    signal.throwIfAborted();
    // The PR can advertise its merge before the Git object is readable.
    if (hasStatus(error, 404)) return { data: null };
    throw new PullRequestCheckoutError("unavailable");
  });
  if (
    commit?.sha === mergeSha &&
    commit.parents?.length === 2 &&
    commit.parents[1].sha === headSha &&
    /^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(commit.parents[0].sha)
  )
    return commit.parents[0].sha;
  return undefined;
}

async function isParentTestMerge(
  request: GitHubRequest,
  repo: { owner: string; repo: string },
  repositoryId: number | bigint,
  child: PullRequestBase & { number: number },
  mergeSha: string,
  signal: AbortSignal,
): Promise<boolean> {
  for (let page = 1; ; page++) {
    const { data: pulls } = await request("GET /repos/{owner}/{repo}/pulls", {
      ...repo,
      state: "open",
      head: `${repo.owner}:${child.baseBranch}`,
      page,
      per_page: 100,
      request: { signal },
    }).catch((error: unknown) => {
      signal.throwIfAborted();
      if (hasStatus(error, 404)) return { data: [] };
      throw new PullRequestCheckoutError("unavailable");
    });
    if (
      pulls.some(
        (parent) =>
          parent.number !== child.number &&
          parent.state === "open" &&
          parent.head.repo?.id === repositoryId &&
          parent.base.repo?.id === repositoryId &&
          parent.head.ref === child.baseBranch &&
          parent.head.sha === child.baseSha &&
          parent.merge_commit_sha === mergeSha,
      )
    )
      return (await readMergeBase(request, repo, mergeSha, child.baseSha, signal)) !== undefined;
    if (pulls.length < 100) return false;
  }
}

export interface GitHubOptions {
  appId: string;
  privateKey: string;
  apiBaseUrl: string;
  baseUrl: string;
  billingOrigin?: string;
  dashboardOrigin?: string;
}

export function githubOptions(options: GitHubOptions): GitHubOptions {
  for (const value of [options.apiBaseUrl, options.baseUrl]) {
    const url = new URL(value);
    if (
      url.protocol !== "https:" ||
      url.username ||
      url.password ||
      url.search ||
      url.hash ||
      value.endsWith("/")
    )
      throw new Error("Invalid GitHub configuration");
  }
  if (!/^[1-9][0-9]*$/.test(options.appId) || !options.privateKey)
    throw new Error("GitHub App credentials missing");
  return options;
}

export function buildGitHub(environment: NodeJS.ProcessEnv = process.env): ExecutionGitHub {
  return new ExecutionGitHub({
    appId: environment.GITHUB_APP_ID ?? "",
    privateKey: environment.GITHUB_APP_PRIVATE_KEY ?? "",
    apiBaseUrl: environment.GITHUB_API_BASE_URL ?? "https://api.github.com",
    baseUrl: environment.GITHUB_BASE_URL ?? "https://github.com",
    dashboardOrigin: dashboardOrigin(environment),
  });
}

export class ExecutionGitHub {
  constructor(readonly options: GitHubOptions) {
    githubOptions(options);
  }

  private async client(
    job: Pick<Job, "githubBaseUrl" | "installationId" | "repo" | "repositoryId"> & {
      isForkPullRequest?: boolean;
    },
    purpose: keyof typeof installationPermissions,
    signal?: AbortSignal,
  ): Promise<{ request: (typeof import("@octokit/request"))["request"]; token: string }> {
    if (job.isForkPullRequest && (purpose === "pr_comment" || purpose === "pr_qr"))
      throw new Error("Fork pull requests cannot publish comments or previews");
    if (
      (job.githubBaseUrl ?? "https://github.com") !== this.options.baseUrl ||
      !/^[1-9][0-9]*$/.test(job.installationId ?? "")
    )
      throw new Error("GitHub installation mismatch");
    if (
      job.repositoryId != null &&
      (!/^[1-9][0-9]*$/.test(job.repositoryId) || !Number.isSafeInteger(Number(job.repositoryId)))
    )
      throw new Error("Invalid GitHub repository ID");
    const [{ createAppAuth }, { request }] = await Promise.all([
      import("@octokit/auth-app"),
      import("@octokit/request"),
    ]);
    const transport = request.defaults({
      baseUrl: this.options.apiBaseUrl,
      // 2026-03-10 removes merge_commit_sha from PR responses.
      headers: { "x-github-api-version": "2022-11-28" },
      request: {
        fetch: (url: string | URL | Request, init?: RequestInit) =>
          fetch(url, {
            ...init,
            redirect: "error",
            signal: AbortSignal.any([
              AbortSignal.timeout(10000),
              ...(init?.signal ? [init.signal] : []),
              ...(signal ? [signal] : []),
            ]),
          }),
      },
    });
    const auth = createAppAuth({
      appId: this.options.appId,
      privateKey: this.options.privateKey,
      request: transport,
    });
    // Octokit coalesces concurrent installation auth calls across clients.
    // Each executor client must be able to revoke its own token independently.
    const { data: installation } = await transport(
      "POST /app/installations/{installation_id}/access_tokens",
      {
        request: { hook: auth.hook },
        installation_id: Number(job.installationId),
        ...(job.repositoryId != null
          ? { repository_ids: [Number(job.repositoryId)] }
          : { repositories: [job.repo] }),
        permissions: installationPermissions[purpose],
      },
    );
    return {
      request: transport.defaults({ headers: { authorization: `token ${installation.token}` } }),
      token: installation.token,
    };
  }

  async postPullRequestComment(
    job: Job,
    accountId: string,
    body: string,
    signal: AbortSignal,
    updateExisting?: { runNumber: number; withLease: WithCommentLease },
  ): Promise<void> {
    const client = await this.client(job, "pr_comment");
    try {
      const request = client.request.defaults({ request: { signal } });
      const target = await pullRequestCommentTarget(request, job, accountId);
      if (!target) throw new Error("Pull request no longer matches this job");
      if (updateExisting) {
        await updatePullRequestComment(
          request,
          this.options.appId,
          job,
          target,
          "workflow",
          updateExisting.runNumber,
          updateExisting.withLease,
          () => body,
        );
        return;
      }
      // A standalone comment can quote a managed comment, including its footer.
      await request("POST /repos/{owner}/{repo}/issues/{issue_number}/comments", {
        ...target.repo,
        issue_number: target.number,
        body: /\n<!-- openci-pr-[^\n]* -->\s*$/u.test(body)
          ? `${body}\n\n<!-- openci-standalone -->`
          : body,
      });
    } finally {
      await client.request("DELETE /installation/token").catch((failure: unknown) => {
        if (!hasStatus(failure, 401, 404))
          warn("GitHub PR comment token revocation failed", { jobId: job.id });
      });
    }
  }

  async postPullRequestQrCodes(
    job: Job,
    accountId: string,
    runNumber: number,
    codes: PullRequestQrCode[],
    signal: AbortSignal,
    withLease: WithCommentLease,
  ): Promise<void> {
    const client = await this.client(job, "pr_qr");
    try {
      await publishPullRequestQrCodes(
        client.request.defaults({ request: { signal } }),
        this.options.appId,
        job,
        accountId,
        runNumber,
        codes,
        withLease,
      );
    } finally {
      await client.request("DELETE /installation/token");
    }
  }

  async currentPullRequestRevision(job: Job, accountId: string, signal: AbortSignal) {
    const client = await this.client(job, "pull_request");
    try {
      const request = client.request.defaults({ request: { signal } });
      const target = await pullRequestCommentTarget(request, job, accountId);
      if (!target) return null;
      const pr = target.pullRequest;
      if (!pr.base.ref || !pr.head.ref) throw new Error("Missing pull request branch");
      const baseSha = await readBaseSha(request, target.repo, pr.base.ref, signal);
      return {
        number: target.number,
        repositoryId: target.repositoryId,
        head: { ref: pr.head.ref, sha: pr.head.sha },
        base: { ref: pr.base.ref, sha: baseSha },
      };
    } finally {
      await client.request("DELETE /installation/token");
    }
  }

  async postPullRequestResult(
    job: Job,
    accountId: string,
    order: bigint,
    signal: AbortSignal,
    withLease: WithCommentLease,
    render: (
      previous: string | null,
      files: (paths: string[]) => Promise<Map<string, string>>,
    ) => Promise<string | null>,
    variant: readonly string[],
  ): Promise<void> {
    const client = await this.client(job, "pr_comment");
    try {
      const request = client.request.defaults({ request: { signal } });
      const target = await pullRequestCommentTarget(request, job, accountId);
      if (target) {
        // In a monorepo, a package-relative analyzer path can match several files at the PR head.
        const files = async (paths: string[]) => {
          const matches = new Map<string, string>();
          if (!paths.length) return matches;
          const { data } = await request("GET /repos/{owner}/{repo}/git/trees/{tree_sha}", {
            ...target.repo,
            tree_sha: job.commitSha!,
            recursive: "1",
          }).catch((failure: unknown) => {
            if (hasStatus(failure, 404, 409, 422)) return { data: null };
            throw failure;
          });
          if (!data || data.truncated) return matches;
          for (const path of paths) {
            const found = data.tree.filter(
              (entry) =>
                entry.type === "blob" && (entry.path === path || entry.path?.endsWith("/" + path)),
            );
            if (found.length === 1 && found[0].path) matches.set(path, found[0].path);
          }
          return matches;
        };
        await updatePullRequestComment(
          request,
          this.options.appId,
          job,
          target,
          "result",
          order,
          withLease,
          (previous) => render(previous, files),
          variant,
        );
      }
    } finally {
      await client.request("DELETE /installation/token").catch((failure: unknown) => {
        if (!hasStatus(failure, 401, 404)) throw failure;
      });
    }
  }

  async skippedCheck(check: SkippedCheck): Promise<string | null> {
    const connection = check.connection;
    const leaseExpiresAt = Date.parse(check.leaseExpiresAt ?? "");
    if (
      connection.status !== "active" ||
      connection.githubApiBaseUrl !== this.options.apiBaseUrl ||
      String(connection.githubAppId) !== this.options.appId ||
      !/^[A-Za-z0-9_.-]+$/.test(check.owner) ||
      !/^[A-Za-z0-9_.-]+$/.test(check.repo) ||
      !/^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(check.commitSha) ||
      !check.workflowName.trim() ||
      !Number.isFinite(leaseExpiresAt) ||
      leaseExpiresAt <= Date.now()
    )
      throw new Error("Invalid skipped Check context");
    const { request } = await this.client(
      {
        ...check,
        installationId: connection.installationId,
        repositoryId: connection.repositoryId,
      },
      check.webhookTask.eventType === "pull_request" ? "pr_checks" : "checks",
    );
    const { data: repo } = await request("GET /repos/{owner}/{repo}", {
      owner: check.owner,
      repo: check.repo,
    });
    if (
      String(repo.owner.id) !== String(connection.accountId) ||
      (connection.repositoryId != null && String(repo.id) !== connection.repositoryId)
    )
      throw new Error("Skipped Check repository owner changed");
    const beforeWrite = () => {
      if (leaseExpiresAt - Date.now() < 15000)
        throw new Error("Skipped Check reporting lease expired");
    };
    const event = check.webhookTask;
    let target: ResolvedCheckTarget = { sha: check.commitSha };
    if (event.eventType === "pull_request") {
      const payload = JSON.parse(event.payload);
      const number = payload.number;
      const baseBranch = payload.pull_request?.base?.ref;
      const headRepoId = payload.pull_request?.head?.repo?.id;
      if (
        !Number.isSafeInteger(number) ||
        number < 1 ||
        !Number.isSafeInteger(headRepoId) ||
        headRepoId < 1 ||
        payload.pull_request?.base?.repo?.id !== repo.id ||
        typeof baseBranch !== "string" ||
        !baseBranch
      )
        throw new Error("Invalid skipped pull request");
      const job = {
        ...check,
        installationId: connection.installationId,
        repositoryId: connection.repositoryId,
        pullRequestNumber: String(number),
        isForkPullRequest: headRepoId !== repo.id,
      };
      target = await this.checkTarget(job, connection.accountId, {
        expectedBase: { baseSha: check.comparisonBaseSha, baseBranch },
      });
      if (target.sha === null && target.reason === "obsolete")
        await retireAmbiguousHeadCheck(
          request,
          this.options.appId,
          { owner: check.owner, repo: check.repo },
          this.checkPullRequest(job),
          check.workflowName,
          beforeWrite,
        );
    } else if (event.eventType !== "push" && event.eventType !== "release") {
      throw new Error("Unknown skipped Check event");
    }
    const at = new Date(Number(check.createdAt) * 1000).toISOString();
    const key = `skipped-${check.id}`;
    return writeCheckRun(
      request,
      this.options.appId,
      { owner: check.owner, repo: check.repo },
      target,
      check.workflowName,
      key,
      check.checkRunId,
      {
        status: "completed",
        conclusion: "skipped",
        started_at: at,
        completed_at: at,
        output: {
          title: "No matching changed paths",
          summary: "The complete changed-file list was excluded by this workflow's path filters.",
        },
      },
      {
        legacyHeadKey: key,
        retryPending: true,
        beforeWrite,
      },
    );
  }

  async isCommitOnDevelop(job: Job, commitSha: string, signal: AbortSignal): Promise<boolean> {
    const { request } = await this.client(job, "checkout");
    const repository = { owner: job.owner, repo: job.repo, request: { signal } };
    try {
      const { data: branch } = await request("GET /repos/{owner}/{repo}/branches/{branch}", {
        ...repository,
        branch: "develop",
      });
      const developSha = branch.commit?.sha;
      if (branch.name !== "develop" || !/^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(developSha ?? ""))
        throw new Error("Could not verify the develop branch");
      if (developSha === commitSha) return true;
      const { data } = await request("GET /repos/{owner}/{repo}/compare/{basehead}", {
        ...repository,
        basehead: `${commitSha}...${developSha}`,
        per_page: 1,
      });
      return data.status === "ahead" && data.merge_base_commit?.sha === commitSha;
    } finally {
      await request("DELETE /installation/token");
    }
  }

  async resolveCheckout(
    job: CheckoutJob,
    accountId: string,
    signal?: AbortSignal,
    retryMerge?: Context["retryMerge"],
  ): Promise<CheckoutPlan> {
    signal?.throwIfAborted();
    if (!/^[a-fA-F0-9]{40}(?:[a-fA-F0-9]{24})?$/.test(job.commitSha ?? ""))
      throw new Error("Invalid commit SHA");
    if (job.pullRequestNumber === null) {
      if (typeof job.branch !== "string" || !job.branch.trim())
        throw new Error("Missing push branch");
      return {
        event: "push",
        branch: job.branch,
        commitSha: job.commitSha!.toLowerCase(),
        checkoutSha: job.commitSha!.toLowerCase(),
      };
    }
    // Missing projections/invalid PR numbers must not silently become push jobs.
    const number = Number(job.pullRequestNumber);
    if (!/^[1-9][0-9]*$/.test(job.pullRequestNumber ?? "") || !Number.isSafeInteger(number))
      throw new Error("Invalid pull request metadata");
    const client = await this.client(job, "pull_request");
    const startedAt = Date.now();
    const deadline = startedAt + checkoutVerificationTimeoutMs;
    const readinessTimeout = AbortSignal.timeout(checkoutVerificationTimeoutMs);
    const readinessSignal = AbortSignal.any([readinessTimeout, ...(signal ? [signal] : [])]);
    let attempts = 0;
    const readiness = { reason: "not_ready" as "not_ready" | "stale_merge" };
    let observation: Omit<MergeReadinessDiagnostics, "attempts" | "elapsedMs"> = {};
    const diagnostics = () => ({ ...observation, attempts, elapsedMs: Date.now() - startedAt });
    const readinessError = () => new PullRequestCheckoutError(readiness.reason, diagnostics());
    const checkDeadline = () => {
      readinessSignal.throwIfAborted();
      if (Date.now() >= deadline) throw readinessError();
    };
    try {
      readinessSignal.throwIfAborted();
      const { data: repo } = await client
        .request("GET /repos/{owner}/{repo}", {
          owner: job.owner,
          repo: job.repo,
          request: { signal: readinessSignal },
        })
        .catch((error: unknown) => {
          signal?.throwIfAborted();
          if (readinessTimeout.aborted) throw readinessError();
          throw error;
        });
      if (
        !Number.isSafeInteger(repo.id) ||
        repo.id <= 0 ||
        String(repo.owner?.id) !== accountId ||
        (job.repositoryId != null && String(repo.id) !== job.repositoryId) ||
        repo.full_name?.toLowerCase() !== `${job.owner}/${job.repo}`.toLowerCase()
      )
        throw new Error("Untrusted pull request source");

      const readCandidate = async (): Promise<CheckoutPlan> => {
        checkDeadline();
        attempts++;
        const { data: pr, headers } = await client.request(
          "GET /repos/{owner}/{repo}/pulls/{pull_number}",
          {
            owner: job.owner,
            repo: job.repo,
            pull_number: number,
            request: { signal: readinessSignal },
          },
        );
        const headRepoId = pr.head?.repo?.id ?? 0;
        if (
          pr.number !== number ||
          pr.base?.repo?.id !== repo.id ||
          !Number.isSafeInteger(headRepoId) ||
          headRepoId <= 0 ||
          typeof pr.head?.ref !== "string" ||
          !pr.head.ref ||
          typeof pr.base?.ref !== "string" ||
          !pr.base.ref ||
          !/^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(pr.base?.sha ?? "")
        )
          throw new Error("Untrusted pull request source");
        const isFork = headRepoId !== repo.id;
        if (isFork !== job.isForkPullRequest) throw new Error("Untrusted pull request source");
        if (pr.head?.sha !== job.commitSha!.toLowerCase())
          throw new PullRequestCheckoutError("head_changed");
        if (pr.state !== "open" || pr.merged) throw new PullRequestCheckoutError("closed");
        if (pr.mergeable === false) throw new PullRequestCheckoutError("conflicts");
        readiness.reason = "not_ready";
        observation = { headSha: pr.head.sha };
        const requestId = headers["x-github-request-id"];
        if (requestId && /^[A-Za-z0-9:-]{1,128}$/.test(requestId))
          observation.requestId = requestId;
        checkDeadline();
        // PR metadata can retain an older base SHA. Pin the current branch
        // even when GitHub has not calculated mergeability or a merge SHA yet.
        const baseSha = await readBaseSha(
          client.request,
          { owner: job.owner, repo: job.repo },
          pr.base.ref,
          readinessSignal,
        );
        observation.baseSha = baseSha;
        const candidate = {
          event: "pull_request" as const,
          number,
          headBranch: pr.head.ref,
          baseBranch: pr.base.ref,
          headSha: pr.head.sha,
          baseSha,
        };
        checkDeadline();
        const mergeSha = pr.merge_commit_sha;
        const retryBase =
          retryMerge && retryMerge.mergeSha === mergeSha && retryMerge.baseBranch === pr.base.ref
            ? retryMerge.baseSha
            : undefined;
        if (
          (pr.mergeable === true || retryBase) &&
          mergeSha &&
          /^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(mergeSha)
        ) {
          observation.mergeSha = mergeSha;
          const repository = { owner: job.owner, repo: job.repo };
          const mergeBase = await readMergeBase(
            client.request,
            repository,
            mergeSha,
            pr.head.sha,
            readinessSignal,
          );
          if (mergeBase) {
            observation.mergeBaseSha = mergeBase;
            if (mergeBase === baseSha) return { ...candidate, checkoutSha: mergeSha };
            // GitHub can keep evaluating the same test merge after the base
            // moves. A manual retry may check out that exact, previously verified tree.
            if (retryBase)
              return {
                ...candidate,
                baseSha: retryBase,
                ...(mergeBase !== retryBase && { baseMergeSha: mergeBase }),
                checkoutSha: mergeSha,
              };
            // GitHub can compose the child on its parent PR's test merge.
            // The advertised parent merge must itself contain the live base tip.
            if (
              await isParentTestMerge(
                client.request,
                repository,
                repo.id,
                candidate,
                mergeBase,
                readinessSignal,
              )
            )
              return { ...candidate, baseMergeSha: mergeBase, checkoutSha: mergeSha };
            readiness.reason = "stale_merge";
          }
        }
        return { ...candidate, checkoutSha: null, fallback: diagnostics() };
      };

      let candidate = await readCandidate();
      checkDeadline();
      if (candidate.checkoutSha === null) {
        // Recheck once for a newly available merge. Polling here would tie up a build slot.
        candidate = await readCandidate();
        checkDeadline();
        if (candidate.checkoutSha === null) {
          // The VM determines conflicts from the pinned head and base even if GitHub has no test merge.
          const ref = job.isForkPullRequest
            ? `pull/${number}/head`
            : `heads/${candidate.headBranch}`;
          const { data: head } = await client.request("GET /repos/{owner}/{repo}/git/ref/{ref}", {
            owner: job.owner,
            repo: job.repo,
            ref,
            request: { signal: readinessSignal },
          });
          if (head.ref !== `refs/${ref}` || head.object?.type !== "commit")
            throw new Error("Untrusted pull request head ref");
          if (head.object.sha !== candidate.headSha)
            throw new PullRequestCheckoutError("head_changed");
          candidate.fallback.elapsedMs = Date.now() - startedAt;
        }
      }
      checkDeadline();
      return candidate;
    } catch (error) {
      signal?.throwIfAborted();
      if (readinessTimeout.aborted) throw readinessError();
      throw error;
    } finally {
      // Revoke independently of the execution signal, including cancellation.
      await client.request("DELETE /installation/token");
    }
  }

  async checkout(
    job: Job,
    accountId: string,
  ): Promise<{
    token: string;
    cloneUrl: string;
    defaultBranch: string;
    revoke: () => Promise<void>;
  }> {
    const client = await this.client(job, "checkout");
    const { data: repo } = await client.request("GET /repos/{owner}/{repo}", {
      owner: job.owner,
      repo: job.repo,
    });
    if (
      String(repo.owner.id) !== accountId ||
      (job.repositoryId != null && String(repo.id) !== job.repositoryId) ||
      repo.full_name.toLowerCase() !== `${job.owner}/${job.repo}`.toLowerCase()
    )
      throw new Error("Repository does not belong to the connected installation");
    const cloneUrl = `${this.options.baseUrl}/${encodeURIComponent(job.owner)}/${encodeURIComponent(job.repo)}.git`;
    return {
      token: client.token,
      cloneUrl,
      defaultBranch: repo.default_branch,
      revoke: async () => {
        await client.request("DELETE /installation/token");
      },
    };
  }

  private checkPullRequest(job: CheckoutJob) {
    const number = Number(job.pullRequestNumber);
    if (!Number.isSafeInteger(number) || number < 1) throw new Error("Invalid pull request number");
    return {
      number,
      isForkPullRequest: job.isForkPullRequest,
      headSha: job.commitSha!.toLowerCase(),
      pullsUrl: `${this.options.baseUrl}/${encodeURIComponent(job.owner)}/${encodeURIComponent(job.repo)}/pulls`,
    };
  }

  private async checkTarget(
    job: CheckoutJob,
    accountId: string | undefined,
    options: {
      checkout?: CheckoutPlan;
      expectedBase?: PullRequestBase;
      mergeSha?: string | null;
      retryMerge?: Context["retryMerge"];
      signal?: AbortSignal;
    } = {},
  ): Promise<ResolvedCheckTarget> {
    if (job.pullRequestNumber === null) return { sha: job.commitSha! };
    const pullRequest = this.checkPullRequest(job);
    if (options.mergeSha && options.expectedBase) {
      if (
        !/^[a-f0-9]{40}(?:[a-f0-9]{24})?$/.test(options.mergeSha) ||
        options.mergeSha === pullRequest.headSha ||
        options.mergeSha === options.expectedBase.baseSha
      )
        throw new Error("Invalid stored pull request test merge");
      return {
        sha: options.mergeSha,
        pullRequest: { ...pullRequest, ...options.expectedBase },
      };
    }
    if (!accountId) return { sha: null, reason: "obsolete" };
    let checkout: CheckoutPlan;
    try {
      checkout =
        options.checkout ??
        (await this.resolveCheckout(job, accountId, options.signal, options.retryMerge));
    } catch (error) {
      if (!(error instanceof PullRequestCheckoutError)) throw error;
      return {
        sha: null,
        reason: ["not_ready", "stale_merge", "unavailable"].includes(error.reason)
          ? "pending"
          : "obsolete",
      };
    }
    if (
      checkout.event !== "pull_request" ||
      checkout.number !== Number(job.pullRequestNumber) ||
      checkout.headSha !== job.commitSha?.toLowerCase()
    )
      throw new Error("Unverified pull request check");
    const { expectedBase } = options;
    if (
      expectedBase &&
      (checkout.baseSha !== expectedBase.baseSha || checkout.baseBranch !== expectedBase.baseBranch)
    )
      return checkout.baseBranch === expectedBase.baseBranch
        ? {
            sha: null,
            reason: "base_changed",
            pullRequest: { ...pullRequest, ...expectedBase },
          }
        : { sha: null, reason: "obsolete" };
    if (checkout.checkoutSha === null)
      return {
        sha: null,
        reason: "pending",
        pullRequest: { ...pullRequest, baseSha: checkout.baseSha, baseBranch: checkout.baseBranch },
      };
    if (checkout.checkoutSha === checkout.headSha || checkout.checkoutSha === checkout.baseSha)
      throw new Error("Invalid pull request test merge");
    return {
      sha: checkout.checkoutSha,
      baseMergeSha: checkout.baseMergeSha,
      pullRequest: { ...pullRequest, baseSha: checkout.baseSha, baseBranch: checkout.baseBranch },
    };
  }

  async check(
    job: Job,
    dispatch: CheckDispatch,
    outcome?: Outcome,
    context?: {
      accountId: string;
      checkout?: CheckoutPlan;
      retryMerge?: Context["retryMerge"];
      retryPending?: boolean;
      beforeWrite?: () => Promise<void>;
      signal?: AbortSignal;
    },
  ): Promise<string | null> {
    const expectedBase =
      dispatch.pullRequestBaseSha && dispatch.pullRequestBaseBranch
        ? { baseSha: dispatch.pullRequestBaseSha, baseBranch: dispatch.pullRequestBaseBranch }
        : undefined;
    // An unconfigured or historical attempt has no verified base to attest to.
    // The completion reporter can still deliver its diagnostic directly to the PR.
    const target: ResolvedCheckTarget =
      job.pullRequestNumber !== null &&
      !context?.checkout &&
      !expectedBase &&
      outcome !== "card_required"
        ? { sha: null, reason: "obsolete" }
        : await this.checkTarget(job, context?.accountId, {
            ...context,
            retryMerge: outcome === "card_required" ? context?.retryMerge : undefined,
            expectedBase,
            mergeSha: dispatch.pullRequestMergeSha,
          });
    const repo = { owner: job.owner, repo: job.repo };
    if (target.sha === null && !target.pullRequest) {
      // A transient lookup failure cannot invalidate the saved check. Recovery
      // still needs its ID if the job has only published the queued check.
      if (target.reason === "pending" && (context?.retryPending || dispatch.checkRunId))
        throw new Error("Pull request test merge is pending");
      if (dispatch.checkRunId && job.pullRequestNumber) {
        const { request } = await this.client(job, "checks", context?.signal);
        await retirePullRequestCheck(
          request,
          repo,
          this.options.appId,
          Number(job.pullRequestNumber),
          job.commitSha!,
          dispatch.checkRunId,
          { beforeWrite: context?.beforeWrite },
        );
      }
      return null;
    }
    const { request } = await this.client(
      job,
      target.pullRequest ? "pr_checks" : "checks",
      context?.signal,
    );
    const details_url = dashboardRunUrl(this.options.dashboardOrigin, job.id);
    if (outcome === "card_required") {
      const url = new URL("/billing", this.options.billingOrigin ?? "https://dashboard.openci.org");
      url.searchParams.set("teamId", dispatch.teamId!);
      return writeCheckRun(
        request,
        this.options.appId,
        repo,
        target,
        job.workflowName!,
        queuedCheckExternalId(job),
        dispatch.checkRunId,
        {
          status: "queued",
          details_url,
          output: {
            title: "Waiting for a billing card",
            summary: `[Register a billing card for this team](${url.href}). This job will resume automatically once the card is confirmed.`,
          },
        },
      );
    }
    const buildResult = outcome === "success" || outcome === "failure" || outcome === "timed_out";
    // A local merge used the direct branch tip. Its tree can differ from
    // GitHub's stacked merge even when the recorded head and base still match.
    const needsStackedRun =
      target.sha !== null &&
      !!target.baseMergeSha &&
      context?.checkout?.checkoutSha !== target.sha &&
      buildResult;
    const output =
      outcome === "failure" && dispatch.failureSummary
        ? {
            title:
              dispatch.failureSummary === qrPublicationFailure
                ? "Pull request QR code publication failed"
                : "Pull request checkout failed",
            summary: dispatch.failureSummary,
          }
        : {
            title: job.workflowName!,
            summary: outcome
              ? `Build result: ${outcome.replaceAll("_", " ")}.`
              : "The build is running.",
          };
    return writeCheckRun(
      request,
      this.options.appId,
      repo,
      target,
      job.workflowName!,
      dispatch.runId!,
      dispatch.checkRunId,
      outcome
        ? {
            status: "completed",
            conclusion: needsStackedRun
              ? "action_required"
              : outcome === "blocked"
                ? "neutral"
                : outcome,
            completed_at: new Date(dispatch.resultAt ?? dispatch.updatedAt).toISOString(),
            details_url,
            output: needsStackedRun
              ? {
                  title: "Rerun on the stacked pull request merge",
                  summary:
                    "This build tested the direct base branch. Rerun the workflow to test the merge that includes the parent pull request.",
                }
              : output,
          }
        : { status: "in_progress", details_url, output },
      {
        beforeWrite: context?.beforeWrite,
        retryPending: context?.retryPending,
        localMergeResult: buildResult && !!expectedBase && !dispatch.pullRequestMergeSha,
        // Previous releases used a separate mirror identity for local merges.
        legacyHeadKey:
          expectedBase && !dispatch.pullRequestMergeSha ? `local:${dispatch.runId}` : undefined,
      },
    );
  }

  /** Called under the persisted job lease, before any executor can claim it. */
  async queuedCheck(
    job: Job,
    externalId: string,
    savedId: string | null,
    accountId: string,
    signal: AbortSignal,
    retryMerge?: Context["retryMerge"],
  ): Promise<string | null> {
    const { request } = await this.client(
      job,
      job.pullRequestNumber === null ? "checks" : "pr_checks",
      signal,
    );
    const { data: repo } = await request("GET /repos/{owner}/{repo}", {
      owner: job.owner,
      repo: job.repo,
    });
    if (
      String(repo.owner.id) !== accountId ||
      (job.repositoryId != null && String(repo.id) !== job.repositoryId) ||
      repo.full_name.toLowerCase() !== `${job.owner}/${job.repo}`.toLowerCase()
    )
      throw new Error("Repository does not belong to the connected installation");
    const cancellingPullRequest = job.status === "CANCELLED" && !!job.pullRequestNumber;
    if (cancellingPullRequest && savedId) {
      await retirePullRequestCheck(
        request,
        { owner: job.owner, repo: job.repo },
        this.options.appId,
        Number(job.pullRequestNumber),
        job.commitSha!,
        savedId,
        { reason: "The build was cancelled." },
      );
      return null;
    }
    const target = await this.checkTarget(job, accountId, { signal, retryMerge });
    if (target.sha === null && !target.pullRequest) {
      if (target.reason === "pending") return savedId;
      if (job.pullRequestNumber && !cancellingPullRequest)
        await retireAmbiguousHeadCheck(
          request,
          this.options.appId,
          { owner: job.owner, repo: job.repo },
          this.checkPullRequest(job),
          job.workflowName!,
        );
      if (savedId && job.pullRequestNumber)
        await retirePullRequestCheck(
          request,
          { owner: job.owner, repo: job.repo },
          this.options.appId,
          Number(job.pullRequestNumber),
          job.commitSha!,
          savedId,
        );
      return null;
    }
    const details_url = dashboardRunUrl(this.options.dashboardOrigin, job.id);
    return writeCheckRun(
      request,
      this.options.appId,
      { owner: job.owner, repo: job.repo },
      target,
      job.workflowName!,
      externalId,
      savedId,
      job.status === "CANCELLED"
        ? {
            status: "completed",
            conclusion: "cancelled",
            completed_at: new Date().toISOString(),
            details_url,
            output: { title: job.workflowName!, summary: "The build was cancelled." },
          }
        : {
            status: "queued",
            details_url,
            output: { title: job.workflowName!, summary: "Waiting for the build to start." },
          },
      { existingOnly: cancellingPullRequest },
    );
  }
}
