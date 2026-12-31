import { deepStrictEqual, equal, ok, rejects } from "node:assert/strict";
import { collectLogs, type Entry } from "../../functions/build-worker/logs.ts";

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
