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
