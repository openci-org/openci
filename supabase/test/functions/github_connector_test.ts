import { deepStrictEqual, equal, rejects } from "node:assert/strict";
import { database } from "../../functions/_shared/database.ts";

Deno.test("Only approved first connections enable CI, never renewals", async () => {
  equal(new URL(Deno.env.get("SUPABASE_DB_URL")!).hostname, "127.0.0.1");
  const sql = database(),
    connector = database(undefined, "genuineci_github_connector");
  const team = crypto.randomUUID(), user = crypto.randomUUID();
  const host = team + ".example.test", path = "openci/ci.dart";
  const connect = (id: number, installation = 3) =>
    connector`insert into public.github_repositories as current
      (host,app_id,team_id,installation_id,repository_id,owner_id,full_name,default_branch)
      values (${host},1,${team},${installation},${id},2,'org/repo','main')
      on conflict(host,app_id,repository_id) do update set
        installation_id=excluded.installation_id,full_name=excluded.full_name,
        default_branch=excluded.default_branch,needs_authorization=false,verified_at=now()
      where current.team_id=excluded.team_id and current.owner_id=excluded.owner_id
      returning 1`;
  const settings = async (id: number) => {
    const [row] =
      await sql`select linux_ci,linux_workflows,needs_authorization,installation_id::int
      from public.github_repositories where host=${host} and repository_id=${id}`;
    return row;
  };
  try {
    await sql`insert into auth.users(id) values (${user})`;
    await sql`insert into public.teams(id,name) values (${team},'Test')`;
    await sql`insert into public.team_members(team_id,user_id) values (${team},${user})`;
    await rejects(
      sql`insert into private.github_ci_enrollments
      values (${host},1,${team},2,4,'{}')`,
      { code: "23514" },
    );
    await sql`insert into private.github_ci_enrollments
      values (${host},1,${team},2,4,array[${path}]),(${host},1,${team},99,5,array[${path}])`;
    await sql`insert into private.ci_on_connect(host,app_id,owner_id)
      values (${host},1,2)`;
    // A scoped operator rule wins over a host-wide consent requirement.
    await sql`insert into private.ci_on_connect(host,app_id,macos,require_consent)
      values (${host},1,true,true)`;
    await connect(4);
    await connect(5);
    const initial = { needs_authorization: false, installation_id: 3 };
    deepStrictEqual(await settings(4), {
      ...initial,
      linux_ci: true,
      linux_workflows: [path],
    });
    deepStrictEqual(await settings(5), {
      ...initial,
      linux_ci: false,
      linux_workflows: null,
    });
    // A new connection needs no per-repository setting. The host chooses
    // which platforms are available; changing that policy is not retroactive.
    await connect(7);
    deepStrictEqual(await settings(7), {
      ...initial,
      linux_ci: true,
      linux_workflows: null,
    });
    await sql`update private.ci_on_connect set macos=true where host=${host}`;
    await connect(7, 9);
    await connect(8);
    const platforms =
      await sql`select macos_workflows from public.github_repositories
      where host=${host} and repository_id in (7,8) order by repository_id`;
    deepStrictEqual(platforms.map((p) => p.macos_workflows), [[], null]);
    await sql`delete from private.ci_on_connect where host=${host} and owner_id=2`;
    await rejects(connect(10), { code: "GC001" });
    await connect(7, 10);
    equal((await settings(7)).installation_id, 10);
    await sql`delete from private.ci_on_connect where host=${host}`;
    await connect(9);
    equal((await settings(9)).linux_ci, false);
    await rejects(connector`select * from private.ci_on_connect`, {
      code: "42501",
    });

    await sql`update public.github_repositories set linux_ci=false,needs_authorization=true
      where host=${host} and repository_id=4`;
    await sql`update private.github_ci_enrollments set linux_workflows=array['openci/other.dart']
      where host=${host}`;
    await connect(4, 6);
    deepStrictEqual(await settings(4), {
      linux_ci: false,
      linux_workflows: [path],
      needs_authorization: false,
      installation_id: 6,
    });
    await rejects(
      connector`select * from private.github_ci_enrollments limit 0`,
      { code: "42501" },
    );
    await rejects(
      connector`update public.github_repositories set needs_authorization=true where host=${host}`,
      { code: "42501" },
    );
    await rejects(
      connector`update public.github_repositories set linux_ci=true where host=${host}`,
      { code: "42501" },
    );
    await rejects(
      connector`update public.github_repositories set linux_workflows=null where host=${host}`,
      { code: "42501" },
    );
    await rejects(
      connector`select decrypted_secret from vault.decrypted_secrets limit 0`,
      { code: "42501" },
    );
  } finally {
    await sql`delete from private.ci_on_connect where host=${host}`;
    await sql`delete from public.teams where id=${team}`;
    await sql`delete from auth.users where id=${user}`;
    await Promise.all([sql.end(), connector.end()]);
  }
});
