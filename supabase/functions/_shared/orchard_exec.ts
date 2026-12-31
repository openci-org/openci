import { Buffer } from "node:buffer";
// @deno-types="npm:@types/ws@8.18.2"
import WebSocket from "ws";
import type { Output } from "./incus.ts";

// The command is visible in the controller URL. Pass job data and credentials
// only on stdin. Leave tty disabled so stdout and stderr remain separate.
export function orchardExec(
  url: URL,
  authorization: string,
  command: string,
  input: Uint8Array,
  output: Output,
  signal: AbortSignal,
): Promise<number> {
  return new Promise((resolve, reject) => {
    signal.throwIfAborted();
    const endpoint = new URL(url);
    if (endpoint.protocol === "https:") endpoint.protocol = "wss:";
    else if (
      endpoint.protocol === "http:" && endpoint.hostname === "127.0.0.1"
    ) {
      endpoint.protocol = "ws:";
    } else throw new Error("Orchard exec requires HTTPS");
    endpoint.searchParams.set("command", command);
    endpoint.searchParams.set("interactive", "true");
    const socket = new WebSocket(endpoint.href, {
      headers: { authorization },
      handshakeTimeout: 10000,
      followRedirects: false,
      maxPayload: 1024 * 1024,
    });
    let done = false;
    function finish(code?: number) {
      if (done) return;
      done = true;
      signal.removeEventListener("abort", abort);
      socket.terminate();
      // Neither the server's message nor the transport error is safe to log.
      if (signal.aborted) reject(signal.reason);
      else if (code === undefined) {
        reject(new Error("Orchard exec interrupted"));
      } else resolve(code);
    }
    const abort = () => finish();
    signal.addEventListener("abort", abort, { once: true });
    socket.on("error", () => finish());
    socket.on("close", () => finish());
    socket.once("open", () => {
      if (done) return;
      // Orchard's 32 KiB frame limit includes the Base64 and JSON envelope.
      const size = 16 * 1024;
      for (let i = 0; i < input.length; i += size) {
        const data = Buffer.from(input.subarray(i, i + size)).toString(
          "base64",
        );
        socket.send(JSON.stringify({ type: "stdin", data }));
      }
      socket.send(JSON.stringify({ type: "stdin", data: "" }));
    });
    socket.on("message", (message) => {
      if (done) return;
      try {
        const { type, data, exit } = JSON.parse(message.toString());
        if (type === "exit" && Number.isSafeInteger(exit?.code)) {
          return finish(exit.code);
        }
        if (
          (type !== "stdout" && type !== "stderr") || typeof data !== "string"
        ) {
          return finish();
        }
        const bytes = Buffer.from(data, "base64");
        if (bytes.toString("base64") !== data) return finish();
        output(type, bytes);
      } catch {
        finish();
      }
    });
  });
}
