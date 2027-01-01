import { deepStrictEqual, equal } from "node:assert/strict";
import { handle } from "../../functions/workflow-ai/index.ts";

const teamId = crypto.randomUUID(), repositoryId = 37;
const instruction = "プッシュ時の最後にiOSビルドを追加して";
const flow = {
  branch: "release/v2.5_first-rc",
  push: ["format", "analyze", "test", "apk", "web"],
  pullRequest: ["analyze", "test"],
};
const updated = { ...flow, push: [...flow.push, "ios"] };
const request = { teamId, repositoryId, flow, instruction };
const url = "https://example.test/functions/v1/workflow-ai";

function post(body: unknown = request) {
  return handle(
    new Request(url, {
      method: "POST",
      headers: { authorization: "Bearer session" },
      body: JSON.stringify(body),
    }),
  );
}

const providerUrl =
  "https://generativelanguage.googleapis.com/v1/models/gemini-helium:generateContent";
function reply(value: unknown, finishReason = "STOP") {
  return {
    candidates: [{
      finishReason,
      content: {
        role: "model",
        parts: [
          { thought: true, text: "ignored" },
          { text: JSON.stringify(value) },
        ],
      },
    }],
  };
}

const invalidFlows = [
  ...[
    "",
    "HEAD",
    "-foo",
    "main.",
    ".foo",
    "a/.hidden",
    "a..b",
    "a/b.lock",
    "a.lock/b",
    "main\n",
    "main/**",
    "foo//bar",
    "/a",
    "a/",
    "a".repeat(129),
    "x;echo",
    "main${1}",
    "main\\test",
    "a\u202Eb",
  ].map((branch) => ({ ...flow, branch })),
  { ...flow, push: ["apk", "apk"] },
  { ...flow, pullRequest: ["test", "test"] },
  { ...flow, push: [], pullRequest: [] },
  { ...flow, push: "test" },
  { ...flow, push: [false] },
  { ...flow, push: ["run"] },
  { ...flow, pullRequest: ["deploy"] },
  { ...flow, name: "not allowed" },
  { ...flow, command: "echo" },
  { branch: "main", push: ["format"] },
];

Deno.test("workflow AI verifies identity, reserves usage and validates both directions", async (t) => {
  const original = globalThis.fetch;
  const settings = {
    SUPABASE_URL: "https://example.test",
    SUPABASE_ANON_KEY: "publishable",
    GEMINI_API_KEY: "provider-key",
    WORKFLOW_AI_MODEL: "",
  };
  const previous = Object.keys(settings).map((key) =>
    [key, Deno.env.get(key)] as const
  );
  for (const [key, value] of Object.entries(settings)) Deno.env.set(key, value);
  const user = { id: crypto.randomUUID(), is_anonymous: false };
  const calls: Request[] = [];
  let quota = () => Response.json(true);
  let provider = () => Response.json(reply({ flow: updated }));
  globalThis.fetch = (input, init) => {
    const call = new Request(input, init);
    calls.push(call);
    switch (call.url) {
      case "https://example.test/auth/v1/user":
        return Promise.resolve(Response.json(user));
      case "https://example.test/rest/v1/rpc/reserve_workflow_ai":
        return Promise.resolve(quota());
      case providerUrl:
      case providerUrl.replace("gemini-helium", "gemini-test"):
        return Promise.resolve(provider());
      default:
        throw new Error("Unexpected endpoint");
    }
  };

  async function denied(
    status: number,
    error: string,
    body: unknown = request,
  ) {
    const response = await post(body);
    equal(response.status, status);
    deepStrictEqual(await response.json(), { error });
  }

  try {
    await t.step(
      "only the instruction and flow go to the provider",
      async () => {
        const response = await post();
        equal(response.status, 200);
        deepStrictEqual(await response.json(), { flow: updated });
        equal(response.headers.get("cache-control"), "no-store");
        equal(calls.length, 3);
        for (const call of calls.slice(0, 2)) {
          equal(call.headers.get("authorization"), "Bearer session");
          equal(call.headers.get("apikey"), "publishable");
        }
        deepStrictEqual(await calls[1].json(), {
          p_team_id: teamId,
          p_repository_id: repositoryId,
        });
        const ai = calls[2];
        equal(ai.url, providerUrl);
        equal(ai.headers.get("x-goog-api-key"), "provider-key");
        equal(ai.headers.has("authorization"), false);
        equal(ai.headers.has("apikey"), false);
        for (const call of calls.slice(0, 2)) {
          equal(call.headers.has("x-goog-api-key"), false);
        }
        equal(ai.redirect, "error");
        const data = await ai.json();
        equal(data.generationConfig.responseMimeType, "application/json");
        equal(data.generationConfig.thinkingConfig.thinkingLevel, "MINIMAL");
        equal(data.generationConfig.maxOutputTokens, 1200);
        const schema = data.generationConfig.responseJsonSchema;
        equal(schema.additionalProperties, false);
        deepStrictEqual(schema.properties.flow.anyOf[0].required, [
          "branch",
          "push",
          "pullRequest",
        ]);
        equal(JSON.stringify(data).includes("provider-key"), false);
        equal(JSON.stringify(data).includes(teamId), false);
        equal(JSON.stringify(data).includes(user.id), false);
        deepStrictEqual(data.contents, [{
          role: "user",
          parts: [{ text: JSON.stringify({ instruction, flow }) }],
        }]);
        calls.length = 0;
      },
    );

    await t.step(
      "Helium only needs the API key and the server can override the model",
      async () => {
        Deno.env.delete("WORKFLOW_AI_MODEL");
        equal((await post()).status, 200);
        equal(calls.at(-1)?.url, providerUrl);
        Deno.env.set("WORKFLOW_AI_MODEL", "gemini-test");
        equal((await post()).status, 200);
        equal(
          calls.at(-1)?.url,
          providerUrl.replace("gemini-helium", "gemini-test"),
        );
        Deno.env.delete("WORKFLOW_AI_MODEL");
        calls.length = 0;
      },
    );

    await t.step(
      "invalid requests never consume quota or call AI",
      async () => {
        equal(
          (await handle(new Request(url, { method: "OPTIONS" }))).status,
          200,
        );
        equal((await handle(new Request(url))).status, 405);
        equal((await handle(new Request(url, { method: "POST" }))).status, 401);
        equal(calls.length, 0);
        user.is_anonymous = true;
        await denied(401, "unauthenticated");
        user.is_anonymous = false;
        for (
          const patch of [
            { instruction: " " },
            { instruction: "a".repeat(801) },
            { instruction: "a".repeat(13000) },
            { teamId: "invalid" },
            { repositoryId: 0 },
            { repositoryId: Number.MAX_SAFE_INTEGER + 1 },
            { apiKey: "injected" },
            ...invalidFlows.map((flow) => ({ flow })),
          ]
        ) await denied(400, "invalid_request", { ...request, ...patch });
        Deno.env.delete("GEMINI_API_KEY");
        await denied(503, "unavailable");
        Deno.env.set("GEMINI_API_KEY", settings.GEMINI_API_KEY);
        Deno.env.set("WORKFLOW_AI_MODEL", "gemini-../../other");
        await denied(503, "unavailable");
        Deno.env.set("WORKFLOW_AI_MODEL", settings.WORKFLOW_AI_MODEL);
        equal(calls.every((r) => r.url.endsWith("/auth/v1/user")), true);
        calls.length = 0;
      },
    );

    await t.step("quota must explicitly allow an edit", async () => {
      quota = () => Response.json({}, { status: 403 });
      await denied(403, "forbidden");
      quota = () => Response.json(false);
      await denied(429, "rate_limited");
      quota = () => Response.json("true");
      await denied(503, "unavailable");
      quota = () => Response.json({}, { status: 500 });
      await denied(503, "unavailable");
      equal(
        calls.some((r) => r.url.includes("generativelanguage.googleapis.com")),
        false,
      );
      quota = () => Response.json(true);
    });

    await t.step(
      "unsupported edits, refusals and malformed responses stay private",
      async () => {
        provider = () => Response.json(reply({ flow: null }));
        await denied(422, "unsupported");
        provider = () => Response.json(reply({}, "SAFETY"));
        await denied(422, "unsupported");
        provider = () =>
          Response.json({ promptFeedback: { blockReason: "SAFETY" } });
        await denied(422, "unsupported");
        for (
          const data of [
            ...invalidFlows.map((flow) => reply({ flow })),
            reply({ flow, script: "echo" }),
            reply({ flow }, "MAX_TOKENS"),
            { candidates: [] },
            { candidates: Array(2).fill(reply({ flow }).candidates[0]) },
            {
              candidates: [{
                finishReason: "STOP",
                content: { role: "model", parts: [{ text: "not JSON" }] },
              }],
            },
            {
              candidates: [{
                finishReason: "STOP",
                content: {
                  role: "model",
                  parts: [{ functionCall: { name: "run" } }],
                },
              }],
            },
          ]
        ) {
          provider = () => Response.json(data);
          await denied(502, "provider_error");
        }
        calls.length = 0;
        provider = () => new Response("internal details", { status: 500 });
        await denied(502, "provider_error");
        equal(calls.filter((r) => r.url === providerUrl).length, 1);
        provider = () => {
          throw new Error("timeout");
        };
        await denied(502, "provider_error");
      },
    );
  } finally {
    globalThis.fetch = original;
    for (const [key, value] of previous) {
      if (value === undefined) Deno.env.delete(key);
      else Deno.env.set(key, value);
    }
  }
});
