import {
  deepStrictEqual,
  equal,
  ok,
  rejects,
  throws,
} from "node:assert/strict";
import { Buffer } from "node:buffer";
import { collectLogs, type Entry } from "../../functions/build-worker/logs.ts";
import { stepEnvironment } from "../../functions/build-worker/workflow.ts";

const utf8 = new TextEncoder();

function record(secrets: string[] = []) {
  const chunks: Entry[][] = [];
  const logs = collectLogs(secrets, (sequence, entries) => {
    equal(sequence, chunks.length + 1);
    chunks.push(entries);
    return Promise.resolve();
  }, new AbortController());
  return { logs, chunks };
}

Deno.test("Decode split UTF-8 per pipe and preserve output order", async () => {
  const { logs, chunks } = record();
  const chars = utf8.encode("🛠日本語");
  logs.output("stdout", utf8.encode("start"));
  logs.output("stdout", chars.subarray(0, 2));
  logs.output("stderr", utf8.encode("warning"));
  logs.output("stdout", chars.subarray(2));
  logs.output("stderr", utf8.encode("done\0"));
  await logs.finish();
  deepStrictEqual(chunks, [[
    { stream: "stdout", text: "start" },
    { stream: "stderr", text: "warning" },
    { stream: "stdout", text: "🛠日本語" },
    { stream: "stderr", text: "done\uFFFD" },
  ]]);
});

Deno.test("Mask a split secret across the two-second flush and drain the tail", async () => {
  const { logs, chunks } = record(["api-key", "api-key-long"]);
  logs.output("stdout", utf8.encode("before api-"));
  logs.output("stderr", utf8.encode("api-key"));
  try {
    await new Promise((resolve) => setTimeout(resolve, 2100));
    deepStrictEqual(chunks, [[{ stream: "stdout", text: "before " }]]);
    logs.output("stderr", utf8.encode("-long"));
    logs.output("stdout", utf8.encode("key! api-"));
  } finally {
    await logs.finish();
  }
  deepStrictEqual(chunks[1], [
    { stream: "stderr", text: "***" },
    { stream: "stdout", text: "***! " },
    { stream: "stdout", text: "api-" },
  ]);
  equal(chunks.length, 2);
});

Deno.test("Empty output and empty flushes never write a chunk", async () => {
  const { logs, chunks } = record();
  logs.output("stdout", new Uint8Array());
  logs.flush();
  await logs.finish();
  deepStrictEqual(chunks, []);
});

Deno.test("Only an eligible step gets a private copy of the workflow environment", () => {
  const step = {
    argv: ["dart", "run", "ci.dart"],
    environment: { CI: "true" },
  };
  const workflow = { ...step, useSecrets: true as const };
  const row = { name: "api.test-key", value: "fake-value" };
  equal(stepEnvironment(step, []).environment, step.environment);
  throws(() => stepEnvironment(step, [row]), /Unexpected workflow secrets/);
  throws(
    () => stepEnvironment(workflow, [row, row]),
    /Invalid workflow secret/,
  );
  throws(
    () => stepEnvironment(workflow, [{ ...row, name: "CI" }]),
    /Invalid workflow secret/,
  );
  const { environment } = stepEnvironment(workflow, [row]);
  equal(environment?.[row.name], row.value);
  equal(environment?.CI, "true");
  deepStrictEqual(workflow.environment, { CI: "true" });
  deepStrictEqual(workflow.argv, ["dart", "run", "ci.dart"]);
});

Deno.test("Reject more than 1024 unique workflow masks before execution", () => {
  const step = { argv: [], useSecrets: true as const };
  // 1019 unique lines, one duplicate, and five whole-value variants.
  const lines = Array.from({ length: 1018 }, (_, i) => String(i));
  const value = ["???", ...lines, "???"].join("\n");
  const row = { name: "MULTILINE", value };
  equal(stepEnvironment(step, [row]).masks.size, 1024);
  throws(
    () => stepEnvironment(step, [{ ...row, value: value + "\nextra" }]),
    { message: "Too many workflow secret masks" },
  );
});

Deno.test("Mask split UTF-8, encoded credentials and prefixed lines on both pipes", async () => {
  const value = '🛠/a"+\n秘密!';
  const { masks } = stepEnvironment({ argv: [], useSecrets: true }, [
    { name: "TOKEN", value },
  ]);
  const { logs, chunks } = record([...masks]);
  const variants = [
    value,
    encodeURIComponent(value),
    JSON.stringify(value).slice(1, -1),
    Buffer.from(value).toString("base64"),
    Buffer.from(value).toString("base64url"),
    ...value.split("\n"),
  ];
  for (
    const byte of utf8.encode(variants.map((s) => "log=" + s + "|").join(""))
  ) {
    logs.output("stderr", Uint8Array.of(byte));
    logs.output("stdout", Uint8Array.of(byte));
    logs.flush();
  }
  await logs.finish();
  for (const stream of ["stdout", "stderr"]) {
    const logged = chunks.flat().filter((e) => e.stream === stream).map((e) =>
      e.text
    ).join("");
    equal(logged, "log=***|".repeat(variants.length));
  }
});

Deno.test("Overlapping credentials cannot expose suffixes across flushes", async () => {
  const { logs, chunks } = record(["abc-def", "def-ghi"]);
  logs.output("stdout", utf8.encode("before abc-def"));
  logs.flush();
  logs.output("stdout", utf8.encode("-ghi after"));
  await logs.finish();
  equal(
    chunks.flat().map((e) => e.text).join(""),
    "before *** after",
  );
});

Deno.test("A 64 KiB secret split over tiny frames still preserves near misses", async () => {
  const prefix = "x".repeat(65535);
  const { logs, chunks } = record([prefix + "y"]);
  logs.output("stdout", utf8.encode(prefix + "!"));
  const x = utf8.encode("x");
  for (let i = 0; i < prefix.length; i++) logs.output("stdout", x);
  logs.flush();
  logs.output("stdout", utf8.encode("y"));
  await logs.finish();
  equal(chunks.flat().map((e) => e.text).join(""), prefix + "!***");
});

Deno.test("Cancellation drains the partial match held by the decoder", async () => {
  const abort = new AbortController();
  const entries: Entry[] = [];
  const logs = collectLogs(["secret"], (_, batch) => {
    entries.push(...batch);
    return Promise.resolve();
  }, abort);
  logs.output("stdout", utf8.encode("sec"));
  abort.abort();
  await logs.finish();
  deepStrictEqual(entries, [{ stream: "stdout", text: "sec" }]);
});

Deno.test("Escaped JSONB chunks fit 64 KiB and retain every character", async () => {
  const { logs, chunks } = record();
  const text = '🛠"\\\n\t\u0001'.repeat(15001);
  logs.output("stdout", utf8.encode(text));
  await logs.finish();
  ok(chunks.length > 1);
  for (const chunk of chunks) {
    // Include the separators and whitespace of PostgreSQL's jsonb::text.
    const json = chunk.map(({ stream, text }) =>
      `{"text": ${JSON.stringify(text)}, "stream": "${stream}"}`
    ).join(", ");
    ok(utf8.encode(`[${json}]`).length <= 65536);
  }
  const decoded = chunks.flat().map((e) =>
    new TextDecoder().decode(utf8.encode(e.text))
  );
  equal(decoded.join(""), text);
});

Deno.test("A failed write aborts execution and prevents later writes", async () => {
  const abort = new AbortController();
  const failure = new Error("Write failed");
  const sequences: number[] = [];
  const logs = collectLogs([], (sequence) => {
    sequences.push(sequence);
    return Promise.reject(failure);
  }, abort);
  logs.output("stdout", utf8.encode("first"));
  logs.flush();
  logs.output("stdout", utf8.encode("second"));
  await rejects(logs.finish(), failure);
  equal(abort.signal.reason, failure);
  deepStrictEqual(sequences, [1]);
});
