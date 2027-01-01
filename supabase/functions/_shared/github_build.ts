import { Buffer } from "node:buffer";
import { sign } from "node:crypto";
import { env, githubApp, permitsBuild, positiveId } from "./github.ts";
import { type Preview, previewOutput } from "./hosting_preview.ts";
import { workflowRoot, workflowRoots } from "./workflow_path.ts";

export type Repo = {
  appId: string;
  teamId: string;
  fullName: string;
  repositoryId: number;
  installationId: number;
};
export type Source = {
  headSha: string;
  pullNumber: number | null;
  beforeSha: string | null;
  branch: string;
  headBranch?: string;
  forkRepositoryId?: number;
  releaseId?: number;
};

// Opt in only on workers with an isolated Incus network. This is in addition
// to the repository's Linux allowlist and the base branch's ForkCITrigger.
export function forkWorkflows() {
  return (Deno.env.get("GENUINECI_FORK_WORKFLOWS") ?? "").split(",")
    .map((path) => path.trim()).filter(Boolean);
}

export function releaseWorkflows(repo: Repo): string[] {
  if (!permitsBuild(repo)) return [];
  const { migration } = githubApp();
  const raw = Deno.env.get("GENUINECI_RELEASE_TARGETS");
  // On a dual-App host the old path list belongs exclusively to the pinned
  // repository. A single-App host can opt into scoped grants independently.
  if (migration ? repo.appId === migration.appId : raw === undefined) {
    return (Deno.env.get("GENUINECI_RELEASE_WORKFLOWS") ?? "").split(",")
      .map((path) => path.trim()).filter(Boolean);
  }
  if (raw === undefined) return [];
  const prefix =
    [repo.appId, repo.teamId, repo.installationId, repo.repositoryId].join(
      ":",
    ) + ":";
  let targets: unknown;
  try {
    targets = JSON.parse(raw);
  } catch {
    throw new Error("Invalid release targets");
  }
  if (!Array.isArray(targets)) throw new Error("Invalid release targets");
  const paths = new Set<string>();
  for (const target of targets) {
    if (typeof target !== "string") throw new Error("Invalid release targets");
    if (!target.startsWith(prefix)) continue;
    const path = target.slice(prefix.length);
    if (!workflowRoot(path)) throw new Error("Invalid release targets");
    paths.add(path);
  }
  return [...paths];
}

export type Check = {
  name: string;
  headSha: string;
  jobId: string;
  checkId: number | null;
  preview?: Preview | null;
  status:
    | "queued"
    | "running"
    | "succeeded"
    | "failed"
    | "cancelled"
    | "timed_out"
    | "skipped";
};

function appJwt(repo: Repo) {
  if (!permitsBuild(repo)) throw new Error("GitHub App scope mismatch");
  const now = Math.floor(Date.now() / 1000);
  const encode = (data: object) =>
    Buffer.from(JSON.stringify(data)).toString("base64url");
  const payload = encode({
    iat: now - 60,
    exp: now + 540,
    iss: repo.appId,
  });
  const data = encode({ alg: "RS256", typ: "JWT" }) + "." + payload;
  const key = env(
    repo.appId === githubApp().appId
      ? "GITHUB_APP_PRIVATE_KEY"
      : "GITHUB_MIGRATION_APP_PRIVATE_KEY",
  ).replaceAll("\\n", "\n");
  return data + "." +
    sign("sha256", Buffer.from(data), key).toString("base64url");
}

export class GitHubError extends Error {
  constructor(readonly status: number) {
    super("GitHub API returned " + status);
  }
}

async function api(
  token: string,
  path: string,
  method = "GET",
  body?: object,
  signal?: AbortSignal,
) {
  const response = await fetch(githubApp().api + path, {
    method,
    redirect: "error",
    signal: signal
      ? AbortSignal.any([signal, AbortSignal.timeout(15000)])
      : AbortSignal.timeout(15000),
    headers: {
      accept: "application/vnd.github+json",
      authorization: "Bearer " + token,
      "user-agent": "GenuineCI",
      "content-type": "application/json",
    },
    body: body && JSON.stringify(body),
  });
  if (!response.ok) {
    await response.body?.cancel();
    throw new GitHubError(response.status);
  }
  return response.status === 204 ? null : await response.json();
}

async function tokenFor(repo: Repo, permissions: Record<string, string>) {
  if (
    !positiveId(repo.repositoryId) || !positiveId(repo.installationId) ||
    !/^[a-zA-Z0-9_-]+\/(?!\.{1,2}$)[a-zA-Z0-9_.-]+$/.test(repo.fullName)
  ) {
    throw new Error("Invalid GitHub repository");
  }
  const auth = await api(
    appJwt(repo),
    `/app/installations/${repo.installationId}/access_tokens`,
    "POST",
    { repository_ids: [repo.repositoryId], permissions },
  );
  if (typeof auth?.token !== "string" || !auth.token) {
    throw new Error("Missing installation token");
  }
  return auth.token as string;
}

export function checkoutToken(repo: Repo) {
  return tokenFor(repo, { contents: "read" });
}

// The private planner receives pinned source and paths, never GitHub credentials.
export async function planWorkflows(
  source: Source,
  workflows: { path: string; source: string }[],
  changedFiles: string[] | null,
): Promise<{
  path: string;
  name: string;
  machine: "linux-medium" | "linux-large" | "macos-latest";
  flutterVersion: string | null;
  cancelPreviousRuns: boolean;
  skipped: boolean;
}[]> {
  const response = await fetch(env("PLANNER_URL"), {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(15000),
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      event: source.releaseId !== undefined
        ? "release"
        : source.pullNumber === null
        ? "push"
        : "pull_request",
      branch: source.branch,
      ...(source.forkRepositoryId !== undefined ? { fork: true } : {}),
      workflows,
      changedFiles,
    }),
  });
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error("Planner rejected input");
  }
  return (await response.json()).workflows;
}

// A manual retry or a delayed webhook must not overwrite a later deployment.
export async function currentPush(
  repo: Repo,
  token: string,
  source: Source,
  path: string,
) {
  if (source.releaseId !== undefined || source.pullNumber !== null) {
    return false;
  }
  const branch = source.branch.split("/").map(encodeURIComponent).join("/");
  const read = (path: string) => api(token, "/repos/" + repo.fullName + path);
  const ref = await read("/git/ref/heads/" + branch);
  if (
    ref.ref !== "refs/heads/" + source.branch || ref.object?.type !== "commit"
  ) {
    return false;
  }
  const tip = sha(ref.object.sha);
  if (tip === sha(source.headSha)) return true;

  // A later, unrelated push has no replacement deployment. Require a complete
  // descendant diff and an explicit path skip from this very workflow.
  const paths = await changedFiles(
    read,
    { ...source, headSha: tip },
    source.headSha,
  );
  if (!paths || paths.includes(path)) return false;
  const commit = await read("/git/commits/" + tip);
  if (commit.sha !== tip) return false;
  const files = await workflows(read, commit.tree.sha, [path]);
  if (files.length !== 1) return false;
  const plan = await planWorkflows(source, files, paths);
  return plan.length === 1 && plan[0].path === path && plan[0].skipped === true;
}

async function readPull(
  repo: Repo,
  token: string,
  source: Source,
  signal?: AbortSignal,
) {
  const { pullNumber, branch, headBranch, forkRepositoryId } = source;
  if (!positiveId(pullNumber)) throw new Error("Invalid PR number");
  const pr = await api(
    token,
    "/repos/" + repo.fullName + "/pulls/" + pullNumber,
    "GET",
    undefined,
    signal,
  );
  if (
    pr.state !== "open" || pr.number !== pullNumber ||
    pr.head?.repo?.id !== (forkRepositoryId ?? repo.repositoryId) ||
    pr.base?.repo?.id !== repo.repositoryId ||
    (forkRepositoryId !== undefined && pr.base.repo.private !== false) ||
    pr.head.sha !== source.headSha || branch !== pr.base.ref ||
    (headBranch && headBranch !== pr.head.ref)
  ) return null;
  return pr;
}

export const mediaBranch = "openci/pr-qr";
export type QrRequest = (
  path: string,
  method?: string,
  body?: object,
) => Promise<unknown>;

// Only the control plane receives this token. Bind every request to the
// installation's single repository and recheck the PR before publishing.
export async function withQrAccess(
  repo: Repo,
  source: Source,
  signal: AbortSignal,
  publish: (
    request: QrRequest,
    current: () => Promise<boolean>,
  ) => Promise<void>,
) {
  if (
    source.forkRepositoryId !== undefined || !positiveId(source.pullNumber) ||
    source.releaseId !== undefined || source.branch === mediaBranch ||
    source.headBranch === mediaBranch || !source.headBranch
  ) {
    throw new Error("Expected a same-repository PR");
  }
  signal.throwIfAborted();
  const token = await tokenFor(repo, {
    contents: "write",
    pull_requests: "write",
  });
  try {
    const current = async () => {
      const pull = await readPull(repo, token, source, signal);
      return !!pull && pull.base.repo.default_branch !== mediaBranch;
    };
    if (await current()) {
      await publish(
        (path, method, body) =>
          api(token, "/repos/" + repo.fullName + path, method, body, signal),
        current,
      );
    }
  } finally {
    await revokeToken(token);
  }
}

// Preview channels are reused across commits. Never send a PR token to Git.
export async function currentPreview(repo: Repo, source: Source) {
  if (source.forkRepositoryId !== undefined || !source.pullNumber) return false;
  const token = await tokenFor(repo, { pull_requests: "read" });
  try {
    return (await readPull(repo, token, source)) !== null;
  } finally {
    await revokeToken(token);
  }
}

export async function revokeToken(token: string) {
  await api(token, "/installation/token", "DELETE");
}

function sha(value: unknown) {
  if (typeof value !== "string" || !/^(?!0+$)[a-f0-9]{40}$/.test(value)) {
    throw new Error("Invalid GitHub SHA");
  }
  return value;
}

type Read = (path: string) => ReturnType<typeof api>;

// Compare immutable revisions. GitHub omits any changed files beyond 300.
// A missing or ambiguous diff must run all otherwise matching workflows.
async function changedFiles(
  read: Read,
  source: Source,
  base: string | null,
  expected?: number,
): Promise<string[] | null> {
  if (!base || /^0+$/.test(base)) return null;
  try {
    const diff = await read(
      `/compare/${sha(base)}...${source.headSha}?per_page=1`,
    );
    if (
      diff.base_commit?.sha !== base || !Array.isArray(diff.files) ||
      diff.files.length >= 300 ||
      (expected !== undefined && diff.files.length !== expected) ||
      (source.pullNumber === null &&
        (diff.merge_base_commit?.sha !== base || diff.status !== "ahead"))
    ) return null;
    const paths = new Set<string>();
    for (const file of diff.files) {
      if (
        typeof file.filename !== "string" || !file.filename ||
        paths.has(file.filename)
      ) return null;
      paths.add(file.filename);
      if (file.status === "renamed" || file.previous_filename != null) {
        if (
          typeof file.previous_filename !== "string" || !file.previous_filename
        ) return null;
        paths.add(file.previous_filename);
      }
    }
    return [...paths];
  } catch {
    return null;
  }
}

type TreeEntry = {
  type: string;
  mode: string;
  sha: string;
  path: string;
  size: number;
};
async function workflows(read: Read, root: string, enabled: string[] | null) {
  async function tree(id: string, recursive = false): Promise<TreeEntry[]> {
    const result = await read(
      "/git/trees/" + sha(id) + (recursive ? "?recursive=1" : ""),
    );
    if (result.truncated !== false || !Array.isArray(result.tree)) {
      throw new Error("Incomplete workflow tree");
    }
    return result.tree;
  }
  const entries = await tree(root);
  const directory = workflowRoots.map((name) =>
    entries.find((entry) => entry.type === "tree" && entry.path === name)
  ).find((entry) => entry !== undefined);
  if (!directory) return [];
  // Same workflow layout as the Dart planner. Never follow symlinks.
  const files = (await tree(directory.sha, true)).filter((entry) => {
    const path = directory.path + "/" + entry.path;
    return entry.type === "blob" && ["100644", "100755"].includes(entry.mode) &&
      (!enabled || enabled.includes(path)) && workflowRoot(path);
  });
  let total = 0;
  if (files.length > 128) throw new Error("Too many workflows");
  for (const { size } of files) {
    total += size;
    if (
      !Number.isSafeInteger(size) || size < 0 || size > 256 * 1024 ||
      total > 2 * 1024 * 1024
    ) {
      throw new Error("Workflow size limit exceeded");
    }
  }

  const sources = [];
  for (let offset = 0; offset < files.length; offset += 4) {
    const batch = await Promise.all(
      files.slice(offset, offset + 4).map(async (entry) => {
        const blob = await read("/git/blobs/" + sha(entry.sha));
        if (blob.encoding !== "base64" || typeof blob.content !== "string") {
          throw new Error("Missing workflow blob");
        }
        const bytes = Buffer.from(blob.content, "base64");
        if (bytes.length !== entry.size) {
          throw new Error("Incomplete workflow blob");
        }
        return {
          path: directory.path + "/" + entry.path,
          source: new TextDecoder("utf-8", { fatal: true }).decode(bytes),
        };
      }),
    );
    sources.push(...batch);
  }
  return sources;
}

// GitHub publishes a tag name, not a commit. Verify the published release
// and peel annotated tags using only the installation's read permission.
async function releaseCommit(read: Read, id: number, tag: string) {
  if (
    !positiveId(id) ||
    tag.split("/").some((part) => !part || part === "." || part === "..")
  ) {
    throw new Error("Invalid release");
  }
  const release = await read("/releases/" + id);
  if (
    release.id !== id || release.tag_name !== tag || release.draft !== false ||
    !release.published_at
  ) {
    throw new Error("Unpublished or changed release");
  }
  const ref = await read(
    "/git/ref/tags/" + tag.split("/").map(encodeURIComponent).join("/"),
  );
  if (ref.ref !== "refs/tags/" + tag) throw new Error("Unexpected release ref");
  let object = ref.object;
  for (let depth = 0; depth < 8 && object?.type === "tag"; depth++) {
    const annotation = await read("/git/tags/" + sha(object.sha));
    if (annotation.sha !== object.sha) throw new Error("Unexpected tag");
    object = annotation.object;
  }
  if (object?.type !== "commit") throw new Error("Expected a commit");
  return sha(object.sha);
}

export async function discover(
  repo: Repo,
  source: Source,
  enabled: string[] | null = null,
) {
  const { pullNumber, branch, forkRepositoryId } = source;
  if (
    forkRepositoryId !== undefined &&
    (!positiveId(forkRepositoryId) || forkRepositoryId === repo.repositoryId ||
      pullNumber === null)
  ) throw new Error("Invalid fork source");
  let baseSha = source.beforeSha;
  const release = source.releaseId;
  if (release !== undefined && (pullNumber !== null || baseSha !== null)) {
    throw new Error("Invalid release source");
  }
  let count: number | undefined;
  const token = await tokenFor(repo, {
    contents: "read",
    ...(pullNumber === null ? {} : { pull_requests: "read" }),
  });
  const read = (path: string) => api(token, "/repos/" + repo.fullName + path);
  try {
    let checkoutSha = release === undefined
      ? sha(source.headSha)
      : await releaseCommit(read, release, branch);
    if (pullNumber !== null) {
      const pr = await readPull(repo, token, source);
      if (!pr) throw new Error("Stale or untrusted PR");
      if (pr.mergeable !== true) throw new Error("PR test merge unavailable");
      checkoutSha = sha(pr.merge_commit_sha);
      baseSha = sha(pr.base.sha);
      if (forkRepositoryId !== undefined) {
        // GitHub may retain an older base SHA on the PR. Only authorize
        // workflows from the live target branch and a merge with that parent.
        const ref = await read(
          "/git/ref/heads/" +
            branch.split("/").map(encodeURIComponent).join("/"),
        );
        if (
          ref.ref !== "refs/heads/" + branch || ref.object?.type !== "commit"
        ) {
          throw new Error("Unexpected fork base ref");
        }
        baseSha = sha(ref.object.sha);
      }
      count = pr.changed_files;
    }
    const commit = await read("/git/commits/" + checkoutSha);
    if (
      commit.sha !== checkoutSha || (pullNumber !== null &&
        (commit.parents?.length !== 2 || commit.parents[0].sha !== baseSha ||
          commit.parents[1].sha !== source.headSha))
    ) throw new Error("Unexpected checkout revision");

    // External contributors can change the merge tree, never the definition
    // of what a fork is allowed to run. The first parent was verified above.
    const workflowCommit = forkRepositoryId === undefined
      ? commit
      : await read("/git/commits/" + sha(baseSha));
    if (forkRepositoryId !== undefined && workflowCommit.sha !== baseSha) {
      throw new Error("Unexpected fork workflow revision");
    }
    return {
      workflows: await workflows(read, workflowCommit.tree.sha, enabled),
      changedFiles: await changedFiles(read, source, baseSha, count),
      checkoutSha,
      baseSha,
    };
  } finally {
    await revokeToken(token);
  }
}

// A POST may have succeeded before its response or our DB write was lost.
async function existingCheck(read: Read, check: Check, appId: string) {
  const query = new URLSearchParams({
    app_id: appId,
    check_name: check.name,
    filter: "all",
    per_page: "100",
  });
  for (let page = 1; page <= 10; page++) {
    const result = await read(
      `/commits/${check.headSha}/check-runs?${query}&page=${page}`,
    );
    for (const run of result.check_runs) {
      if (
        String(run.app?.id) === appId &&
        run.external_id === check.jobId &&
        run.head_sha === check.headSha && positiveId(run.id)
      ) return run.id;
    }
    if (page * 100 >= result.total_count) return null;
  }
  throw new Error("Incomplete check history");
}

function dashboardLink(jobId: string) {
  const origin = Deno.env.get("GITHUB_DASHBOARD_URL");
  if (!origin) return undefined;
  const url = URL.parse(origin);
  if (
    !url || url.href !== url.origin + "/" ||
    (url.protocol !== "https:" &&
      !(url.protocol === "http:" &&
        ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname)))
  ) throw new Error("Invalid GITHUB_DASHBOARD_URL");
  url.searchParams.set("build", jobId);
  return url.href;
}

export async function publishCheck(repo: Repo, check: Check): Promise<number> {
  const head_sha = sha(check.headSha);
  const details_url = dashboardLink(check.jobId);
  if (check.checkId !== null && !positiveId(check.checkId)) {
    throw new Error("Invalid check ID");
  }
  const token = await tokenFor(repo, { checks: "write" });
  const path = "/repos/" + repo.fullName;
  try {
    const id = check.checkId ??
      await existingCheck((p) => api(token, path + p), check, repo.appId);
    const status = check.status === "queued"
      ? "queued"
      : check.status === "running"
      ? "in_progress"
      : "completed";
    const conclusion = check.status === "succeeded"
      ? "success"
      : check.status === "failed"
      ? "failure"
      : check.status;
    const result = await api(
      token,
      path + "/check-runs" + (id ? "/" + id : ""),
      id ? "PATCH" : "POST",
      {
        ...(id ? {} : { name: check.name, head_sha, external_id: check.jobId }),
        details_url,
        status,
        ...(check.status === "succeeded" && check.preview
          ? { output: previewOutput(check.preview) }
          : {}),
        ...(status === "completed" ? { conclusion } : {}),
      },
    );
    if (!positiveId(result?.id)) throw new Error("Missing check ID");
    return result.id;
  } finally {
    await revokeToken(token);
  }
}
