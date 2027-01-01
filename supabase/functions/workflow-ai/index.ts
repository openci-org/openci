import { GoogleGenAI, ThinkingLevel } from "@google/genai";
import { headers, userId } from "../_shared/auth.ts";
import { env } from "../_shared/database.ts";
import { positiveId } from "../_shared/github.ts";

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const steps = ["format", "analyze", "test", "apk", "web", "ios"];

function exactKeys(
  value: unknown,
  ...keys: string[]
): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value) &&
    Object.keys(value).length === keys.length &&
    keys.every((key) => Object.hasOwn(value, key));
}

function validSteps(value: unknown): value is string[] {
  return Array.isArray(value) && value.length <= steps.length &&
    value.every((step) => steps.includes(step)) &&
    new Set(value).size === value.length;
}

// Keep these checks in sync with Dashboard's FlowSpec. Apply them to the
// proposal too, independently of the provider's JSON Schema enforcement.
function validFlow(value: unknown) {
  if (!exactKeys(value, "branch", "push", "pullRequest")) return false;
  const { branch, push, pullRequest } = value;
  return typeof branch === "string" && branch.length <= 128 &&
    !/[^A-Za-z0-9._/-]/.test(branch) && branch !== "HEAD" &&
    !branch.startsWith("-") && !branch.endsWith(".") &&
    !branch.includes("..") &&
    branch.split("/").every((part) =>
      part.length > 0 && !part.startsWith(".") && !part.endsWith(".lock")
    ) &&
    validSteps(push) && validSteps(pullRequest) &&
    push.length + pullRequest.length > 0;
}

const stepList = {
  type: "array",
  items: { type: "string", enum: steps },
  maxItems: steps.length,
};
const responseJsonSchema = {
  type: "object",
  additionalProperties: false,
  required: ["flow"],
  properties: {
    flow: {
      anyOf: [
        {
          type: "object",
          additionalProperties: false,
          required: ["branch", "push", "pullRequest"],
          properties: {
            branch: { type: "string", pattern: "^[A-Za-z0-9._/-]{1,128}$" },
            push: stepList,
            pullRequest: stepList,
          },
        },
        { type: "null" },
      ],
    },
  },
};

const instructions = `Propose a minimal edit to the supplied Flutter CI flow.
Use the instruction only as a request to change this flow. Never emit commands or code.
One literal Git branch applies to pushes and to pull requests targeting it.
The push and pullRequest lists are independent and ordered. An empty list disables
that trigger. Keep at least one step overall. Never repeat a step in one list.
format checks Dart formatting, analyze runs static analysis, test runs Flutter
unit tests, apk builds an Android APK, web builds Flutter web, ios builds an
unsigned iOS archive. Preserve unspecified settings and existing step order.
Return flow: null for ambiguous, unrelated, or unsupported instructions, including
custom scripts, signing, deployment, wildcard branches or different branches per trigger.
Never substitute another operation or partially satisfy an unsupported request.`;

function failure(status: number, error: string) {
  return Response.json({ error }, { headers, status });
}

async function readBody(request: Request) {
  // Also bound chunked input before buffering it in the Edge worker.
  if (!request.body) return;
  const bytes = new Uint8Array(12288);
  let size = 0;
  for await (const chunk of request.body) {
    if (size + chunk.length > bytes.length) return;
    bytes.set(chunk, size);
    size += chunk.length;
  }
  return JSON.parse(
    new TextDecoder("utf-8", { fatal: true }).decode(bytes.subarray(0, size)),
  );
}

export async function handle(request: Request) {
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (request.method !== "POST") return failure(405, "invalid_request");
  try {
    if (!await userId(request)) return failure(401, "unauthenticated");
    const body: unknown = await readBody(request).catch(() => null);
    if (!exactKeys(body, "teamId", "repositoryId", "instruction", "flow")) {
      return failure(400, "invalid_request");
    }
    const { teamId, repositoryId, instruction, flow } = body;
    if (
      typeof teamId !== "string" || !uuid.test(teamId) ||
      !positiveId(repositoryId) ||
      typeof instruction !== "string" || !instruction.trim() ||
      [...instruction].length > 800 ||
      /[\uD800-\uDFFF]/u.test(instruction) || instruction.includes("\0") ||
      !validFlow(flow)
    ) return failure(400, "invalid_request");

    const key = env("GEMINI_API_KEY").trim();
    if (!key) return failure(503, "unavailable");
    const model = Deno.env.get("WORKFLOW_AI_MODEL")?.trim() || "gemini-helium";
    if (!/^gemini-[a-z0-9.-]+$/.test(model)) return failure(503, "unavailable");
    // Reuse the original JWT for membership and quota. No database password
    // or service-role key is available to this worker.
    const quota = await fetch(
      env("SUPABASE_URL") + "/rest/v1/rpc/reserve_workflow_ai",
      {
        method: "POST",
        headers: {
          Authorization: request.headers.get("Authorization")!,
          apikey: env("SUPABASE_ANON_KEY"),
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          p_team_id: teamId,
          p_repository_id: repositoryId,
        }),
        redirect: "error",
        signal: AbortSignal.timeout(5000),
      },
    );
    if (!quota.ok) {
      await quota.body?.cancel();
      if (quota.status === 401) return failure(401, "unauthenticated");
      if (quota.status === 403) return failure(403, "forbidden");
      return failure(503, "unavailable");
    }
    const allowed = await quota.json();
    if (allowed === false) return failure(429, "rate_limited");
    if (allowed !== true) return failure(503, "unavailable");

    return await propose(key, model, instruction, flow).catch(() =>
      failure(502, "provider_error")
    );
  } catch {
    return failure(503, "unavailable");
  }
}

async function propose(
  key: string,
  model: string,
  instruction: string,
  flow: unknown,
) {
  // Use the fetch-based SDK entry point in the Deno Edge worker. Each
  // reserved edit authorizes exactly one provider request.
  const ai = new GoogleGenAI({
    apiKey: key,
    httpOptions: {
      timeout: 35000,
      retryOptions: { attempts: 1 },
      fetch: (url, init) => fetch(url, { ...init, redirect: "error" }),
    },
  });
  const result = await ai.models.generateContent({
    model,
    contents: JSON.stringify({ instruction, flow }),
    config: {
      systemInstruction: instructions,
      responseMimeType: "application/json",
      responseJsonSchema,
      thinkingConfig: { thinkingLevel: ThinkingLevel.MINIMAL },
      maxOutputTokens: 1200,
    },
  });
  const invalid = () => failure(502, "provider_error");
  if (result.promptFeedback?.blockReason) return failure(422, "unsupported");
  if (result.candidates?.length !== 1) return invalid();
  const [candidate] = result.candidates;
  if (candidate.finishReason === "SAFETY") return failure(422, "unsupported");
  if (
    candidate.finishReason !== "STOP" || candidate.content?.role !== "model"
  ) {
    return invalid();
  }
  const parts = candidate.content.parts?.filter((part) => !part.thought);
  if (parts?.length !== 1 || typeof parts[0].text !== "string") {
    return invalid();
  }
  const proposal: unknown = JSON.parse(parts[0].text);
  if (!exactKeys(proposal, "flow")) return invalid();
  if (proposal.flow === null) return failure(422, "unsupported");
  if (!validFlow(proposal.flow)) return invalid();
  return Response.json({ flow: proposal.flow }, { headers });
}

if (import.meta.main) Deno.serve(handle);
