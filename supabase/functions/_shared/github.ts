import { env } from "./database.ts";
export { database, env } from "./database.ts";

// One existing installation may keep delivering while the primary App
// handles OAuth. All four fields are operator settings, never request input.
function migrationScope(primary: string) {
  const scope = Deno.env.get("GITHUB_MIGRATION_APP");
  if (!scope) return;
  const [appId, installation, repository, teamId, extra] = scope.split(":");
  if (
    extra !== undefined || appId === primary ||
    ![appId, installation, repository].every((v) =>
      /^[1-9]\d*$/.test(v) && positiveId(Number(v))
    ) ||
    !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(teamId)
  ) throw new Error("Invalid GitHub migration scope");
  return {
    appId,
    installationId: Number(installation),
    repositoryId: Number(repository),
    teamId,
  };
}

export function githubApp() {
  const api = new URL(
    Deno.env.get("GITHUB_API_BASE_URL") || "https://api.github.com",
  );
  const web = api.host === "api.github.com" ? "https://github.com" : api.origin;
  const appId = env("GITHUB_APP_ID");
  if (api.protocol !== "https:" || !/^[1-9]\d*$/.test(appId)) {
    throw new Error("Invalid GitHub configuration");
  }
  return {
    api: api.href.replace(/\/$/, ""),
    web,
    host: new URL(web).host,
    appId,
    migration: migrationScope(appId),
  };
}

// A migrated repository is exclusive to the pinned installation, even if
// the primary App is also installed on it. Never fall back to a different key.
export function permitsBuild(repo: {
  appId: string;
  teamId: string;
  repositoryId: number;
  installationId: number;
}) {
  const { appId, migration } = githubApp();
  if (migration && repo.repositoryId === migration.repositoryId) {
    return repo.appId === migration.appId &&
      repo.installationId === migration.installationId &&
      repo.teamId === migration.teamId;
  }
  return repo.appId === appId &&
    repo.installationId !== migration?.installationId;
}

export function positiveId(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value > 0;
}
