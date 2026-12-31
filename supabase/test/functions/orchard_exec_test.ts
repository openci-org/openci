import { deepStrictEqual, equal, rejects } from "node:assert/strict";
import { orchardExec } from "../../functions/_shared/orchard_exec.ts";

async function execute(
  reply: (socket: WebSocket, abort: AbortController) => void,
  input = new Uint8Array(),
) {
  const controller = new AbortController();
  const received: number[] = [];
  const output: [string, number[]][] = [];
  const server = Deno.serve({
    hostname: "127.0.0.1",
    port: 0,
    onListen() {},
  }, (request) => {
    equal(request.headers.get("authorization"), "Basic test");
    const url = new URL(request.url);
    equal(url.pathname, "/v1/vms/test/exec");
    deepStrictEqual(Object.fromEntries(url.searchParams), {
      command: "/usr/local/bin/dart /tmp/step.dart",
      interactive: "true",
    });
    const { response, socket } = Deno.upgradeWebSocket(request);
    socket.onmessage = (event) => {
      equal(event.data.length < 32768, true);
      const frame = JSON.parse(event.data);
      equal(frame.type, "stdin");
      if (frame.data === "") return reply(socket, controller);
      for (const byte of atob(frame.data)) received.push(byte.charCodeAt(0));
    };
    return response;
  });
  try {
    const code = await orchardExec(
      new URL("http://127.0.0.1:" + server.addr.port + "/v1/vms/test/exec"),
      "Basic test",
      "/usr/local/bin/dart /tmp/step.dart",
      input,
      (stream, bytes) => output.push([stream, [...bytes]]),
      AbortSignal.any([controller.signal, AbortSignal.timeout(5000)]),
    );
    deepStrictEqual(new Uint8Array(received), input);
    return { code, output };
  } finally {
    await server.shutdown();
  }
}

Deno.test("Orchard sends chunked stdin and streams both pipes before returning the exit code", async () => {
  const result = await execute((socket) => {
    socket.send(JSON.stringify({ type: "stdout", data: "AP8=" }));
    socket.send(JSON.stringify({ type: "stderr", data: "Aw==" }));
    socket.send(JSON.stringify({ type: "exit", exit: { code: 7 } }));
  }, crypto.getRandomValues(new Uint8Array(49153)));
  deepStrictEqual(result, {
    code: 7,
    output: [["stdout", [0, 255]], ["stderr", [3]]],
  });
});

Deno.test("Orchard rejects dropped streams, malformed frames and controller errors", async () => {
  await rejects(
    execute((socket) => socket.close()),
    /Orchard exec interrupted/,
  );
  for (
    const message of [
      { type: "stdout", data: "?" },
      { type: "error", error: "private diagnostic" },
      { type: "exit", exit: { code: "0" } },
    ]
  ) {
    await rejects(
      execute((socket) => socket.send(JSON.stringify(message))),
      { message: "Orchard exec interrupted" },
    );
  }
});

Deno.test("Aborting a running Orchard command closes the connection", async () => {
  await rejects(execute((_, abort) => abort.abort()), { name: "AbortError" });
});
