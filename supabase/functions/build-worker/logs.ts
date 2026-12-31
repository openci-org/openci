import type { Output } from "../_shared/incus.ts";

export type Entry = { stream: "stdout" | "stderr"; text: string };
const encoder = new TextEncoder();
const maxChunk = 64 * 1024;

// KMP prefix tables are shared by the two pipes. A long secret can arrive
// one byte at a time without rescanning the accumulated prefix on every frame.
function pattern(value: string) {
  const prefix = new Uint32Array(value.length);
  for (let i = 1, n = 0; i < value.length; i++) {
    while (n && value[i] !== value[n]) n = prefix[n - 1];
    if (value[i] === value[n]) n++;
    prefix[i] = n;
  }
  return { value, prefix };
}

// The uncommitted tail can contain both a complete secret and the start of
// another. Retain coverage so overlapping matches can't expose either one.
function decoder(masks: ReturnType<typeof pattern>[]) {
  const utf8 = new TextDecoder("utf-8", { ignoreBOM: true });
  const partial = new Uint32Array(masks.length);
  let pending = "";
  let covered: Uint8Array | undefined;
  let maskedTail = false;
  return (bytes?: Uint8Array) => {
    const frame = utf8.decode(bytes, { stream: !!bytes }).replaceAll(
      "\0",
      "\uFFFD",
    );
    if (!masks.length) return frame;
    const input = pending + frame;
    let hold = 0;
    for (let m = 0; m < masks.length; m++) {
      const { value, prefix } = masks[m];
      let n = partial[m], last = 0;
      for (let i = 0; i < frame.length; i++) {
        if (!n) {
          i = frame.indexOf(value[0], i);
          if (i < 0) break;
        }
        while (n && frame[i] !== value[n]) n = prefix[n - 1];
        if (frame[i] === value[n]) n++;
        if (n !== value.length) continue;
        const end = pending.length + i + 1;
        if (!covered || covered.length < end) {
          const next = new Uint8Array(input.length);
          if (covered) next.set(covered);
          covered = next;
        }
        covered.fill(1, Math.max(last, end - n), end);
        last = end;
        n = prefix[n - 1];
      }
      partial[m] = n;
      if (bytes) hold = Math.max(hold, n);
    }
    const limit = input.length - hold;
    let text = "", start = 0;
    if (covered) {
      while (start < limit) {
        const match = covered.indexOf(1, start);
        if (match < 0 || match >= limit) break;
        if (match || !maskedTail) text += input.slice(start, match) + "***";
        const end = covered.indexOf(0, match);
        start = end < 0 ? covered.length : end;
      }
      covered = covered.length > limit ? covered.subarray(limit) : undefined;
    }
    if (limit) maskedTail = start >= limit;
    pending = input.slice(limit);
    return text + input.slice(start, limit);
  };
}

export function collectLogs(
  secrets: string[],
  save: (sequence: number, entries: Entry[]) => Promise<void>,
  abort: AbortController,
) {
  const masks = [...new Set(secrets)].filter(Boolean).map(pattern);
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
