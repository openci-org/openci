import { env, githubApp, positiveId } from "../_shared/github.ts";

export type Repository = {
  installationId: number;
  repositoryId: number;
  ownerId: number;
  fullName: string;
  defaultBranch: string;
};

export class Failure extends Error {
  constructor(readonly status: number) {
    super();
  }
}

function callback() {
  return env("GITHUB_OAUTH_REDIRECT_URI");
}

// Keep the browser in the original click handler (including on mobile Web).
// Neither the authorization server nor either return target is client-supplied.
export function authorize(url: URL) {
  if (url.pathname.endsWith("/settings")) {
    return new URL(
      "/apps/" + encodeURIComponent(env("GITHUB_APP_SLUG")) +
        "/installations/new",
      githubApp().web,
    );
  }
  const query = url.searchParams;
  const state = query.get("state") ?? "";
  if (
    !/^[wn]-[a-zA-Z0-9_-]{43}$/.test(state) ||
    query.getAll("state").length !== 1
  ) {
    throw new Failure(400);
  }
  if (url.pathname.endsWith("/authorize")) {
    const challenge = query.get("code_challenge") ?? "";
    if (!/^[a-zA-Z0-9_-]{43}$/.test(challenge)) throw new Failure(400);
    const login = new URL("/login/oauth/authorize", githubApp().web);
    login.search = new URLSearchParams({
      client_id: env("GITHUB_APP_CLIENT_ID"),
      redirect_uri: callback(),
      state,
      code_challenge: challenge,
      code_challenge_method: "S256",
      prompt: "select_account",
    }).toString();
    return login;
  }
  if (!url.pathname.endsWith("/callback")) throw new Failure(404);
  const code = query.get("code");
  const result = new URLSearchParams({ state });
  if (query.has("error")) result.set("error", "denied");
  else if (code && code.length <= 512 && query.getAll("code").length === 1) {
    result.set("code", code);
  } else throw new Failure(400);
  const destination = state.startsWith("w-")
    ? new URL("/github-auth.html", env("GITHUB_DASHBOARD_URL"))
    : new URL("genuineci://github-auth");
  destination.hash = result.toString();
  return destination;
}

export async function exchange(code: string, verifier: string) {
  if (!code || code.length > 512 || !/^[a-zA-Z0-9_-]{43}$/.test(verifier)) {
    throw new Failure(400);
  }
  const response = await fetch(githubApp().web + "/login/oauth/access_token", {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(10000),
    headers: { Accept: "application/json" },
    body: new URLSearchParams({
      client_id: env("GITHUB_APP_CLIENT_ID"),
      client_secret: env("GITHUB_APP_CLIENT_SECRET"),
      redirect_uri: callback(),
      code,
      code_verifier: verifier,
    }),
  });
  if (!response.ok) throw new Failure(502);
  const token = await response.json();
  if (
    token.error || token.token_type?.toLowerCase() !== "bearer" ||
    typeof token.access_token !== "string" || !token.access_token
  ) throw new Failure(403);
  return token.access_token as string;
}

async function pages(
  token: string,
  path: string,
  key: "installations" | "repositories",
) {
  const result = [];
  for (let page = 1; page <= 10; page++) {
    const response = await fetch(
      githubApp().api + path + "?per_page=100&page=" + page,
      {
        headers: {
          Authorization: "Bearer " + token,
          Accept: "application/vnd.github+json",
        },
        redirect: "error",
        signal: AbortSignal.timeout(10000),
      },
    );
    if (response.status === 404 && key === "repositories") return [];
    if (!response.ok) throw new Failure(response.status === 401 ? 403 : 502);
    const data = await response.json();
    if (!Array.isArray(data[key]) || !Number.isSafeInteger(data.total_count)) {
      throw new Failure(502);
    }
    result.push(...data[key]);
    if (result.length === data.total_count) return result;
    if (!data[key].length || result.length > data.total_count) break;
  }
  throw new Failure(502);
}

export async function candidates(token: string) {
  const { appId, migration } = githubApp();
  const result: Repository[] = [];
  for (
    const app of await pages(token, "/user/installations", "installations")
  ) {
    if (
      String(app.app_id) !== appId || app.suspended_at !== null ||
      !positiveId(app.id) || !positiveId(app.account?.id) ||
      app.id === migration?.installationId
    ) continue;
    const path = "/user/installations/" + app.id + "/repositories";
    for (const repo of await pages(token, path, "repositories")) {
      if (
        repo.id === migration?.repositoryId ||
        repo.permissions?.push !== true || repo.archived || repo.disabled ||
        repo.owner?.id !== app.account.id || !positiveId(repo.id) ||
        typeof repo.full_name !== "string" || !repo.full_name ||
        typeof repo.default_branch !== "string" || !repo.default_branch
      ) continue;
      if (result.length >= 1000) throw new Failure(502);
      result.push({
        repositoryId: repo.id,
        installationId: app.id,
        ownerId: app.account.id,
        fullName: repo.full_name,
        defaultBranch: repo.default_branch,
      });
    }
  }
  return result;
}
