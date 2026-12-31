-- Only the GitHub App function assumes this role. It verifies the caller's
-- team membership and rechecks repository access before each confirmation.
do $$ begin
  if not exists (select from pg_roles where rolname='genuineci_github_connector') then
    create role genuineci_github_connector nologin;
  end if;
end $$;
grant genuineci_github_connector to postgres with inherit false;
grant usage on schema public, private, extensions to genuineci_github_connector;
grant execute on function extensions.digest(text,text), extensions.pgp_sym_encrypt(text,text),
  extensions.pgp_sym_decrypt(bytea,text) to genuineci_github_connector;
grant select(team_id,user_id) on public.team_members to genuineci_github_connector;
create policy connector_members on public.team_members for select
  to genuineci_github_connector using (true);

-- The membership FK invalidates sessions on removal. The connector must also
-- see expired sessions to delete them, but cannot extend their lifetime.
grant select, delete, insert(key_hash,user_id,team_id,host,app_id,renew_id,credential)
  on private.github_authorizations to genuineci_github_connector;
create policy connector_sessions on private.github_authorizations
  to genuineci_github_connector using (true) with check (octet_length(key_hash)=32);

-- Cross-team claim checks require visibility of existing repository keys.
-- Neither the owner, team nor CI settings can be changed by the connector.
grant select(host,app_id,team_id,installation_id,repository_id,owner_id,full_name,default_branch),
  insert(host,app_id,team_id,installation_id,repository_id,owner_id,full_name,default_branch),
  update(installation_id,full_name,default_branch,needs_authorization,verified_at)
  on public.github_repositories to genuineci_github_connector;
create policy connector_repos on public.github_repositories
  to genuineci_github_connector using (true) with check (
    not needs_authorization and exists (
      select from public.team_members m where m.team_id=github_repositories.team_id
    )
  );

-- Provision before the first Dashboard connection. Never allow a null list
-- (all workflows) or an empty path. Later edits do not modify live settings.
create table private.github_ci_enrollments (
  host text not null,
  app_id bigint not null,
  team_id uuid not null references public.teams on delete cascade,
  owner_id bigint not null,
  repository_id bigint not null,
  linux_workflows text[] not null check (
    cardinality(linux_workflows)>0 and array_ndims(linux_workflows)=1
    and array_position(linux_workflows,null) is null and ''<>all(linux_workflows)
  ),
  primary key(host,app_id,team_id,owner_id,repository_id)
);
alter table private.github_ci_enrollments enable row level security;
revoke all on private.github_ci_enrollments from public, anon, authenticated, service_role;

create function private.enroll_github_ci() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  approved text[];
begin
  select linux_workflows into approved from private.github_ci_enrollments
    where host=new.host and app_id=new.app_id and team_id=new.team_id
      and owner_id=new.owner_id and repository_id=new.repository_id;
  if found then
    new.linux_ci := true;
    new.linux_workflows := approved;
  end if;
  return new;
end;
$$;
revoke execute on function private.enroll_github_ci() from public, anon, authenticated, service_role;
-- ON CONFLICT updates only connection metadata, never these proposed flags.
create trigger enroll_github_ci before insert on public.github_repositories
  for each row when (current_user='genuineci_github_connector')
  execute function private.enroll_github_ci();
