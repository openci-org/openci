import { deepStrictEqual, equal, ok, rejects } from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import type { Exec } from "../../functions/_shared/incus.ts";
import { publishQr } from "../../functions/build-worker/qr_comment.ts";
import {
  qrDir,
  qrTarget,
  readQr,
} from "../../functions/build-worker/qr_output.ts";

const host = "appdistribution.firebase.google.com";
const url = "https://" + host +
  "/testerapps/1:456:ios:abcd1234/releases/release-1";
const dir = qrDir + "/qr-1676298-abcdef/";
const app = {
  version: "1.2.3",
  buildNumber: "123",
  expiresAt: "2027-01-01T00:00:00.123456Z",
};

function guest(
  line = "ja\t120x120\t" + url + "\n",
  metadata: unknown = app,
  files = dir + "url\0" + dir + "metadata.json\0",
): Exec {
  return (argv, out, options) => {
    equal(options, undefined);
    equal(argv[0], "/usr/bin/find");
    const text = argv[1] === qrDir
      ? files
      : argv[1] === dir + "url"
      ? line
      : JSON.stringify(metadata);
    if (argv[1] !== qrDir) {
      ok(argv.includes("/usr/bin/head"));
      ok(argv.includes("-type") && argv.includes("f"));
    }
    const bytes = new TextEncoder().encode(text);
    out("stdout", bytes.slice(0, 3));
    out("stderr", new TextEncoder().encode("hidden"));
    out("stdout", bytes.slice(3));
    return Promise.resolve(0);
  };
}

Deno.test("QR grants require the exact App, team, installation, repository and workflow", () => {
  const key = "GENUINECI_PR_QR_TARGETS", saved = Deno.env.get(key);
  const repo = {
    appId: "77",
    teamId: crypto.randomUUID(),
    repositoryId: 7,
    installationId: 42,
    fullName: "org/app",
  };
  const source = {
    pullNumber: 3,
    branch: "main",
    headSha: "a".repeat(40),
    headBranch: "feature",
    beforeSha: null,
  };
  const path = "openci/ios.dart";
  try {
    Deno.env.set(
      key,
      JSON.stringify({ ["77:" + repo.teamId + ":42:7:" + path]: [host] }),
    );
    deepStrictEqual(qrTarget(repo, source, path, "iOS", 1)?.hosts, [host]);
    for (
      const change of [{ appId: "88" }, { teamId: crypto.randomUUID() }, {
        repositoryId: 1,
      }, { installationId: 2 }]
    ) {
      equal(
        qrTarget({ ...repo, ...change }, source, path, "iOS", 1),
        undefined,
      );
    }
    equal(qrTarget(repo, source, "genuineci/ios.dart", "iOS", 1), undefined);
    for (
      const change of [{ pullNumber: null }, { releaseId: 1 }, {
        forkRepositoryId: 8,
      }, { headBranch: "openci/pr-qr" }]
    ) {
      equal(
        qrTarget(repo, { ...source, ...change }, path, "iOS", 1),
        undefined,
      );
    }
  } finally {
    if (saved === undefined) Deno.env.delete(key);
    else Deno.env.set(key, saved);
  }
});

Deno.test("SDK QR records accept tester links, optional metadata and display sizes", async () => {
  deepStrictEqual(await readQr(guest(), [host], ["1:456:ios:abcd1234"]), [{
    url,
    lang: "ja",
    width: 120,
    height: 120,
    ...app,
  }]);
  const other = "https://qa.example.test/releases/1?x=1&y=2";
  deepStrictEqual(
    await readQr(guest("en\t1000x1\t" + other + "\n", null, dir + "url\0"), [
      "qa.example.test",
    ], []),
    [{ url: other, lang: "en", width: 1000, height: 1 }],
  );
  deepStrictEqual(await readQr(guest("", null, ""), [host], []), []);
});

Deno.test("Malformed, ambiguous, masked and off-host outputs cannot be published", async () => {
  for (
    const link of [
      "http://" + host + "/",
      url.replace(host, host + ".example.test"),
      url.replace(host, host + "@evil.test"),
      url.replace(host, "name@" + host),
      url.replace(host, host + ":443"),
      url.replace(host, host + "\\@bad"),
      url + "#secret",
      url + "?token=abc",
      url + ">@name",
      url + "\n@team",
      url + "x".repeat(2331),
      url.replace("testerapps", "redirect"),
    ]
  ) await rejects(readQr(guest("ja\t120x120\t" + link + "\n"), [host], []));
  for (
    const bad of [
      guest("xx\t180x180\t" + url + "\n"),
      guest("ja\t1x1001\t" + url + "\n"),
      guest(""),
      guest(undefined, null),
      guest(undefined, { version: "foo\n@user" }),
      guest(undefined, { buildNumber: "a".repeat(257) }),
      guest(undefined, { expiresAt: "2027-02-29T00:00:00.000Z" }),
      guest(undefined, app, dir + "../url\0"),
      guest(undefined, app, (dir + "url\0").repeat(17)),
    ]
  ) await rejects(readQr(bad, [host], []));
  await rejects(readQr(guest(), [host], ["1.2.3"]));
  await rejects(readQr(guest(), [host], ["release-1"]));
  await rejects(readQr(guest(), [host], ["abcd1234"]));
});

Deno.test("Publish one local SVG and edit only this App's PR comment while the head is current", async () => {
  const repo = {
    appId: "77",
    teamId: crypto.randomUUID(),
    repositoryId: 7,
    installationId: 42,
    fullName: "org/app",
  };
  const headSha = "a".repeat(40);
  const source = {
    pullNumber: 3,
    branch: "main",
    headSha,
    headBranch: "feature",
    beforeSha: null,
  };
  const target = {
    repo,
    source,
    path: "openci/ios.dart",
    name: "iOS",
    hosts: [host],
    runNumber: 1,
  };
  const settings = {
    GITHUB_APP_ID: "77",
    GITHUB_API_BASE_URL: "https://git.example.test/api/v3",
    GITHUB_APP_PRIVATE_KEY: generateKeyPairSync("rsa", { modulusLength: 2048 })
      .privateKey.export({ type: "pkcs1", format: "pem" }).toString(),
  };
  const original = globalThis.fetch;
  const saved = new Map(Object.keys(settings).map((k) => [k, Deno.env.get(k)]));
  for (const [k, v] of Object.entries(settings)) Deno.env.set(k, v);
  const codes = await readQr(guest(), [host], []);
  const post = () =>
    publishQr(
      target,
      codes,
      new AbortController().signal,
      () => Promise.resolve(),
    );
  let issued = 0,
    revoked = 0,
    commit = "",
    body = "",
    published = 0,
    head = headSha;
  const tree = "b".repeat(40), sha = "c".repeat(40);
  let stale = false, fail = false;
  globalThis.fetch = (input, init) => {
    const url = new URL(String(input));
    equal(url.host, "git.example.test");
    equal(init?.redirect, "error");
    const data = init?.body && JSON.parse(init.body as string);
    const json = (d: unknown) => Promise.resolve(Response.json(d));
    const path = url.pathname.replace(/^\/api\/v3/, "");
    if (path === "/app/installations/42/access_tokens") {
      issued++;
      deepStrictEqual(data, {
        repository_ids: [7],
        permissions: { contents: "write", pull_requests: "write" },
      });
      return json({ token: "for-qr" });
    }
    equal(new Headers(init?.headers).get("authorization"), "Bearer for-qr");
    if (path === "/installation/token") {
      revoked++;
      return Promise.resolve(new Response(null, { status: 204 }));
    }
    ok(path.startsWith("/repos/org/app/"));
    switch (path.slice("/repos/org/app".length)) {
      case "/pulls/3":
        return json({
          state: "open",
          number: 3,
          head: { repo: { id: 7 }, ref: "feature", sha: head },
          base: { repo: { id: 7 }, ref: "main" },
        });
      case "/git/ref/heads/openci/pr-qr":
        return commit
          ? json({
            ref: "refs/heads/openci/pr-qr",
            object: { type: "commit", sha: commit },
          })
          : Promise.resolve(new Response(null, { status: 404 }));
      case "/git/commits/" + sha:
        return json({ tree: { sha: tree } });
      case "/git/trees":
        equal(data.tree.length, 1);
        ok(data.tree[0].content.startsWith("<svg "));
        ok(/^qr\/[a-f0-9]{64}\.svg$/.test(data.tree[0].path));
        equal(data.base_tree, commit ? tree : undefined);
        if (stale) head = "d".repeat(40);
        if (fail) return Promise.resolve(new Response(null, { status: 403 }));
        return json({ sha: tree });
      case "/git/commits":
        deepStrictEqual(data.parents, []);
        return json({ sha });
      case "/git/refs":
        equal(data.ref, "refs/heads/openci/pr-qr");
        commit = data.sha;
        return json({});
      case "/issues/3/comments":
        if (init?.method === "GET") {
          return json(
            body
              ? [66, 77].map((id) => ({
                id,
                user: { type: "Bot" },
                performed_via_github_app: { id },
                body,
              }))
              : [],
          );
        }
        equal(init?.method, "POST");
        equal(body, "");
        published++;
        body = data.body;
        return json({});
      case "/issues/comments/77":
        equal(init?.method, "PATCH");
        published++;
        body = data.body;
        return json({});
      default:
        throw new Error("unexpected request " + path);
    }
  };
  try {
    await rejects(
      publishQr(
        { ...target, source: { ...source, forkRepositoryId: 888 } },
        codes,
        new AbortController().signal,
        () => Promise.resolve(),
      ),
    );
    equal(issued, 0);
    await post();
    equal(published, 1);
    equal(commit, sha);
    ok(body.includes(url));
    ok(body.includes("バージョン"));
    ok(body.includes("1.2.3"));
    ok(body.includes("../blob/" + sha + "/qr/"));
    ok(body.includes('width="120"'));
    target.runNumber = 3;
    await post();
    target.runNumber = 2;
    await post();
    equal(published, 2);
    target.runNumber = 4;
    fail = true;
    await rejects(post(), /403/);
    fail = false;
    stale = true;
    await post();
    equal(published, 2);
    equal(issued, revoked);
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of saved) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
  }
});
