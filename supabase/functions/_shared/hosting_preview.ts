import type { Exec } from "./incus.ts";
import { workflowRoot } from "./workflow_path.ts";

export type Preview = { url: string; expiresAt: string };
export type PreviewTarget = { site: string; pull: number };
export const previewDir = "/tmp/genuineci-preview";

// Only OpenCI's two Hosting workflows emit this particular SDK record.
const sites = new Map([
  ["apps/dashboard/web/hosting.dart", "dashboard-openci"],
  ["apps/website/website_cicd.dart", "openci-b1b91"],
]);

export function previewTarget(
  host: string,
  repo: string,
  path: string,
  source: { pullNumber: number | null; forkRepositoryId?: number },
): PreviewTarget | undefined {
  const root = workflowRoot(path);
  const site = root && sites.get(path.slice(root.length + 1));
  if (
    host !== "github.com" || repo !== "openci-org/openci" || !site ||
    source.forkRepositoryId !== undefined || !source.pullNumber
  ) return;
  return { site, pull: source.pullNumber };
}

// A VM cannot choose arbitrary Markdown or destinations for a GitHub Check.
// Preserve the absolute UTC expiry returned by Hosting, including microseconds.
function valid({ url, expiresAt }: Preview) {
  return typeof url === "string" && typeof expiresAt === "string" &&
    /^https:\/\/[a-z0-9]+(?:-[a-z0-9]+)*--openci-pr-[1-9]\d*-[a-z0-9]{1,32}\.web\.app\/?$/
      .test(url) &&
    /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(?:\d{3})?Z$/.test(expiresAt) &&
    Number.isFinite(Date.parse(expiresAt)) &&
    new Date(expiresAt).toISOString() ===
      expiresAt.replace(/(\.\d{3})\d{3}Z$/, "$1Z");
}

export function previewOutput(preview: Preview) {
  if (!valid(preview)) throw new Error("Invalid Hosting preview");
  return {
    title: "Firebase Hosting preview",
    summary: `<${preview.url}>\n\nExpires at ${
      preview.expiresAt.replace("T", " ").replace(/(?:\.0+)?Z$/, " UTC")
    }`,
  };
}

// Read postQrCode's atomically published record as the same unprivileged
// guest user. Never forward arbitrary files or failed reads to the build log.
export async function readPreview(
  exec: Exec,
  target: PreviewTarget,
): Promise<Preview> {
  async function capture(argv: string[]) {
    let result = "";
    const decoder = new TextDecoder("utf-8", { fatal: true });
    const code = await exec(
      ["/usr/bin/timeout", "5", ...argv],
      (stream, bytes) => {
        if (stream !== "stdout") return;
        if (result.length + bytes.length > 2048) {
          throw new Error(
            "Preview too large",
          );
        }
        result += decoder.decode(bytes, { stream: true });
      },
    );
    if (code !== 0) throw new Error("Cannot read preview");
    return result + decoder.decode();
  }
  const dir = await capture([
    "/usr/bin/find",
    previewDir,
    "-maxdepth",
    "1",
    "-type",
    "d",
    "-name",
    "qr-*",
    "-printf",
    "%f\n",
  ]);
  if (!/^qr-\d+-[A-Za-z0-9_-]+\n$/.test(dir)) {
    throw new Error("Expected one preview");
  }
  const read = (name: string) =>
    capture([
      "/usr/bin/dd",
      "if=" + previewDir + "/" + dir.trim() + "/" + name,
      "iflag=nofollow,nonblock",
      "bs=2049",
      "count=1",
      "status=none",
    ]);
  const line = await read("url");
  const url = /^(?:ja|en)\t\d{1,4}x\d{1,4}\t([^\t\n]+)\n$/.exec(line)?.[1];
  const expiresAt: unknown = JSON.parse(await read("metadata.json"))?.expiresAt;
  if (
    !url || typeof expiresAt !== "string" || !valid({ url, expiresAt }) ||
    !url.startsWith(`https://${target.site}--openci-pr-${target.pull}-`)
  ) throw new Error("Wrong preview channel or expiry");
  return { url, expiresAt };
}
