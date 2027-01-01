import { createHash } from "node:crypto";
import { renderSVG } from "uqr";
import { githubApp, positiveId } from "../_shared/github.ts";
import {
  GitHubError,
  mediaBranch,
  type QrRequest,
  withQrAccess,
} from "../_shared/github_build.ts";
import type { Qr, QrTarget } from "./qr_output.ts";
import type { Claim, Sql } from "./build.ts";

const hash = (s: string) => createHash("sha256").update(s).digest("hex");
const image = (url: string) => "qr/" + hash(url) + ".svg";

function sha(response: unknown) {
  const value = (response as { sha?: string })?.sha;
  if (typeof value !== "string" || !/^[a-f0-9]{40}$/.test(value)) {
    throw new Error("Invalid Git revision");
  }
  return value;
}

// Media stays in the same repository as the PR. Never force-push, edit a
// workflow branch, contact a QR service or fetch a guest-supplied link.
async function store(
  request: QrRequest,
  codes: Qr[],
  current: () => Promise<boolean>,
) {
  const ref = "heads/" + mediaBranch;
  const tip = await request("/git/ref/" + ref).catch((error) => {
    if (error instanceof GitHubError && error.status === 404) return null;
    throw error;
  }) as { ref: string; object: { type: string; sha: string } } | null;
  if (tip && (tip.ref !== "refs/" + ref || tip.object.type !== "commit")) {
    throw new Error("Invalid QR branch");
  }
  const parent = tip && sha(tip.object);
  const base = parent &&
    (await request("/git/commits/" + parent) as { tree: unknown }).tree;
  const tree = [...new Set(codes.map((code) => code.url))].map((url) => ({
    path: image(url),
    mode: "100644",
    type: "blob",
    content: renderSVG(url, { border: 4, ecc: "M" }),
  }));
  const next = sha(
    await request("/git/trees", "POST", {
      ...(parent ? { base_tree: sha(base) } : {}),
      tree,
    }),
  );
  if (parent && next === sha(base)) return parent;
  const commit = sha(
    await request("/git/commits", "POST", {
      message: "Store workflow QR code",
      tree: next,
      parents: parent ? [parent] : [],
    }),
  );
  if (!await current()) return;
  if (parent) {
    await request("/git/refs/" + ref, "PATCH", { sha: commit, force: false });
  } else {
    await request("/git/refs", "POST", { ref: "refs/" + ref, sha: commit });
  }
  return commit;
}

function inline(value: string) {
  const text = value.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, " ").trim();
  const fence = "\u0060".repeat(
    1 + Math.max(0, ...(text.match(/\x60+/g) ?? []).map((v) => v.length)),
  );
  return fence + " " + text + " " + fence;
}

function section(code: Qr, name: string, commit: string) {
  const { url, lang, width, height, version, buildNumber, expiresAt } = code;
  const ja = lang === "ja";
  const lines = [
    (ja ? "ワークフロー名" : "Workflow name") + ": " + inline(name),
  ];
  if (version) {
    lines.push((ja ? "バージョン" : "Version") + ": " + inline(version));
  }
  if (buildNumber) {
    lines.push(
      (ja ? "ビルド番号" : "Build number") + ": " + inline(buildNumber),
    );
  }
  if (expiresAt) {
    lines.push(
      (ja ? "有効期限" : "Expires at") + ": " +
        inline(expiresAt.replace("T", " ").replace(/(?:\.0+)?Z$/, " UTC")),
    );
  }
  return lines.join("  \n") + "\n\n<" + url.replaceAll("&", "&amp;") + ">\n\n" +
    '<img src="../blob/' + commit + "/" + image(url) +
    '?raw=true" alt="QR" width="' + width + '" height="' + height + '">';
}

type Comment = {
  user?: { type: string };
  performed_via_github_app?: { id: number };
  body?: string;
  id: number;
};

export async function publishQr(
  target: QrTarget,
  codes: Qr[],
  signal: AbortSignal,
  active: () => Promise<void>,
) {
  if (!codes.length) return;
  const { repo, source, path, runNumber, name } = target;
  const { appId, repositoryId, teamId } = repo;
  // Keep the Firebase executor's marker, including its root-relative path.
  const scope = hash(
    JSON.stringify([
      githubApp().web,
      appId,
      repositoryId,
      source.pullNumber,
      path.slice(path.indexOf("/") + 1),
    ]),
  );
  const team = hash(teamId);
  const marker = "<!-- openci-pr-qr:" + scope + ":";
  const footer = new RegExp(
    "\\n" + marker + "([a-f0-9]{64}):([1-9][0-9]*) -->$",
  );
  await active();
  await withQrAccess(repo, source, signal, async (request, current) => {
    const issue = "/issues/" + source.pullNumber + "/comments";
    let existing: number | undefined;
    for (let page = 1;; page++) {
      const comments = await request(
        issue + "?per_page=100&page=" + page,
      ) as Comment[];
      for (const comment of comments) {
        if (
          comment.user?.type !== "Bot" ||
          String(comment.performed_via_github_app?.id) !== appId ||
          !positiveId(comment.id)
        ) continue;
        const match = footer.exec(comment.body ?? "");
        if (!match) continue;
        if (match[1] === team && BigInt(match[2]) >= BigInt(runNumber)) return;
        existing = comment.id;
        break;
      }
      if (existing || comments.length < 100) break;
      if (page >= 100) throw new Error("Incomplete QR comment history");
    }
    const valid = async () => {
      await active();
      return current();
    };
    if (!await valid()) return;
    const commit = await store(request, codes, valid);
    if (!commit || !await valid()) return;
    const body = codes.map((qr) => section(qr, name, commit)).join("\n\n") +
      "\n\n" + marker + team + ":" + runNumber + " -->";
    if (existing) {
      await request("/issues/comments/" + existing, "PATCH", { body });
    } else await request(issue, "POST", { body });
  });
}

export async function postQr(
  sql: Sql,
  claim: Claim,
  target: QrTarget,
  codes: Qr[],
  abort: AbortSignal,
) {
  if (!codes.length) return;
  const { repo, source } = target;
  const signal = AbortSignal.any([abort, AbortSignal.timeout(90000)]);
  await sql.begin(async (tx) => {
    // Serialize writers to the one media branch, including concurrent jobs
    // for different PRs. Recheck the live delivery grant after waiting.
    await tx`set local lock_timeout='45s'`;
    await tx`select pg_advisory_xact_lock(hashtextextended(${
      "qr:" + repo.repositoryId
    },0))`;
    await publishQr(target, codes, signal, async () => {
      signal.throwIfAborted();
      const [allowed] = await tx`select 1 from private.build_requests r
        join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
        join private.github_builds b on b.job_id=j.id
        join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
        where r.run_id=${claim.run_id} and j.id=${claim.job_id} and j.team_id=${repo.teamId}
        and j.status='running' and j.cancel_requested_at is null
        and not r.recovering and r.deadline>clock_timestamp()
        and e.app_id=${repo.appId} and e.installation_id=${repo.installationId}
        and e.repository_id=${repo.repositoryId} and e.full_name=${repo.fullName}
        and j.pull_request_number=${source.pullNumber} and j.head_sha=${source.headSha}
        and not (e.source ? 'forkRepositoryId')
        and b.workflow_path=${target.path} and private.workflow_enabled(e,b.workflow_path,b.machine)`;
      if (!allowed) throw new Error("QR publishing grant expired");
    });
  });
}
