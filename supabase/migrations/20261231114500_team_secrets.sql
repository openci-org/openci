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
  vault_id uuid not null unique references vault.secrets,
  value_bytes integer not null,
  mask_count integer not null
);
alter table private.team_secret_values enable row level security;
revoke all on private.team_secret_values from public, anon, authenticated, service_role;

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
  masks integer;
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
  else
    update public.team_secrets set name=p_name,updated_at=clock_timestamp()
      where team_id=p_team and id=p_id;
    if not found then raise insufficient_privilege; end if;
    if coalesce(p_value,'')='' then return p_id; end if;
  end if;

  -- A single oversized team would break every workflow. Reserve up to five
  -- representations per value plus each distinct line, under the team lock.
  select 5 + count(distinct line) into masks
    from regexp_split_to_table(p_value, E'[\r\n]+') as line
    where line<>'' and line<>p_value;
  if exists (
    select from public.team_secrets s join private.team_secret_values v on s.id=v.secret_id
    where s.team_id=p_team and s.id<>p_id
    having count(*) >= 64 or coalesce(sum(v.value_bytes),0)+octet_length(p_value)>262144
      or coalesce(sum(v.mask_count),0)+masks>1024
  ) then raise exception 'team_limit' using errcode='54000'; end if;

  if p_action='create' then
    insert into private.team_secret_values(secret_id,vault_id,value_bytes,mask_count)
      values(p_id,vault.create_secret(p_value),octet_length(p_value),masks);
  else
    update private.team_secret_values set value_bytes=octet_length(p_value),mask_count=masks
      where secret_id=p_id returning vault_id into strict target;
    perform vault.update_secret(target,p_value);
  end if;
  return p_id;
end;
$$;

-- Signed webhooks and GitHub discovery both exclude forks. Every linked
-- repository shares its team's keys, but only the live worker can read them.
create function private.build_secrets(p_job uuid, p_run uuid, p_owner uuid)
returns table(name text, value text)
language sql security definer set search_path = '' as $$
  select s.name, v.decrypted_secret from private.build_requests r
    join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
    join private.github_builds b on b.job_id=j.id
    join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
    join public.team_secrets s on s.team_id=e.team_id
    join private.team_secret_values sv on sv.secret_id=s.id
    join vault.decrypted_secrets v on v.id=sv.vault_id
  where r.job_id=p_job and r.run_id=p_run and r.owner=p_owner and not r.recovering
    and r.deadline>clock_timestamp() and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
    and j.status='running' and j.cancel_requested_at is null
    and (e.linux_workflows is null or b.workflow_path=any(e.linux_workflows))
    -- A stale delivery or retry cannot acquire a newly added or rotated value.
    and s.updated_at<=e.received_at
    and j.repository_full_name=e.full_name and j.branch=e.source->>'branch'
    and j.head_sha=e.source->>'headSha'
    and ((j.pull_request_number is null and e.source->>'pullNumber' is null
            and b.checkout_sha=j.head_sha)
      or (j.pull_request_number::text=e.source->>'pullNumber' and b.base_sha is not null));
$$;
revoke execute on function private.drop_vault_secret(),
  private.manage_team_secret(uuid,uuid,text,uuid,text,text),
  private.build_secrets(uuid,uuid,uuid) from public, anon, authenticated, service_role;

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
grant execute on function private.build_secrets(uuid,uuid,uuid)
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
