import postgres from "postgres";

export function env(name: string) {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing " + name);
  return value;
}

export function database(url = env("SUPABASE_DB_URL"), role?: string) {
  return postgres(url, {
    connection: role ? { role } : {},
    prepare: false,
    max: 2,
    idle_timeout: 10,
    connect_timeout: 5,
  });
}
