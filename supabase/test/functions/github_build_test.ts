import { deepStrictEqual, equal, rejects } from "node:assert/strict";
import { Buffer } from "node:buffer";
import { generateKeyPairSync, verify } from "node:crypto";
import {
  checkoutToken,
  currentPreview,
  currentPush,
  discover,
  publishCheck,
  revokeToken,
} from "../../functions/_shared/github_build.ts";

const repo = {
  appId: "77",
  teamId: crypto.randomUUID(),
  fullName: "org/app",
  repositoryId: 7,
  installationId: 42,
};
const headSha = "a".repeat(40), base = "b".repeat(40), merge = "c".repeat(40);
const root = "d".repeat(40), directory = "e".repeat(40), file = "f".repeat(40);
const pull = {
  headSha,
  branch: "main",
  headBranch: "ci",
  pullNumber: 5,
  beforeSha: null,
};
const push = { headSha, branch: "main", pullNumber: null, beforeSha: base };
const check = {
  headSha,
  name: "ci: dart",
  jobId: crypto.randomUUID(),
  checkId: null,
};

Deno.test("GitHub build requests use pinned revisions and separate installation tokens", async (t) => {
  const { publicKey, privateKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
  });
  const settings = {
    GITHUB_APP_PRIVATE_KEY: privateKey.export({ type: "pkcs1", format: "pem" })
      .toString().replaceAll("\n", "\\n"),
    GITHUB_API_BASE_URL: "https://github.example.test/api/v3",
    GITHUB_DASHBOARD_URL: "https://dashboard.example.test",
    GITHUB_APP_ID: "77",
    PLANNER_URL: "http://planner.test/plan",
  };
  const saved = new Map(Object.keys(settings).map((k) => [k, Deno.env.get(k)]));
  for (const [k, v] of Object.entries(settings)) Deno.env.set(k, v);
  const original = globalThis.fetch;
  const pr = {
    number: 5,
    state: "open",
    mergeable: true,
    merge_commit_sha: merge,
    changed_files: 1,
    head: { repo: { id: 7 }, sha: headSha, ref: "ci" },
    base: { repo: { id: 7, private: false }, sha: base, ref: "main" },
  };
  const parents = [{ sha: base }, { sha: headSha }];
  const source = 'print("CI");';
  const blob = {
    type: "blob",
    mode: "100644",
    path: "supabase/ci.dart",
    size: source.length,
    sha: file,
  };
  const routes = new Map<string, unknown>([
    ["/pulls/5", pr],
    ["/git/commits/" + merge, { sha: merge, parents, tree: { sha: root } }],
    ["/git/commits/" + headSha, { sha: headSha, tree: { sha: root } }],
    ["/git/trees/" + root, {
      truncated: false,
      tree: [{ path: "openci", type: "tree", sha: directory }],
    }],
    ["/git/trees/" + directory + "?recursive=1", {
      truncated: false,
      tree: [blob, { ...blob, path: "test/ci.dart" }, {
        ...blob,
        path: "alias.dart",
        mode: "120000",
      }, { ...blob, path: "../bad.dart" }],
    }],
    ["/git/blobs/" + file, { encoding: "base64", content: btoa(source) }],
  ]);
  const compare = `/compare/${base}...${headSha}?per_page=1`;
  const diff = {
    base_commit: { sha: base },
    merge_base_commit: { sha: base },
    status: "ahead",
    files: [{ filename: "new", previous_filename: "old", status: "renamed" }],
  };
  routes.set(compare, diff);
  const writes: unknown[] = [];
  const path = "openci/" + blob.path;
  let plans: { path: string; skipped: boolean }[] = [];
  let planned = 0;
  let permissions: unknown;
  let issued = 0, revoked = 0;
  let runs: object[] = [];
  globalThis.fetch = (input, init) => {
    const url = new URL(String(input));
    equal(init?.redirect, "error");
    const auth = new Headers(init?.headers).get("authorization")!;
    const body = init?.body && JSON.parse(init.body as string);
    const json = (data: unknown) => Promise.resolve(Response.json(data));
    if (url.href === settings.PLANNER_URL) {
      planned++;
      equal(auth, null);
      deepStrictEqual(body, {
        event: "push",
        branch: "main",
        changedFiles: ["new", "old"],
        workflows: [{ path: "openci/" + blob.path, source }],
      });
      return json({ workflows: plans });
    }
    equal(url.origin, "https://github.example.test");
    if (url.pathname === "/api/v3/app/installations/42/access_tokens") {
      equal(init?.method, "POST");
      const [header, data, sig] = auth.slice("Bearer ".length).split(".");
      equal(
        verify(
          "sha256",
          Buffer.from(header + "." + data),
          publicKey,
          Buffer.from(sig, "base64url"),
        ),
        true,
      );
      equal(JSON.parse(Buffer.from(data, "base64url").toString()).iss, "77");
      deepStrictEqual(body, { repository_ids: [7], permissions });
      return json({ token: "token-" + ++issued });
    }
    equal(auth, "Bearer token-" + issued);
    if (url.pathname === "/api/v3/installation/token") {
      equal(init?.method, "DELETE");
      revoked++;
      return Promise.resolve(new Response(null, { status: 204 }));
    }
    const repository = "/api/v3/repos/org/app";
    equal(url.pathname.startsWith(repository + "/"), true);
    const path = url.pathname.slice(repository.length);
    if (path === "/commits/" + headSha + "/check-runs") {
      equal(url.searchParams.get("filter"), "all");
      equal(url.searchParams.get("app_id"), "77");
      equal(url.searchParams.get("check_name"), check.name);
      return json({ total_count: runs.length, check_runs: runs });
    }
    if (path.startsWith("/check-runs")) {
      writes.push([init?.method, path, body]);
      return json({ id: 88 });
    }
    const key = path + url.search;
    if (!routes.has(key)) throw Error("Unexpected GitHub request " + key);
    return json(routes.get(key));
  };
  try {
    await t.step("checkout can only read this repository", async () => {
      permissions = { contents: "read" };
      const token = await checkoutToken(repo);
      equal(token, "token-1");
      routes.set("/git/ref/heads/main", {
        ref: "refs/heads/main",
        object: { type: "commit", sha: headSha },
      });
      equal(await currentPush(repo, token, push, path), true);
      equal(await currentPush(repo, token, pull, path), false);
      equal(planned, 0);
      await revokeToken(token);
      await rejects(
        checkoutToken({ ...repo, fullName: "org/../other" }),
        /repository/,
      );
    });
    await t.step(
      "a pending live deployment survives only unrelated descendant pushes",
      async () => {
        const token = await checkoutToken(repo);
        const pending = { ...push, headSha: base };
        const allowed = () => currentPush(repo, token, pending, path);
        plans = [{ path, skipped: true }];
        equal(await allowed(), true);
        plans = [{ path, skipped: false }];
        equal(await allowed(), false);
        plans = [{ path: "openci/other.dart", skipped: true }];
        equal(await allowed(), false);
        plans = [];
        equal(await allowed(), false);
        plans = [{ path, skipped: true }];
        for (
          const changed of [
            { status: "diverged" },
            { merge_base_commit: { sha: merge } },
            { files: [{ filename: path }] },
            { files: [{ filename: "moved", previous_filename: path }] },
            { files: Array(300).fill({ filename: "truncated" }) },
          ]
        ) {
          routes.set(compare, { ...diff, ...changed });
          equal(await allowed(), false);
        }
        equal(planned, 4);
        routes.set(compare, diff);
        await revokeToken(token);
      },
    );
    await t.step(
      "only the open same-repository head can refresh its preview",
      async () => {
        permissions = { pull_requests: "read" };
        equal(await currentPreview(repo, pull), true);
        equal(await currentPreview(repo, { ...pull, headSha: base }), false);
        equal(await currentPreview(repo, { ...pull, branch: "other" }), false);
        pr.state = "closed";
        equal(await currentPreview(repo, pull), false);
        pr.state = "open";
        pr.head.repo.id = 44;
        equal(await currentPreview(repo, pull), false);
        equal(
          await currentPreview(repo, { ...pull, forkRepositoryId: 44 }),
          false,
        );
        pr.head.repo.id = repo.repositoryId;
        equal(issued, revoked);
      },
    );
    await t.step(
      "published releases peel the exact tag instead of the target branch",
      async () => {
        permissions = { contents: "read" };
        const release = {
          ...push,
          branch: "v1.2.3",
          headSha: "",
          beforeSha: null,
          releaseId: 81,
        };
        const info = {
          id: 81,
          tag_name: release.branch,
          published_at: "2026-10-01",
          draft: false,
          target_commitish: "develop",
        };
        const ref = {
          ref: "refs/tags/v1.2.3",
          object: { type: "tag", sha: base },
        };
        routes.set("/releases/81", info);
        routes.set("/git/ref/tags/v1.2.3", ref);
        routes.set("/git/tags/" + base, {
          sha: base,
          object: { type: "commit", sha: headSha },
        });
        deepStrictEqual(await discover(repo, release), {
          checkoutSha: headSha,
          baseSha: null,
          changedFiles: null,
          workflows: [{ path: "openci/supabase/ci.dart", source }],
        });
        ref.object = { type: "commit", sha: headSha };
        equal((await discover(repo, release)).checkoutSha, headSha);
        ref.object.type = "tree";
        await rejects(discover(repo, release), /Expected a commit/);
        info.draft = true;
        await rejects(discover(repo, release), /Unpublished/);
        await rejects(
          discover(repo, { ...release, branch: "../main" }),
          /Invalid release/,
        );
      },
    );
    await t.step(
      "PR workflow blobs come from the verified test merge",
      async () => {
        permissions = { contents: "read", pull_requests: "read" };
        deepStrictEqual(await discover(repo, pull), {
          checkoutSha: merge,
          baseSha: base,
          changedFiles: ["new", "old"],
          workflows: [{ path: "openci/supabase/ci.dart", source }],
        });
        await rejects(discover(repo, { ...pull, branch: "other" }), /Stale/);
        await rejects(discover(repo, { ...pull, headSha: base }), /Stale/);
        pr.changed_files = 2;
        equal((await discover(repo, pull)).changedFiles, null);
        pr.changed_files = 1;
        pr.head.repo.id = 44;
        await rejects(discover(repo, pull), /untrusted/);
        const fork = { ...pull, forkRepositoryId: 44 };
        pr.base.repo.private = true;
        await rejects(discover(repo, fork), /untrusted/);
        pr.base.repo.private = false;
        await rejects(
          discover(repo, { ...fork, forkRepositoryId: 45 }),
          /untrusted/,
        );
        await rejects(
          discover(repo, { ...push, forkRepositoryId: 44 }),
          /Invalid fork/,
        );
        await rejects(
          discover(repo, { ...fork, forkRepositoryId: 7 }),
          /Invalid fork/,
        );
        // The merge has a different workflow tree. A fork must never read it.
        const trusted = "1".repeat(40);
        const ref = {
          ref: "refs/heads/main",
          object: { type: "commit", sha: trusted },
        };
        routes.set("/git/ref/heads/main", ref);
        await rejects(discover(repo, fork), /checkout revision/);
        ref.object.sha = base;
        pr.base.sha = trusted;
        routes.set("/git/commits/" + base, {
          sha: base,
          tree: { sha: trusted },
        });
        routes.set("/git/trees/" + trusted, routes.get("/git/trees/" + root));
        const mergedTree = routes.get("/git/trees/" + root);
        routes.delete("/git/trees/" + root);
        deepStrictEqual(await discover(repo, fork), {
          checkoutSha: merge,
          baseSha: base,
          changedFiles: ["new", "old"],
          workflows: [{ path: "openci/supabase/ci.dart", source }],
        });
        routes.set("/git/commits/" + base, {
          sha: headSha,
          tree: { sha: trusted },
        });
        await rejects(discover(repo, fork), /workflow revision/);
        routes.set("/git/trees/" + root, mergedTree);
        pr.base.sha = base;
        pr.head.repo.id = 7;
        parents.reverse();
        await rejects(discover(repo, pull), /checkout revision/);
        parents.reverse();
        pr.mergeable = false;
        await rejects(discover(repo, pull), /test merge/);
      },
    );
    await t.step(
      "push uses a pinned SHA and cannot skip workflows based on incomplete diffs",
      async () => {
        permissions = { contents: "read" };
        const result = await discover(repo, push);
        routes.delete("/git/blobs/" + file);
        deepStrictEqual(
          (await discover(repo, push, ["openci/other.dart"])).workflows,
          [],
        );
        routes.set("/git/blobs/" + file, {
          encoding: "base64",
          content: btoa(source),
        });
        equal(result.checkoutSha, headSha);
        deepStrictEqual(result.changedFiles, ["new", "old"]);
        routes.set(compare, {
          ...diff,
          files: Array.from(
            { length: 300 },
            (_, i) => ({ filename: "file" + i }),
          ),
        });
        equal((await discover(repo, push)).changedFiles, null);
        routes.set(compare, { ...diff, status: "diverged" });
        equal((await discover(repo, push)).changedFiles, null);
        equal(
          (await discover(repo, { ...push, beforeSha: null })).changedFiles,
          null,
        );
        routes.set("/git/trees/" + root, { truncated: true, tree: [] });
        await rejects(discover(repo, push), /Incomplete/);
      },
    );
    await t.step(
      "genuineci takes precedence before filtering or approval",
      async () => {
        const primary = { path: "genuineci", type: "tree", sha: directory };
        const legacy = { path: "openci", type: "tree", sha: "1".repeat(40) };
        const tree = (entries: unknown[]) =>
          routes.set("/git/trees/" + root, { truncated: false, tree: entries });
        const preferred = "genuineci/" + blob.path;
        for (const entries of [[legacy, primary], [primary]]) {
          tree(entries);
          deepStrictEqual((await discover(repo, push)).workflows, [
            { path: preferred, source },
          ]);
          deepStrictEqual((await discover(repo, push, [path])).workflows, []);
        }
        tree([legacy, primary]);
        routes.set("/git/trees/" + directory + "?recursive=1", {
          truncated: false,
          tree: [],
        });
        deepStrictEqual((await discover(repo, push)).workflows, []);
        tree([]);
        deepStrictEqual((await discover(repo, push)).workflows, []);
      },
    );
    await t.step(
      "Checks reuse the job's external ID after a lost response",
      async () => {
        permissions = { checks: "write" };
        const details_url =
          `https://dashboard.example.test/?build=${check.jobId}`;
        const previous = {
          app: { id: 77 },
          head_sha: headSha,
          id: 88,
          external_id: check.jobId,
        };
        runs = [{ ...previous, app: { id: 78 } }, {
          ...previous,
          external_id: "other",
        }];
        equal(await publishCheck(repo, { ...check, status: "queued" }), 88);
        deepStrictEqual(writes.pop(), ["POST", "/check-runs", {
          name: check.name,
          head_sha: headSha,
          external_id: check.jobId,
          details_url,
          status: "queued",
        }]);
        runs.push(previous);
        equal(await publishCheck(repo, { ...check, status: "running" }), 88);
        deepStrictEqual(writes.pop(), ["PATCH", "/check-runs/88", {
          details_url,
          status: "in_progress",
        }]);
        const results = {
          succeeded: "success",
          failed: "failure",
          cancelled: "cancelled",
          timed_out: "timed_out",
          skipped: "skipped",
        };
        for (const status of Object.keys(results) as (keyof typeof results)[]) {
          await publishCheck(repo, { ...check, status, checkId: 88 });
          deepStrictEqual(writes.pop(), ["PATCH", "/check-runs/88", {
            details_url,
            status: "completed",
            conclusion: results[status],
          }]);
        }
      },
    );
    await t.step(
      "Delivery-only App signs its own JWT and recovers only its own Checks",
      async () => {
        const running = { ...check, status: "running" } as const;
        const binding = "GITHUB_MIGRATION_APP";
        const key = "GITHUB_MIGRATION_APP_PRIVATE_KEY";
        const originalScope = Deno.env.get(binding);
        const originalKey = Deno.env.get(key);
        try {
          permissions = { checks: "write" };
          Deno.env.set(binding, "78:9:73:" + repo.teamId);
          // The primary retains unrelated repos with its original key.
          await publishCheck(repo, running);
          writes.pop();
          Deno.env.set("GITHUB_APP_ID", "78");
          Deno.env.set("GITHUB_APP_PRIVATE_KEY", "unused-primary-key");
          Deno.env.set(binding, "77:42:7:" + repo.teamId);
          Deno.env.set(key, settings.GITHUB_APP_PRIVATE_KEY);
          for (
            const change of [
              { teamId: crypto.randomUUID() },
              { repositoryId: 6 },
              { installationId: 41 },
              { appId: "78" },
              { appId: "79" },
            ]
          ) {
            await rejects(
              checkoutToken({ ...repo, ...change }),
              /scope mismatch/,
            );
          }
          await publishCheck(repo, running);
          deepStrictEqual(writes.pop(), ["PATCH", "/check-runs/88", {
            details_url: `https://dashboard.example.test/?build=${check.jobId}`,
            status: "in_progress",
          }]);
          Deno.env.set(binding, "78:42:7:" + repo.teamId);
          await rejects(checkoutToken(repo), /migration scope/);
          Deno.env.set(binding, "77:42:7");
          await rejects(checkoutToken(repo), /migration scope/);
        } finally {
          Deno.env.set("GITHUB_APP_ID", settings.GITHUB_APP_ID);
          Deno.env.set(
            "GITHUB_APP_PRIVATE_KEY",
            settings.GITHUB_APP_PRIVATE_KEY,
          );
          if (originalScope === undefined) Deno.env.delete(binding);
          else Deno.env.set(binding, originalScope);
          if (originalKey === undefined) Deno.env.delete(key);
          else Deno.env.set(key, originalKey);
        }
      },
    );
    await t.step(
      "Only successful Checks link the preview alongside the Dashboard",
      async () => {
        permissions = { checks: "write" };
        const preview = {
          url: "https://dashboard-openci--openci-pr-5-abc123.web.app",
          expiresAt: "2027-01-07T16:07:45.000Z",
        };
        for (const status of ["succeeded", "cancelled", "failed"] as const) {
          await publishCheck(repo, { ...check, status, checkId: 88, preview });
          deepStrictEqual(writes.pop(), ["PATCH", "/check-runs/88", {
            details_url: `https://dashboard.example.test/?build=${check.jobId}`,
            status: "completed",
            conclusion: status === "succeeded"
              ? "success"
              : status === "failed"
              ? "failure"
              : "cancelled",
            ...(status === "succeeded"
              ? {
                output: {
                  title: "Firebase Hosting preview",
                  summary:
                    `<${preview.url}>\n\nExpires at 2027-01-07 16:07:45 UTC`,
                },
              }
              : {}),
          }]);
        }
      },
    );
    await t.step("Check links require a trusted Dashboard origin", async () => {
      permissions = { checks: "write" };
      const running = { ...check, checkId: 88, status: "running" } as const;
      Deno.env.delete("GITHUB_DASHBOARD_URL");
      await publishCheck(repo, running);
      deepStrictEqual(writes.pop(), ["PATCH", "/check-runs/88", {
        status: "in_progress",
      }]);
      Deno.env.set("GITHUB_DASHBOARD_URL", "http://localhost:8080/");
      await publishCheck(repo, running);
      deepStrictEqual(writes.pop(), ["PATCH", "/check-runs/88", {
        details_url: `http://localhost:8080/?build=${check.jobId}`,
        status: "in_progress",
      }]);
      for (
        const origin of [
          "http://dashboard.example.test",
          "https://user:pass@dashboard.example.test",
          "https://dashboard.example.test/?token=private",
          "https://dashboard.example.test/path",
          "not a URL",
        ]
      ) {
        Deno.env.set("GITHUB_DASHBOARD_URL", origin);
        await rejects(publishCheck(repo, running), /GITHUB_DASHBOARD_URL/);
      }
      equal(writes.length, 0);
    });
    equal(issued, revoked);
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
  }
});
