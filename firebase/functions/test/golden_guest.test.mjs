import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { gzipSync } from "node:zlib";

const run = promisify(execFile);
const guest = fileURLToPath(
  new URL("../../lib/functions/executor/golden_guest.py", import.meta.url),
);
const digest = (bytes) => createHash("sha256").update(bytes).digest("hex");

test("the bundled guest renders a full snapshot and returns only changed golden PNGs", async (t) => {
  const temp = await mkdtemp(join(tmpdir(), "openci-golden-guest-"));
  t.after(() => rm(temp, { recursive: true, force: true }));
  const root = join(temp, "checkout");
  await mkdir(root);
  const sample = Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/FFkAAAAASUVORK5CYII=",
    "base64",
  );
  const inputs = [
    ["ui/pubspec.yaml", Buffer.from("name: ui\n")],
    ["ui/assets/new.png", sample],
    ["ui/test/page/goldens/same.png", sample],
  ];
  const archive = gzipSync(
    JSON.stringify({
      version: 1,
      base: null,
      files: inputs.map(([path, data]) => ({
        path,
        data: data.toString("base64"),
        sha256: digest(data),
        executable: false,
      })),
    }),
  );
  await writeFile(join(temp, "source.gz"), archive);
  const restore = (sha) =>
    run("python3", [guest, "restore", root, join(temp, "source.gz"), sha, ""]);
  await assert.rejects(restore("0".repeat(64)), /Source checksum mismatch/);
  await restore(digest(archive));
  const flutter = [
    "#!/bin/sh",
    "set -eu",
    'if [ "$*" = "pub get" ]; then exit 0; fi',
    '[ "$*" = "test --no-pub --update-goldens" ]',
    "cp assets/new.png test/page/goldens/new.png",
    "cp assets/new.png test/page/non-golden.png",
  ].join("\n");
  await writeFile(join(temp, "flutter"), flutter, { mode: 0o755 });
  const render = async (result) => {
    const path = join(temp, result);
    await run("python3", [guest, "render", root, "ui", path], {
      env: { ...process.env, PATH: temp + ":" + process.env.PATH },
    });
    return JSON.parse(await readFile(path, "utf8"));
  };
  assert.deepEqual(await render("first.json"), {
    version: 1,
    files: [
      {
        path: "test/page/goldens/new.png",
        data: sample.toString("base64"),
        sha256: digest(sample),
      },
    ],
  });
  assert.deepEqual(await render("again.json"), { version: 1, files: [] });
});
