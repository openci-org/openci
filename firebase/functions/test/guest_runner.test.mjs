import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { bootGuest } from "../../lib/functions/executor/guest_boot.js";
import { shellQuote } from "../../lib/functions/executor/model.js";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

const runner = fileURLToPath(
  new URL("../../lib/functions/executor/guest_runner.py", import.meta.url),
);
const sha = "a".repeat(40);
const checkoutToken = "guest-checkout-credential";
const logToken = "1".repeat(64);
const controlToken = "2".repeat(64);
const commentToken = "3".repeat(64);

for (const checkoutFails of [false, true]) {
  test(
    "packaged runner streams masked, retryable output, checkout failure = " + checkoutFails,
    { timeout: 20000 },
    async (t) => {
      const events = [];
      const received = new Map();
      let firstBatch;
      let finish;
      let error;
      const server = createServer(async (request, response) => {
        try {
          if (request.method === "DELETE") {
            assert.equal(request.url, "/installation/token");
            assert.equal(request.headers.authorization, "Bearer " + checkoutToken);
            events.push("revoke");
            response.writeHead(204).end();
            return;
          }
          const chunks = [];
          for await (const chunk of request) chunks.push(chunk);
          const msg = JSON.parse(Buffer.concat(chunks));
          events.push(msg.event);
          assert.equal(msg.jobId, "only-this-job");
          assert.equal(
            request.headers.authorization,
            "Bearer " + (msg.event === "logs" ? logToken : controlToken),
          );
          if (msg.event === "logs") {
            for (const entry of msg.entries) {
              if (received.has(entry.id)) assert.deepEqual(received.get(entry.id), entry);
              received.set(entry.id, entry);
              assert.ok(Buffer.byteLength(entry.message) <= 8192);
            }
            if (!firstBatch) {
              firstBatch = msg.entries;
              response.writeHead(503).end(); // Lost acknowledgement after the database commit.
              return;
            }
          } else if (msg.event === "workflow") {
            assert.equal(msg.checkoutSha, sha);
            assert.ok(events.includes("revoke"));
            response.end(
              JSON.stringify({
                script:
                  `test "$OPENCI_PR_COMMENT_TOKEN" = "${commentToken}" || exit 1\n` +
                  `test "$OPENCI_PR_COMMENT_URL" = "${origin}/comment" || exit 1\n` +
                  'echo "comment=$OPENCI_PR_COMMENT_TOKEN"\n' +
                  "printf 'before MASK'; sleep 0.1; printf 'ME 日本語 after\\n'; printf MASKME >&2",
                masks: ["MASKME"],
              }),
            );
            return;
          } else if (msg.event === "finish") finish = msg;
          response.end();
        } catch (e) {
          error = e;
          response.writeHead(400).end();
        }
      });
      server.listen(0, "127.0.0.1");
      await once(server, "listening");
      t.after(() => server.close());
      const origin = "http://127.0.0.1:" + server.address().port;
      const child = spawn("python3", ["-I", runner], { stdio: ["pipe", "pipe", "pipe"] });
      t.after(() => {
        if (child.exitCode === null) child.kill();
      });
      const done = once(child, "close");
      const privateOutput = [];
      child.stdout.on("data", (b) => privateOutput.push(b));
      child.stderr.on("data", (b) => privateOutput.push(b));
      child.stdin.end(
        JSON.stringify({
          endpoint: origin,
          revokeUrl: origin + "/installation/token",
          checkoutToken,
          logToken,
          controlToken,
          commentToken,
          commentUrl: origin + "/comment",
          dispatchId: "attempt",
          jobId: "only-this-job",
          deadline: Date.now() / 1000 + 30,
          checkout:
            'test -z "${OPENCI_PR_COMMENT_TOKEN+x}${OPENCI_PR_COMMENT_URL+x}" || exit 1; ' +
            "printf guest-checkout-; sleep 0.1; printf 'credential\\n'; echo " +
            sha +
            (checkoutFails ? "; exit 79" : ""),
        }),
      );
      const [code] = await done;
      if (error) throw error;
      assert.equal(Buffer.concat(privateOutput).toString(), "");
      assert.equal(code, 0);
      assert.ok(events.filter((e) => e === "logs").length >= 2);
      assert.equal(events.at(-1), "finish");
      assert.equal(events.includes("workflow"), !checkoutFails);
      assert.equal(finish.step, checkoutFails ? "checkout" : "run_workflow");
      assert.equal(finish.exitCode, checkoutFails ? 79 : 0);
      const output = [...received.values()].map((e) => e.message).join("");
      assert.match(output, /\[REDACTED\]/);
      assert.ok(!output.includes(checkoutToken) && !output.includes("MASKME"));
      if (!checkoutFails) {
        assert.match(output, /before \[REDACTED\] 日本語 after/);
        assert.match(output, /comment=\[REDACTED\]/);
        assert.ok(!output.includes(commentToken));
      }
    },
  );
}

for (const rejectUpload of [false, true]) {
  test(
    "golden runner reports the actual upload result, rejected handoff = " + rejectUpload,
    { timeout: 10000 },
    async (t) => {
      const workspace = await mkdtemp(join(tmpdir(), "openci-guest-goldens-"));
      t.after(() => rm(workspace, { recursive: true, force: true }));
      const resultPath = join(workspace, "result.json");
      const events = [];
      const server = createServer(async (req, res) => {
        const chunks = [];
        for await (const chunk of req) chunks.push(chunk);
        const message = JSON.parse(Buffer.concat(chunks));
        events.push({ ...message, authorization: req.headers.authorization });
        if (message.event === "golden-input") {
          res.end(
            JSON.stringify({
              script: "printf result > " + shellQuote(resultPath),
              resultPath,
              masks: [],
            }),
          );
        } else if (message.event === "golden-upload") {
          if (rejectUpload) res.writeHead(409).end();
          else res.end(JSON.stringify({ script: "test -s " + shellQuote(resultPath), masks: [] }));
        } else res.end();
      });
      server.listen(0, "127.0.0.1");
      await once(server, "listening");
      t.after(() => server.close());
      const child = spawn("python3", ["-I", runner], { stdio: ["pipe", "pipe", "pipe"] });
      t.after(() => {
        if (child.exitCode === null) child.kill();
      });
      const done = once(child, "close");
      child.stdin.end(
        JSON.stringify({
          endpoint: "http://127.0.0.1:" + server.address().port,
          golden: true,
          jobId: "golden-job",
          dispatchId: "attempt",
          controlToken,
          logToken,
          deadline: Date.now() / 1000 + 10,
        }),
      );
      assert.equal((await done)[0], 0);
      assert.deepEqual(
        events.map((message) => message.event),
        ["golden-input", "golden-upload", rejectUpload ? "abort" : "finish"],
      );
      assert.ok(events.every((message) => message.authorization === "Bearer " + controlToken));
      assert.equal(events[1].size, 6);
      if (!rejectUpload)
        assert.deepEqual([events[2].step, events[2].exitCode], ["update_goldens", 0]);
    },
  );
}

test(
  "Orchard bootstrap exits while its runner checks out a real commit and waits for the workflow",
  { timeout: 20000 },
  async (t) => {
    const exec = promisify(execFile);
    const workspace = await mkdtemp(join(tmpdir(), "openci-boot-"));
    t.after(() => rm(workspace, { recursive: true, force: true }));
    const repo = join(workspace, "repository");
    await exec("git", ["init", "-q", repo]);
    await exec("git", [
      "-C",
      repo,
      "-c",
      "user.name=Test",
      "-c",
      "user.email=ci@example.test",
      "-c",
      "commit.gpgsign=false",
      "commit",
      "--allow-empty",
      "-qm",
      "fixture",
    ]);
    const sha = (await exec("git", ["-C", repo, "rev-parse", "HEAD"])).stdout.trim();
    let release,
      finish,
      revoked = false;
    const launcherReturned = new Promise((resolve) => {
      release = resolve;
    });
    const completed = new Promise((resolve) => {
      finish = resolve;
    });
    const server = createServer(async (req, res) => {
      if (req.method === "DELETE") {
        revoked = true;
        res.writeHead(204).end();
        return;
      }
      const chunks = [];
      for await (const chunk of req) chunks.push(chunk);
      const body = JSON.parse(Buffer.concat(chunks));
      if (body.event === "workflow") {
        await launcherReturned; // A launcher waiting for build completion would deadlock.
        const valid = body.checkoutSha === sha && revoked;
        res.end(JSON.stringify({ script: valid ? "exit 0" : "exit 1", masks: [] }));
      } else {
        if (body.event === "finish" || body.event === "abort") finish(body);
        res.end();
      }
    });
    server.listen(0, "127.0.0.1");
    await once(server, "listening");
    t.after(() => server.close());
    const endpoint = "http://127.0.0.1:" + server.address().port;
    const dispatch = {
      id: "attempt",
      executorId: "owner",
      runsOn: "linux-medium",
      vmName: "vm",
      deadlineAt: new Date(Date.now() + 20000).toISOString(),
    };
    try {
      await bootGuest(
        {
          configuration: { guestApiUrl: endpoint },
          store: { async prepareGuest() {} },
          github: {
            options: { apiBaseUrl: endpoint },
            checkout: async () => ({ cloneUrl: repo, token: "fixture-token", async revoke() {} }),
          },
          orchard: {
            async exec(_vm, bootstrap) {
              // The local VM stand-in uses an isolated home instead of /home/admin.
              const local = bootstrap.replace(
                /config\.write\(base64\.b64decode\('([^']+)'\)\)/,
                (_, encoded) => {
                  const config = JSON.parse(Buffer.from(encoded, "base64"));
                  config.checkout = config.checkout.replace(
                    "export HOME=/home/admin",
                    "export HOME=" + shellQuote(workspace),
                  );
                  return (
                    "config.write(base64.b64decode('" +
                    Buffer.from(JSON.stringify(config)).toString("base64") +
                    "'))"
                  );
                },
              );
              const result = await exec("/bin/bash", ["-c", local], { timeout: 5000 });
              assert.equal(result.stdout + result.stderr, "");
              return 0;
            },
          },
        },
        dispatch,
        { id: "job" },
        { event: "push", commitSha: sha, checkoutSha: sha, branch: "main" },
        "1",
        AbortSignal.timeout(10000),
      );
    } finally {
      release();
    }
    const result = await completed;
    assert.deepEqual([result.event, result.step, result.exitCode], ["finish", "run_workflow", 0]);
  },
);

for (const [workflowCode, storageCode] of [
  [0, 200],
  [23, 200],
  [0, 403],
  [23, 412],
]) {
  test(
    `Patrol video upload ${storageCode} preserves workflow exit ${workflowCode}`,
    { timeout: 15000 },
    async (t) => {
      const events = [];
      const warnings = [];
      const video = Buffer.from(
        "0000000c6674797069736f6d000000096d64617401000000086d6f6f76",
        "hex",
      );
      let finish, upload;
      const server = createServer(async (req, res) => {
        const chunks = [];
        for await (const chunk of req) chunks.push(chunk);
        const data = Buffer.concat(chunks);
        if (req.method === "PUT") {
          upload = data;
          assert.equal(req.headers["content-type"], "video/mp4");
          assert.equal(req.headers["x-goog-if-generation-match"], "0");
          assert.equal(req.headers["x-goog-meta-playback-id"], "share-id");
          res.writeHead(storageCode).end();
          return;
        }
        const msg = JSON.parse(data);
        events.push(msg.event);
        if (msg.event === "workflow") {
          res.end(
            JSON.stringify({
              script: [
                'dir="$OPENCI_PATROL_VIDEO_DIR/capture-Abc123"',
                'mkdir "$dir"',
                `printf '%s' '${video.toString("base64")}' | base64 -d > "$dir/patrol_case.mp4"`,
                'printf 0000ftypunfinished > "$dir/patrol_partial.mp4"',
                'ln -s "$dir/patrol_case.mp4" "$dir/patrol_symlink.mp4"',
                "exit " + workflowCode,
              ].join("\n"),
              masks: [],
            }),
          );
        } else if (msg.event === "recording-upload") {
          assert.equal(msg.fileName, "patrol_case.mp4");
          res.end(JSON.stringify({ url: origin + "/upload", playbackId: "share-id" }));
        } else {
          if (msg.event === "logs") warnings.push(...msg.entries.map((e) => e.message));
          if (msg.event === "finish") finish = msg;
          res.end();
        }
      });
      server.listen(0, "127.0.0.1");
      await once(server, "listening");
      t.after(() => server.close());
      const origin = "http://127.0.0.1:" + server.address().port;
      const child = spawn("python3", ["-I", runner], { stdio: ["pipe", "pipe", "pipe"] });
      const done = once(child, "close");
      child.stdin.end(
        JSON.stringify({
          endpoint: origin,
          jobId: "job",
          dispatchId: "attempt",
          controlToken,
          logToken,
          deadline: Date.now() / 1000 + 120,
        }),
      );
      assert.equal((await done)[0], 0);
      assert.deepEqual(upload, video);
      assert.equal(events.filter((e) => e === "recording-upload").length, 1);
      assert.equal(events.includes("recording-saved"), storageCode !== 403);
      assert.equal(events.at(-1), "finish");
      assert.equal(finish.exitCode, workflowCode);
      assert.ok(warnings.length > 0);
    },
  );
}
