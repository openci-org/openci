import { env } from "./database.ts";
export { database, env } from "./database.ts";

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
