import type { Output } from "../_shared/incus.ts";

export type Entry = { stream: "stdout" | "stderr"; text: string };
const encoder = new TextEncoder();
const maxChunk = 64 * 1024;

// Each pipe has its own UTF-8 decoder and partial match. Hold back only the
// suffix that might be the beginning of a secret, even across timed flushes.
function decoder(masks: string[]) {
  const utf8 = new TextDecoder();
  let pending = "";
  return (bytes?: Uint8Array) => {
    const input = pending + utf8.decode(bytes, { stream: !!bytes });
    pending = "";
    let text = "", start = 0;
    for (let i = 0; masks.length && i < input.length; i++) {
      const match = masks.find((s) =>
        input.startsWith(s, i) ||
        (bytes && s.length > input.length - i && s.startsWith(input.slice(i)))
      );
      if (!match) continue;
      text += input.slice(start, i);
      if (i + match.length > input.length) {
        pending = input.slice(i);
        start = input.length;
        break;
      }
      text += "***";
      i += match.length - 1;
      start = i + 1;
    }
    // Postgres text and JSONB cannot represent a zero byte.
    return (text + input.slice(start)).replaceAll("\0", "\uFFFD");
  };
}

export function collectLogs(
  secrets: string[],
  save: (sequence: number, entries: Entry[]) => Promise<void>,
  abort: AbortController,
) {
  const masks = [...new Set(secrets)].filter(Boolean).sort((a, b) =>
    b.length - a.length
  );
  const decode = { stdout: decoder(masks), stderr: decoder(masks) };
  let entries: Entry[] = [];
  let size = 2, queued = 0, sequence = 0;
  let writes = Promise.resolve();
  let closed = false;
  let overflow = false;
  const timer = setInterval(flush, 2000);
  function flush() {
    if (!entries.length) return;
    const batch = entries, bytes = size, seq = ++sequence;
    entries = [];
    size = 2;
    queued += bytes;
    // A stalled database must not grow the worker heap without bound.
    if (queued > 4 * 1024 * 1024) {
      overflow = true;
      abort.abort(new Error("Build log backlog exceeded"));
      return;
    }
    writes = writes.then(async () => {
      await save(seq, batch);
      queued -= bytes;
    });
    writes.catch((error) => abort.abort(error));
  }

  function append(stream: Entry["stream"], text: string) {
    if (!text || overflow) return;
    // Include JSON escaping, commas and the spaces added by jsonb::text.
    const bytes = encoder.encode(JSON.stringify({ stream, text })).length + 5;
    if (bytes + 2 > maxChunk) {
      let split = Math.floor(text.length / 2);
      if (/[\uDC00-\uDFFF]/.test(text[split])) split++;
      append(stream, text.slice(0, split));
      append(stream, text.slice(split));
      return;
    }
    if (size + bytes > maxChunk) flush();
    entries.push({ stream, text });
    size += bytes;
    if (size >= maxChunk) flush();
  }
  const output: Output = (stream, bytes) => {
    if (!closed) append(stream, decode[stream](bytes));
  };
  return {
    output,
    flush,
    async finish() {
      clearInterval(timer);
      closed = true;
      append("stdout", decode.stdout());
      append("stderr", decode.stderr());
      flush();
      await writes;
    },
  };
}
