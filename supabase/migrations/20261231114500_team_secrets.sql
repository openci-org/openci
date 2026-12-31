create extension if not exists supabase_vault with schema vault;

-- The dashboard can list metadata, never a Vault reference or a value.
create table public.team_secrets (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams on delete cascade,
  name text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(team_id, name)
);
alter table public.team_secrets enable row level security;
revoke all on public.team_secrets from public, anon, authenticated;
grant select on public.team_secrets to authenticated;
create policy member_read on public.team_secrets for select to authenticated
  using (team_id in (select team_id from public.team_members where user_id = (select auth.uid())));

create table private.team_secret_values (
  secret_id uuid primary key references public.team_secrets on delete cascade,
  vault_id uuid not null unique references vault.secrets
);

-- Operators grant each key to an exact workflow and branch. There is no
-- implicit grant for the rest of a team or for a replacement installation.
create table private.workflow_secret_grants (
  secret_id uuid not null references public.team_secrets on delete cascade,
  host text not null,
  app_id bigint not null,
  repository_id bigint not null,
  installation_id bigint not null,
  workflow_path text not null,
  branch text not null check (branch <> ''),
  event text not null check (event in ('push','pull_request')),
  granted_at timestamptz not null default clock_timestamp(),
  foreign key (host, app_id, repository_id) references public.github_repositories on delete cascade,
  primary key(secret_id, host, app_id, repository_id, installation_id, workflow_path, branch, event)
);
alter table private.team_secret_values enable row level security;
alter table private.workflow_secret_grants enable row level security;
revoke all on private.team_secret_values, private.workflow_secret_grants
  from public, anon, authenticated, service_role;

-- Also runs for cascades from team deletion. The reference has already gone.
create function private.drop_vault_secret() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from vault.secrets where id = old.vault_id;
  return old;
end;
$$;
create trigger drop_vault_secret after delete on private.team_secret_values
  for each row execute function private.drop_vault_secret();

-- Only the write endpoint supplies the identity, verified with Supabase Auth.
-- Metadata and ciphertext are always changed in one database transaction.
create function private.manage_team_secret(
  p_user uuid, p_team uuid, p_action text, p_id uuid, p_name text, p_value text
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  target uuid;
begin
  perform 1 from public.teams where id = p_team for no key update;
  if not exists (select from public.team_members where team_id=p_team and user_id=p_user)
    then raise insufficient_privilege; end if;

  if p_action = 'delete' then
    delete from public.team_secrets where team_id=p_team and id=p_id;
    if not found then raise insufficient_privilege; end if;
    return p_id;
  end if;
  if p_action is null or p_action not in ('create','update') or
     (p_action = 'create') <> (p_id is null)
    then raise exception 'invalid_request' using errcode='22023'; end if;
  if p_name is null or p_name !~ '^[A-Za-z_][A-Za-z0-9_.-]{0,254}$'
      or p_name ~* '^(OPENCI(?!_GENERATED_)|LOKI|LD|DYLD|BASH|GIT|INCUS|DART|FLUTTER|FVM|ANDROID|XDG|GRADLE|NODE|NPM|JAVA)_'
      or upper(p_name) in ('PATH','HOME','USER','SHELL','LANG','ENV','IFS','SHELLOPTS',
        'BASHOPTS','CDPATH','CI','CLASSPATH','TMPDIR','JDK_JAVA_OPTIONS','_JAVA_OPTIONS',
        'PUB_CACHE','PUB_HOSTED_URL','RUBYOPT','PYTHONPATH','PYTHONHOME','ZDOTDIR')
    then raise exception 'invalid_name' using errcode='22023'; end if;
  if octet_length(p_value) > 65536 or (p_action='create' and coalesce(p_value,'')='')
    then raise exception 'invalid_value' using errcode='22023'; end if;

  if p_action='create' then
    insert into public.team_secrets(team_id,name) values(p_team,p_name) returning id into p_id;
    insert into private.team_secret_values(secret_id,vault_id)
      values(p_id,vault.create_secret(p_value));
  else
    -- Do not silently transfer an approved environment binding on a rename.
    delete from private.workflow_secret_grants g using public.team_secrets s
      where g.secret_id=s.id and s.team_id=p_team and s.id=p_id and s.name<>p_name;
    update public.team_secrets set name=p_name,updated_at=clock_timestamp()
      where team_id=p_team and id=p_id;
    if not found then raise insufficient_privilege; end if;
    if coalesce(p_value,'')<>'' then
      select vault_id into strict target from private.team_secret_values where secret_id=p_id;
      perform vault.update_secret(target,p_value);
    end if;
  end if;
  return p_id;
end;
$$;

-- Request IDs, team, source and grants must all agree with the live lease.
-- A stale retry cannot gain access to keys granted after its original delivery.
create function private.build_secrets(
  p_job uuid, p_run uuid, p_owner uuid, p_protected boolean default false
) returns table(name text, value text)
language plpgsql security definer set search_path = '' as $$
declare
  item record;
  total integer := 0;
  keys integer := 0;
begin
  for item in
    select s.name, v.vault_id from private.build_requests r
      join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
      join private.github_builds b on b.job_id=j.id
      join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
      join private.workflow_secret_grants g on g.host=e.host and g.app_id=e.app_id
        and g.repository_id=e.repository_id and g.installation_id=e.installation_id
        and g.workflow_path=b.workflow_path and g.branch=e.source->>'branch'
      join public.team_secrets s on s.id=g.secret_id and s.team_id=e.team_id
      join private.team_secret_values v on v.secret_id=s.id
    where r.job_id=p_job and r.run_id=p_run and r.owner=p_owner and not r.recovering
      and r.deadline>clock_timestamp() and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
      and j.status='running' and j.cancel_requested_at is null
      and (e.linux_workflows is null or b.workflow_path=any(e.linux_workflows))
      and g.granted_at<=e.received_at and s.updated_at<=e.received_at
      and j.head_sha=e.source->>'headSha'
      and ((g.event='push' and p_protected and j.pull_request_number is null
              and e.source->>'pullNumber' is null and b.checkout_sha=j.head_sha)
        or (g.event='pull_request' and j.pull_request_number is not null
              and j.pull_request_number::text=e.source->>'pullNumber' and b.base_sha is not null))
  loop
    name := item.name;
    select decrypted_secret into strict value from vault.decrypted_secrets where id=item.vault_id;
    total := total + octet_length(value);
    keys := keys + 1;
    if total > 262144 or keys > 64 then raise exception 'workflow secret limit exceeded'; end if;
    return next;
  end loop;
end;
$$;
revoke execute on function private.drop_vault_secret(),
  private.manage_team_secret(uuid,uuid,text,uuid,text,text),
  private.build_secrets(uuid,uuid,uuid,boolean) from public, anon, authenticated, service_role;

-- Provision separate login credentials outside migrations. Neither group
-- has direct Vault access, and the writer cannot call the resolver.
do $$ begin
  if not exists (select from pg_roles where rolname='genuineci_secret_writer') then
    create role genuineci_secret_writer nologin;
  end if;
  if not exists (select from pg_roles where rolname='genuineci_build_worker') then
    create role genuineci_build_worker nologin;
  end if;
end $$;
grant usage on schema private to genuineci_secret_writer, genuineci_build_worker;
grant execute on function private.manage_team_secret(uuid,uuid,text,uuid,text,text)
  to genuineci_secret_writer;
grant execute on function private.build_secrets(uuid,uuid,uuid,boolean)
  to genuineci_build_worker;

-- The existing worker can claim via a one-use dispatch token and finalize
-- runs without being given the scheduler's administrative DB credential.
alter function private.claim_build(uuid) security definer;
grant execute on function private.claim_build(uuid) to genuineci_build_worker;
grant usage on schema pgmq to genuineci_build_worker;
grant execute on function pgmq.delete(text,bigint) to genuineci_build_worker;
grant select,delete on pgmq.q_genuineci_builds to genuineci_build_worker;
grant select on private.active_events, private.github_builds to genuineci_build_worker;
grant select(job_id,team_id,run_id,recovering,deadline,message_id),update(heartbeat_at),delete
  on private.build_requests to genuineci_build_worker;
grant select,update(status,finished_at) on public.build_jobs, public.build_runs to genuineci_build_worker;
grant select,insert,update(status,finished_at,exit_code) on public.build_steps to genuineci_build_worker;
grant insert on public.build_log_chunks to genuineci_build_worker;
create policy worker_read on private.github_builds for select to genuineci_build_worker using (true);
create policy worker_run on private.build_requests to genuineci_build_worker using (true);
create policy worker_run on public.build_jobs to genuineci_build_worker using (true);
create policy worker_run on public.build_runs to genuineci_build_worker using (true);
create policy worker_run on public.build_steps to genuineci_build_worker using (true);
create policy worker_log on public.build_log_chunks for insert to genuineci_build_worker with check (true);
-- Local CLI functions connect as postgres. Require an explicit role switch.
grant genuineci_secret_writer, genuineci_build_worker to postgres with inherit false;
