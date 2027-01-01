-- Opaque object names only. Keep tombstones across team deletion until the
-- storage API has removed the bytes. No client can query these tables.
create table private.golden_requests (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null,
  user_id uuid not null,
  app_id bigint not null,
  repository_id bigint not null,
  installation_id bigint not null,
  full_name text not null,
  request_id text not null,
  package text not null,
  flutter text,
  job_id uuid unique references public.build_jobs on delete cascade,
  expires_at timestamptz not null default now() + interval '24 hours',
  unique (user_id, team_id, app_id, repository_id, request_id),
  foreign key (team_id, user_id) references public.team_members(team_id,user_id) on delete cascade
);
create table private.artifact_files (
  id uuid primary key default gen_random_uuid(),
  scope uuid not null,
  kind text not null check (kind in ('source','result','artifact')),
  name text not null,
  bytes integer not null check (bytes between 1 and 268435456),
  sha text not null check (sha ~ '^[a-f0-9]{64}$'),
  ready boolean not null default false,
  expires_at timestamptz not null,
  unique (scope,kind,name)
);
create index on private.artifact_files(expires_at);
alter table private.golden_requests enable row level security;
alter table private.artifact_files enable row level security;
alter table private.build_requests add column artifact_hash text unique
  check (artifact_hash ~ '^[a-f0-9]{64}$');

create view private.active_goldens as
  select g.* from private.golden_requests g
  join public.github_repositories r using(team_id,app_id,installation_id,repository_id,full_name)
  where r.host='github.com' and r.linux_ci and not r.needs_authorization
    and g.expires_at>clock_timestamp();

-- The CLI sends full snapshots. No checkout token or team secret ever enters a
-- golden VM. A retried start with the same input returns the original job.
create function private.golden_action(uid uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  team uuid := (p->>'teamId')::uuid;
  repo public.github_repositories;
  g private.golden_requests;
  f private.artifact_files;
  job uuid;
  state text;
  num bigint;
begin
  perform from public.teams where id=team for no key update;
  select r.* into repo from public.github_repositories r
    join public.team_members m using(team_id)
    where r.team_id=team and m.user_id=uid and lower(r.full_name)=lower(p->>'repository')
      and r.host='github.com' and r.linux_ci and not r.needs_authorization
    order by r.verified_at desc limit 1;
  if not found then raise insufficient_privilege; end if;
  if p->>'action'='prepare' then return jsonb_build_object('uid',uid,'base',null); end if;
  if p->>'action'='upload' then
    insert into private.golden_requests(team_id,user_id,app_id,repository_id,installation_id,full_name,
      request_id,package,flutter) values(team,uid,repo.app_id,repo.repository_id,repo.installation_id,
      repo.full_name,p->>'requestId',p->>'package',p->>'flutter') on conflict do nothing;
  end if;
  select * into g from private.active_goldens where team_id=team and user_id=uid
    and app_id=repo.app_id and repository_id=repo.repository_id and request_id=p->>'requestId';
  if not found then return '{"status":"EXPIRED"}'; end if;
  if p->>'action'='status' then
    select case status when 'succeeded' then 'SUCCESS' when 'failed' then 'FAILURE'
      else upper(status::text) end into state from public.build_jobs where id=g.job_id;
    if state='SUCCESS' then
      select * into f from private.artifact_files where scope=g.id and kind='result' and ready;
      if not found then state:='EXPIRED'; end if;
    end if;
    return jsonb_build_object('id',g.job_id,'status',coalesce(state,'EXPIRED'),'url',f.id);
  end if;
  if p->>'action'='upload' then
    insert into private.artifact_files(scope,kind,name,bytes,sha,expires_at)
    values(g.id,'source','source',(p->>'size')::integer,p->>'sha',g.expires_at) on conflict do nothing;
  end if;
  select * into f from private.artifact_files where scope=g.id and kind='source';
  if not found or g.package is distinct from p->>'package' or g.flutter is distinct from p->>'flutter'
    or f.sha is distinct from p->>'sha' or f.bytes is distinct from (p->>'size')::integer then
    raise unique_violation;
  end if;
  if p->>'action'='upload' then return jsonb_build_object('url',f.id); end if;
  if p->>'action'<>'start' or not f.ready then raise invalid_parameter_value; end if;
  if g.job_id is not null then return jsonb_build_object('id',g.job_id); end if;
  select greatest(coalesce(max(run_number),0)+1,
    (select first_number from private.build_number_floors where team_id=team))
    into num from public.build_jobs where team_id=team;
  job := private.enqueue_build(team,'[["genuineci-golden"]]');
  update public.build_jobs set run_number=num,repository_full_name=g.full_name,
    workflow_name='Update goldens' where id=job;
  update private.golden_requests set job_id=job where id=g.id;
  return jsonb_build_object('id',job);
end;
$$;

-- Recheck the installation and the build lease on every operation. No bearer
-- for fork PRs, arbitrary manual commands, setup steps or finished runs.
create view private.artifact_leases as
  select r.job_id,r.owner,r.run_id,r.artifact_hash,g.id golden,g.package,g.flutter,g.expires_at
  from private.build_requests r
    join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
    join public.build_runs u on u.id=r.run_id and u.job_id=j.id
    join public.build_steps s on s.run_id=u.id and s.status='running'
    left join private.active_goldens g on g.job_id=j.id and g.team_id=j.team_id
    left join private.github_builds b on b.job_id=j.id and b.machine=r.machine
    left join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
  where not r.recovering and r.deadline>clock_timestamp()
    and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
    and j.status='running' and j.cancel_requested_at is null and u.status='running'
    and ((g.id is not null and r.machine='linux-medium' and s.position=2)
      or (s.position=6 and not (e.source ? 'forkRepositoryId')
        and private.workflow_enabled(e,b.workflow_path,b.machine)
        and j.repository_full_name=e.full_name and j.head_sha=e.source->>'headSha'));
create function private.issue_artifacts(p_run uuid,p_owner uuid,p_hash text)
returns table(golden uuid,package text,flutter text)
language sql security definer set search_path = '' as $$
  update private.build_requests r set artifact_hash=p_hash from private.artifact_leases l
  where r.run_id=p_run and l.run_id=r.run_id and l.owner=p_owner and r.artifact_hash is null
    and p_hash ~ '^[a-f0-9]{64}$' returning l.golden,l.package,l.flutter;
$$;

-- Guest input: read only its own source or write a single immutable result.
-- Trusted repository workflows may upload up to 20 named artifacts per run.
create function private.guest_artifact(p_hash text,p_name text,p_bytes integer,p_sha text)
returns private.artifact_files language plpgsql security definer set search_path = '' as $$
declare
  l private.artifact_leases;
  f private.artifact_files;
  target uuid;
  category text;
  label text;
begin
  perform from private.build_requests where artifact_hash=p_hash for update;
  select * into l from private.artifact_leases where artifact_hash=p_hash;
  if not found then raise insufficient_privilege; end if;
  if l.golden is not null and p_name is null and p_bytes is null then
    select * into f from private.artifact_files where scope=l.golden and kind='source' and ready;
    if not found then raise insufficient_privilege; end if;
    return f;
  end if;
  if l.golden is not null and p_name is null and p_bytes between 1 and 67108864 then
    target:=l.golden; category:='result'; label:='result';
  elsif l.golden is null and p_bytes between 1 and 268435456
      and p_name ~ '^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$' then
    target:=l.run_id; category:='artifact'; label:=p_name;
  else raise insufficient_privilege;
  end if;
  select * into f from private.artifact_files where scope=target and kind=category and name=label;
  if found then
    if f.sha is distinct from p_sha or f.bytes<>p_bytes then raise unique_violation; end if;
    return f;
  end if;
  if (select count(*) from private.artifact_files where scope=target)>=20 then
    raise program_limit_exceeded;
  end if;
  insert into private.artifact_files(scope,kind,name,bytes,sha,expires_at)
  values(target,category,label,p_bytes,p_sha,coalesce(l.expires_at,now()+interval '14 days'))
  returning * into f;
  return f;
end;
$$;

-- Ordinary artifacts belong to the entire team. Private developer snapshots
-- and rendered results remain exclusive to the initiating user.
create function private.user_artifacts(uid uuid,p_run uuid,p_file uuid,writing boolean)
returns setof private.artifact_files language sql security definer set search_path = '' as $$
  select f.* from private.artifact_files f
  where f.expires_at>clock_timestamp() and (
    (not writing and f.ready and f.kind='artifact'
      and (f.id=p_file or f.scope=p_run)
      and exists(select from public.build_runs r join public.team_members m using(team_id)
        where r.id=f.scope and m.user_id=uid))
    or (f.id=p_file and exists(select from private.active_goldens g
      where g.id=f.scope and g.user_id=uid and
      ((writing and f.kind='source') or (not writing and f.kind='result' and f.ready
        and exists(select from public.build_jobs j where j.id=g.job_id and j.status='succeeded')))))
  );
$$;
create function private.complete_artifact(p_file uuid) returns void
language sql security definer set search_path = '' as $$
  update private.artifact_files set ready=true where id=p_file and expires_at>clock_timestamp();
$$;
create function private.expired_artifacts(removed uuid[]) returns setof uuid
language plpgsql security definer set search_path = '' as $$
begin
  delete from private.artifact_files where id=any(removed) and expires_at<=clock_timestamp();
  delete from private.golden_requests where id in (select id from private.golden_requests
    where expires_at<=clock_timestamp() limit 32);
  return query select id from private.artifact_files where expires_at<=clock_timestamp()
    order by expires_at limit 32;
end;
$$;

do $$
begin
  if not exists(select from pg_roles where rolname='genuineci_artifact_api') then
    create role genuineci_artifact_api nologin;
  end if;
end;
$$;
revoke all on private.golden_requests, private.artifact_files, private.active_goldens,
  private.artifact_leases from public,anon,authenticated,service_role;
revoke execute on function private.issue_artifacts(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function private.issue_artifacts(uuid,uuid,text) to genuineci_build_worker;
grant usage on schema private to genuineci_artifact_api;
revoke execute on function private.golden_action(uuid,jsonb),
  private.guest_artifact(text,text,integer,text),private.user_artifacts(uuid,uuid,uuid,boolean),
  private.complete_artifact(uuid),private.expired_artifacts(uuid[]) from public,anon,authenticated,service_role;
grant execute on function private.golden_action(uuid,jsonb),
  private.guest_artifact(text,text,integer,text),private.user_artifacts(uuid,uuid,uuid,boolean),
  private.complete_artifact(uuid),private.expired_artifacts(uuid[]) to genuineci_artifact_api;
grant genuineci_artifact_api to postgres with inherit false;
