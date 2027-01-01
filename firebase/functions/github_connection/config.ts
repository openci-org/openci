export interface ConnectionConfig {
  apiBaseUrl: string;
  baseUrl: string;
  appId: string;
  clientId: string;
  clientSecret: string;
  callbackUrl: string;
  returnUrl: string;
  installationUrl?: string;
  isRetired: (ownerId: number, repositoryId: number) => boolean;
}

// Also used by Functions CD before deployment. The planner enforces the same
// rules against signed webhook data, including events already in its queue.
export function retiredRepositories(env: NodeJS.ProcessEnv) {
  const all = env.OPENCI_GENUINECI_CUTOVER === "retired";
  const configured = env.OPENCI_GENUINECI_RETIRED_REPOSITORIES;
  const owners = new Map<number, number>();
  if (configured) {
    for (const pair of configured.split(",")) {
      const ids = pair.split("/");
      if (
        all ||
        ids.length !== 2 ||
        ids.some((id) => !/^[1-9][0-9]{0,15}$/.test(id) || !Number.isSafeInteger(Number(id))) ||
        owners.has(Number(ids[1]))
      )
        throw new Error("Invalid OPENCI_GENUINECI_RETIRED_REPOSITORIES");
      owners.set(Number(ids[1]), Number(ids[0]));
    }
  }
  return (ownerId: number, repositoryId: number) => all || owners.get(repositoryId) === ownerId;
}

function endpoint(value: string): URL {
  const url = new URL(value);
  if (
    !["https:", "http:"].includes(url.protocol) ||
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    (url.protocol === "http:" && !["localhost", "127.0.0.1", "[::1]"].includes(url.hostname))
  )
    throw new Error("Invalid GitHub connection endpoint");
  return url;
}

export function connectionConfig(env: NodeJS.ProcessEnv): ConnectionConfig {
  const required = (name: string): string => {
    const value = env[name]?.trim();
    if (!value) throw new Error("GitHub connection is not configured");
    return value;
  };
  const api = endpoint(env.GITHUB_API_BASE_URL?.trim() || "https://api.github.com");
  api.pathname = api.pathname.replace(/\/+$/, "");
  const apiBaseUrl = api.toString().replace(/\/$/, "");
  const baseUrl =
    apiBaseUrl === "https://api.github.com"
      ? "https://github.com"
      : apiBaseUrl.endsWith("/api/v3")
        ? apiBaseUrl.slice(0, -7)
        : (() => {
            throw new Error("GitHub Enterprise API must end in /api/v3");
          })();
  const appId = required("GITHUB_APP_ID");
  if (!/^[1-9][0-9]*$/.test(appId)) throw new Error("Invalid GitHub App ID");
  const installationUrl = env.GITHUB_APP_INSTALLATION_URL?.trim();
  if (installationUrl) {
    const install = endpoint(installationUrl);
    const prefix = new URL(baseUrl).pathname.replace(/\/$/, "");
    const appPaths = apiBaseUrl === "https://api.github.com" ? ["apps"] : ["apps", "github-apps"];
    if (
      install.origin !== new URL(baseUrl).origin ||
      !appPaths.some((segment) => install.pathname.startsWith(`${prefix}/${segment}/`))
    )
      throw new Error("Installation link must belong to the configured GitHub host");
  }
  return {
    apiBaseUrl,
    baseUrl,
    isRetired:
      (env.GCLOUD_PROJECT ?? env.GOOGLE_CLOUD_PROJECT) === "openci-b1b91" &&
      (env.GITHUB_API_BASE_URL ?? apiBaseUrl) === "https://api.github.com" &&
      (env.GITHUB_BASE_URL ?? baseUrl) === "https://github.com"
        ? retiredRepositories(env)
        : () => false,
    appId,
    clientId: required("GITHUB_APP_CLIENT_ID"),
    clientSecret: required("GITHUB_APP_CLIENT_SECRET"),
    callbackUrl: endpoint(required("GITHUB_OAUTH_REDIRECT_URI")).toString(),
    returnUrl: endpoint(required("GITHUB_CONNECTION_RETURN_URL")).toString(),
    ...(installationUrl ? { installationUrl } : {}),
  };
}

export function authorizationUrl(
  config: ConnectionConfig,
  state: string,
  challenge: string,
): string {
  const url = new URL(`${config.baseUrl}/login/oauth/authorize`);
  url.search = new URLSearchParams({
    client_id: config.clientId,
    redirect_uri: config.callbackUrl,
    state,
    code_challenge: challenge,
    code_challenge_method: "S256",
  }).toString();
  return url.toString();
}
