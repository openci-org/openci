import postgres from "postgres";

export function env(name: string) {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing " + name);
  return value;
}

export function database() {
  return postgres(env("SUPABASE_DB_URL"), {
    prepare: false,
    max: 2,
    idle_timeout: 10,
    connect_timeout: 5,
  });
}

export function githubApp() {
  const api = new URL(
    Deno.env.get("GITHUB_API_BASE_URL") || "https://api.github.com",
  );
  const web = api.host === "api.github.com" ? "https://github.com" : api.origin;
  const appId = env("GITHUB_APP_ID");
  if (api.protocol !== "https:" || !/^\d+$/.test(appId)) {
    throw new Error("Invalid GitHub configuration");
  }
  return {
    api: api.href.replace(/\/$/, ""),
    web,
    host: new URL(web).host,
    appId,
  };
}

export function positiveId(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value > 0;
}
