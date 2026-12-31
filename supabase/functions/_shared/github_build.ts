import { Buffer } from "node:buffer";
import { sign } from "node:crypto";
import { env, githubApp, positiveId } from "./github.ts";

export type Repo = {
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
};
export type Check = {
  name: string;
  headSha: string;
  jobId: string;
  checkId: number | null;
  status:
    | "queued"
    | "running"
    | "succeeded"
    | "failed"
    | "cancelled"
    | "timed_out"
    | "skipped";
};

function appJwt() {
  const now = Math.floor(Date.now() / 1000);
  const encode = (data: object) =>
    Buffer.from(JSON.stringify(data)).toString("base64url");
  const payload = encode({
    iat: now - 60,
    exp: now + 540,
    iss: githubApp().appId,
  });
  const data = encode({ alg: "RS256", typ: "JWT" }) + "." + payload;
  const key = env("GITHUB_APP_PRIVATE_KEY").replaceAll("\\n", "\n");
  return data + "." +
    sign("sha256", Buffer.from(data), key).toString("base64url");
}

async function api(token: string, path: string, method = "GET", body?: object) {
  const response = await fetch(githubApp().api + path, {
    method,
    redirect: "error",
    signal: AbortSignal.timeout(15000),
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
    throw new Error("GitHub API returned " + response.status);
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
    appJwt(),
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

// A queued push or retry may now point at an old commit. Fail closed for
// secrets while allowing ordinary secret-free CI to continue.
export async function isProtectedHead(
  repo: Repo,
  token: string,
  branch: string,
  headSha: string,
): Promise<boolean> {
  try {
    const current = await api(
      token,
      "/repos/" + repo.fullName + "/branches/" + encodeURIComponent(branch),
    );
    return current.protected === true && current.name === branch &&
      current.commit?.sha === headSha;
  } catch {
    return false;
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
  const directory = (await tree(root)).find((e) =>
    e.type === "tree" && e.path === "openci"
  );
  if (!directory) return [];
  // Same workflow layout as the Dart planner. Never follow symlinks.
  const files = (await tree(directory.sha, true)).filter((entry) =>
    (!enabled || enabled.includes("openci/" + entry.path)) &&
    entry.type === "blob" && ["100644", "100755"].includes(entry.mode) &&
    /^(?!(?:generated|lib|test|tool)\/)(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_.-]+\.dart$/
      .test(entry.path)
  );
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
          path: "openci/" + entry.path,
          source: new TextDecoder("utf-8", { fatal: true }).decode(bytes),
        };
      }),
    );
    sources.push(...batch);
  }
  return sources;
}

export async function discover(
  repo: Repo,
  source: Source,
  enabled: string[] | null = null,
) {
  const { pullNumber, branch, headBranch } = source;
  let checkoutSha = sha(source.headSha), baseSha = source.beforeSha;
  let count: number | undefined;
  const token = await tokenFor(repo, {
    contents: "read",
    ...(pullNumber === null ? {} : { pull_requests: "read" }),
  });
  const read = (path: string) => api(token, "/repos/" + repo.fullName + path);
  try {
    if (pullNumber !== null) {
      if (!positiveId(pullNumber)) throw new Error("Invalid PR number");
      const pr = await read("/pulls/" + pullNumber);
      if (
        pr.state !== "open" || pr.number !== pullNumber ||
        pr.head?.repo?.id !== repo.repositoryId ||
        pr.base?.repo?.id !== repo.repositoryId ||
        pr.head.sha !== source.headSha || branch !== pr.base.ref ||
        (headBranch && headBranch !== pr.head.ref)
      ) throw new Error("Stale or untrusted PR");
      if (pr.mergeable !== true) throw new Error("PR test merge unavailable");
      checkoutSha = sha(pr.merge_commit_sha);
      baseSha = sha(pr.base.sha);
      count = pr.changed_files;
    }
    const commit = await read("/git/commits/" + checkoutSha);
    if (
      commit.sha !== checkoutSha || (pullNumber !== null &&
        (commit.parents?.length !== 2 || commit.parents[0].sha !== baseSha ||
          commit.parents[1].sha !== source.headSha))
    ) throw new Error("Unexpected checkout revision");

    return {
      workflows: await workflows(read, commit.tree.sha, enabled),
      changedFiles: await changedFiles(read, source, baseSha, count),
      checkoutSha,
      baseSha,
    };
  } finally {
    await revokeToken(token);
  }
}

// A POST may have succeeded before its response or our DB write was lost.
async function existingCheck(read: Read, check: Check) {
  const query = new URLSearchParams({
    app_id: githubApp().appId,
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
        String(run.app?.id) === githubApp().appId &&
        run.external_id === check.jobId &&
        run.head_sha === check.headSha && positiveId(run.id)
      ) return run.id;
    }
    if (page * 100 >= result.total_count) return null;
  }
  throw new Error("Incomplete check history");
}

export async function publishCheck(repo: Repo, check: Check): Promise<number> {
  const head_sha = sha(check.headSha);
  if (check.checkId !== null && !positiveId(check.checkId)) {
    throw new Error("Invalid check ID");
  }
  const token = await tokenFor(repo, { checks: "write" });
  const path = "/repos/" + repo.fullName;
  try {
    const id = check.checkId ??
      await existingCheck((p) => api(token, path + p), check);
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
        status,
        ...(status === "completed" ? { conclusion } : {}),
      },
    );
    if (!positiveId(result?.id)) throw new Error("Missing check ID");
    return result.id;
  } finally {
    await revokeToken(token);
  }
}
