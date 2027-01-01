-- A host can opt in once for an installation owner, or for all owners of
-- its dedicated App. Existing connections and explicit path lists win.
create table private.ci_on_connect (
  host text not null,
  app_id bigint not null check (app_id > 0),
  owner_id bigint check (owner_id > 0),
  macos boolean not null default false,
  unique nulls not distinct(host, app_id, owner_id)
);
revoke all on private.ci_on_connect from public, anon, authenticated, service_role;
alter table private.ci_on_connect enable row level security;

-- As with Linux, null means discover all eligible workflows. An empty
-- list (the default for macOS) runs none.
alter table public.github_repositories alter column macos_workflows drop not null;
create or replace function private.enroll_github_ci() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  approved text[];
  orchard boolean;
begin
  select linux_workflows into approved from private.github_ci_enrollments
    where host=new.host and app_id=new.app_id and team_id=new.team_id
      and owner_id=new.owner_id and repository_id=new.repository_id;
  if found then
    new.linux_ci := true;
    new.linux_workflows := approved;
    return new;
  end if;
  -- A repository reserved for a particular team or owner cannot fall
  -- through to the host default after an ownership change.
  if exists (select from private.github_ci_enrollments where host=new.host
    and app_id=new.app_id and repository_id=new.repository_id) then
    return new;
  end if;
  select macos into orchard from private.ci_on_connect
    where host=new.host and app_id=new.app_id
      and (owner_id=new.owner_id or owner_id is null)
    order by owner_id nulls last limit 1;
  if found then
    new.linux_ci := true;
    new.linux_workflows := null;
    if orchard then new.macos_workflows := null; end if;
  end if;
  return new;
end;
$$;

create or replace function private.workflow_enabled(e private.active_events, workflow text, machine text)
returns boolean language sql immutable set search_path = '' as $$
  select case
    when machine = 'macos-latest' then
      e.macos_workflows is null or workflow = any(e.macos_workflows)
    when machine in ('linux-medium','linux-large') then
      e.linux_workflows is null or workflow = any(e.linux_workflows)
    else false
  end;
$$;
