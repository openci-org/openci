import { deepStrictEqual, equal, rejects, throws } from "node:assert/strict";
import {
  previewDir,
  previewOutput,
  previewTarget,
  readPreview,
} from "../../functions/_shared/hosting_preview.ts";
import type { Exec } from "../../functions/_shared/incus.ts";

const target = { site: "dashboard-openci", pull: 42 };
const url = "https://dashboard-openci--openci-pr-42-xy34z.web.app";
const expiresAt = "2027-01-08T01:00:00.123456Z";

Deno.test("Only same-repository OpenCI Hosting PRs collect a preview", () => {
  const dashboard = "openci/apps/dashboard/web/hosting.dart";
  const website = "openci/apps/website/website_cicd.dart";
  const repo = "openci-org/openci";
  const source = { pullNumber: 42 };
  deepStrictEqual(previewTarget("github.com", repo, dashboard, source), target);
  deepStrictEqual(
    previewTarget(
      "github.com",
      repo,
      "genuineci/apps/dashboard/web/hosting.dart",
      source,
    ),
    target,
  );
  equal(
    previewTarget(
      "github.com",
      repo,
      "other/apps/dashboard/web/hosting.dart",
      source,
    ),
    undefined,
  );
  deepStrictEqual(previewTarget("github.com", repo, website, source), {
    site: "openci-b1b91",
    pull: 42,
  });
  equal(
    previewTarget("github.com", repo, dashboard, {
      ...source,
      forkRepositoryId: 11,
    }),
    undefined,
  );
  equal(
    previewTarget("github.com", repo, dashboard, { pullNumber: null }),
    undefined,
  );
  equal(previewTarget("github.com", repo, "openci/ci.dart", source), undefined);
  equal(previewTarget("github.com", "org/other", website, source), undefined);
  equal(previewTarget("github.test", repo, website, source), undefined);
});

function sdk(
  link = url,
  expiry = expiresAt,
  dirs = "qr-123-ABcd12\n",
): Exec {
  return (argv, out) => {
    deepStrictEqual(argv.slice(0, 2), ["/usr/bin/timeout", "5"]);
    let record = dirs;
    if (argv[2] !== "/usr/bin/find") {
      equal(argv[2], "/usr/bin/dd");
      equal(argv[4], "iflag=nofollow,nonblock");
      const prefix = "if=" + previewDir + "/qr-123-ABcd12/";
      if (argv[3] === prefix + "url") record = `ja\t180x180\t${link}\n`;
      else {
        equal(argv[3], prefix + "metadata.json");
        record = JSON.stringify({
          expiresAt: expiry,
          ignored: "do not publish",
        });
      }
    }
    out("stderr", new TextEncoder().encode("private diagnostic"));
    const bytes = new TextEncoder().encode(record);
    out("stdout", bytes.slice(0, 3));
    out("stdout", bytes.slice(3));
    return Promise.resolve(0);
  };
}

Deno.test("Uses the final Hosting channel timestamp from postQrCode", async () => {
  const preview = await readPreview(sdk(), target);
  deepStrictEqual(preview, { url, expiresAt });
  deepStrictEqual(previewOutput(preview), {
    title: "Firebase Hosting preview",
    summary: `<${url}>\n\nExpires at 2027-01-08 01:00:00.123456 UTC`,
  });
});

Deno.test("Rejects wrong channels, arbitrary Markdown, bad expiry and malformed guest records", async () => {
  for (
    const link of [
      url.replace("42", "43"),
      url.replace("dashboard-openci", "other"),
      url.replace("xy34z", "x--openci-pr-42-abc"),
      url + ".evil.test",
      url + "/?secret=1",
      url + ">\n@user",
    ]
  ) await rejects(readPreview(sdk(link), target));
  for (
    const expiry of ["", "2027-02-29T00:00:00.000Z", expiresAt + "\n@user"]
  ) {
    await rejects(readPreview(sdk(url, expiry), target));
  }
  for (
    const dirs of ["", "qr-12-ab\nqr-13-cd\n", "qr-12-../x\n", "x".repeat(2049)]
  ) {
    await rejects(readPreview(sdk(url, expiresAt, dirs), target));
  }
  await rejects(readPreview(() => Promise.resolve(1), target));
  throws(() => previewOutput({ url: "https://example.com", expiresAt }));
});
