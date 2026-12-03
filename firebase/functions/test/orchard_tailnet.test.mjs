import assert from "node:assert/strict";
import { get } from "node:http";
import net from "node:net";
import test from "node:test";
import { orchardProxyAgent, orchardTailnetTransport } from "../../lib/functions/orchard_tailnet.js";

const origin = "https://100.64.0.5:16443";
const settings = {
  origin,
  servername: "test.example.ts.net",
  tag: "tag:orchard",
  clients: { dispatch: "dispatch-client-fixture" },
};

test("only the configured controller uses identity federation and requires its CA and role", () => {
  const env = { ORCHARD_TAILNET_CONFIG: JSON.stringify(settings), ORCHARD_CA_CERT: "fixture" };
  assert.equal(orchardTailnetTransport("https://10.0.0.2", "dispatch", env), undefined);
  assert.equal(orchardTailnetTransport(origin, "dispatch", {}), undefined);
  assert.equal(typeof orchardTailnetTransport(origin, "dispatch", env), "function");
  assert.throws(() => orchardTailnetTransport(origin, "executor", env), /Invalid Orchard/);
  assert.throws(
    () => orchardTailnetTransport(origin, "dispatch", { ...env, ORCHARD_CA_CERT: "" }),
    /Invalid Orchard/,
  );
});

async function localProxy(t, accept) {
  const sockets = new Set();
  const server = net.createServer((socket) => {
    sockets.add(socket);
    socket.once("close", () => sockets.delete(socket));
    accept(socket);
  });
  await new Promise((resolve, reject) =>
    server.once("error", reject).listen(0, "127.0.0.1", resolve),
  );
  t.after(async () => {
    for (const s of sockets) s.destroy();
    await new Promise((resolve) => server.close(resolve));
  });
  return `http://127.0.0.1:${server.address().port}`;
}

function request(agent) {
  return new Promise((resolve, reject) => {
    get("http://test.invalid", { agent }, (response) => {
      response.resume();
      response.once("end", () => resolve(response.statusCode));
    }).once("error", reject);
  });
}

test(
  "a stalled proxy cannot hold a request past the CONNECT deadline",
  { timeout: 4000 },
  async (t) => {
    const proxy = await localProxy(t, (socket) => socket.resume());
    const agent = orchardProxyAgent(proxy, undefined, 100);
    t.after(() => agent.destroy());
    await assert.rejects(request(agent), { name: "AbortError" });
  },
);

test("a connected guest stream outlives the CONNECT deadline", { timeout: 4000 }, async (t) => {
  const proxy = await localProxy(t, (socket) => {
    socket.once("data", () => {
      socket.write("HTTP/1.1 200 Connection Established\r\n\r\n");
      socket.once("data", () =>
        setTimeout(() => socket.end("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"), 250),
      );
    });
  });
  const agent = orchardProxyAgent(proxy, undefined, 120);
  t.after(() => agent.destroy());
  assert.equal(await request(agent), 204);
});
