-- The worker gives only the final workflow a single-run bearer. Keep its hash
-- on the lease so cleanup removes access without a separate expiry task.
alter table private.build_requests
  add column cache_hash text unique check (cache_hash ~ '^[a-f0-9]{64}$'),
  add column cache_scope text;

-- Only verified same-repository PRs reach the scheduler with a base SHA.
-- Unrestricted Linux CI is deliberately not an opt-in to sharing native code.
create view private.cache_leases as
  select r.job_id,r.run_id,r.owner,r.cache_hash,r.cache_scope,r.team_id,r.machine,
    e.host,e.app_id,e.installation_id,e.repository_id,e.received_at,
    b.workflow_path,b.flutter_version,j.branch
  from private.build_requests r
    join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
    join public.build_runs u on u.id=r.run_id and u.job_id=j.id
    join public.build_steps s on s.run_id=r.run_id and s.position=6
    join private.github_builds b on b.job_id=j.id and b.machine=r.machine
    join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
  where not r.recovering and r.deadline>clock_timestamp()
    and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
    and j.status='running' and j.cancel_requested_at is null
    and u.status='running' and s.status='running'
    and j.repository_full_name=e.full_name and j.branch=e.source->>'branch'
    and j.head_sha=e.source->>'headSha' and j.pull_request_number::text=e.source->>'pullNumber'
    and b.base_sha is not null and (r.machine='macos-latest' or e.linux_workflows is not null)
    and private.workflow_enabled(e,b.workflow_path,b.machine);
revoke all on private.cache_leases from public, anon, authenticated, service_role;

-- Issue in the same snapshot as build_secrets. Capture secret versions once
-- so a mid-build rotation cannot move an upload to the next generation.
create function private.issue_build_cache(p_job uuid, p_run uuid, p_owner uuid, p_hash text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update private.build_requests r set cache_hash=p_hash,
    cache_scope=encode(sha256(convert_to(jsonb_build_array(
      l.team_id,l.host,l.app_id,l.installation_id,l.repository_id,l.branch,
      l.workflow_path,l.machine,l.flutter_version,
      (select jsonb_agg(jsonb_build_array(s.id,s.name,extract(epoch from s.updated_at)) order by s.id)
        from public.team_secrets s join private.team_secret_values v on v.secret_id=s.id
        where s.team_id=l.team_id and s.updated_at<=l.received_at)
    )::text,'UTF8')),'hex')
  from private.cache_leases l
  where l.job_id=p_job and l.run_id=p_run and l.owner=p_owner
    and r.job_id=l.job_id and r.cache_hash is null and p_hash ~ '^[a-f0-9]{64}$';
  return found;
end;
$$;

create function private.lookup_build_cache(p_hash text)
returns table(scope text, platform text)
language sql security definer set search_path = '' as $$
  select cache_scope,case when machine='macos-latest' then 'ios' else 'android' end
  from private.cache_leases where cache_hash=p_hash;
$$;

do $$
begin
  if not exists (select from pg_roles where rolname='genuineci_cache_reader') then
    create role genuineci_cache_reader nologin;
  end if;
end;
$$;
revoke execute on function private.issue_build_cache(uuid,uuid,uuid,text),
  private.lookup_build_cache(text) from public, anon, authenticated, service_role;
grant execute on function private.issue_build_cache(uuid,uuid,uuid,text) to genuineci_build_worker;
grant usage on schema private to genuineci_cache_reader;
grant execute on function private.lookup_build_cache(text) to genuineci_cache_reader;
grant genuineci_cache_reader to postgres with inherit false;
