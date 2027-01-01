-- Redeliveries may use another delivery ID. Never run the same publication twice.
create unique index github_release_once on private.github_events
  (host,app_id,repository_id,(source->>'releaseId')) where source ? 'releaseId';

alter table private.github_builds add column preview jsonb;
grant update(preview) on private.github_builds to genuineci_build_worker;
create policy worker_preview on private.github_builds for update to genuineci_build_worker
  using (preview is null) with check (preview is not null);

-- Optional restrictions follow the secret across renames. Keep normal team
-- secrets shared, but limit signing and publication credentials to their jobs.
create table private.delivery_secrets (
  secret_id uuid primary key references public.team_secrets on delete cascade,
  host text not null,
  app_id bigint not null,
  repository_id bigint not null,
  workflows text[] not null,
  event text not null check (event in ('hosting','release')),
  production_branch text,
  check ((event='hosting') = (production_branch is not null))
);
revoke all on private.delivery_secrets from public,anon,authenticated,service_role;
alter table private.delivery_secrets enable row level security;

create or replace function private.build_secrets(p_job uuid, p_run uuid, p_owner uuid)
returns table(name text, value text)
language sql security definer set search_path = '' as $$
  select s.name, v.decrypted_secret from private.build_requests r
    join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
    join private.github_builds b on b.job_id=j.id
    join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
    join public.team_secrets s on s.team_id=e.team_id
    join private.team_secret_values sv on sv.secret_id=s.id
    join vault.decrypted_secrets v on v.id=sv.vault_id
    left join private.delivery_secrets d on d.secret_id=s.id
  where r.job_id=p_job and r.run_id=p_run and r.owner=p_owner and not r.recovering
    and r.deadline>clock_timestamp() and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
    and j.status='running' and j.cancel_requested_at is null
    and b.machine=r.machine and private.workflow_enabled(e,b.workflow_path,b.machine)
    -- A stale delivery or retry cannot acquire a newly added or rotated value.
    and s.updated_at<=e.received_at
    and not (e.source ? 'forkRepositoryId')
    and (d.secret_id is null or (d.host=e.host and d.app_id=e.app_id and d.repository_id=e.repository_id
      and b.workflow_path=any(d.workflows) and case d.event
        when 'release' then e.source->>'releaseId' is not null and j.pull_request_number is null
        when 'hosting' then not (e.source ? 'releaseId') and
          (j.pull_request_number is not null or j.branch=d.production_branch)
        else false end))
    and j.repository_full_name=e.full_name and j.branch=e.source->>'branch'
    and j.head_sha=e.source->>'headSha'
    and ((j.pull_request_number is null and e.source->>'pullNumber' is null
            and b.checkout_sha=j.head_sha)
      or (j.pull_request_number::text=e.source->>'pullNumber' and b.base_sha is not null));
$$;

create or replace view private.cache_leases as
  select r.job_id,r.run_id,r.owner,r.cache_hash,r.cache_scope,r.team_id,r.machine,
    e.host,e.app_id,e.installation_id,e.repository_id,e.received_at,
    b.workflow_path,b.flutter_version,j.branch
  from private.build_requests r
    join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
    join public.build_runs u on u.id=r.run_id and u.job_id=j.id
    join public.build_steps s on s.run_id=r.run_id and s.position=6
    join private.github_builds b on b.job_id=j.id and b.machine=r.machine
    join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
  where not (e.source ? 'forkRepositoryId') and not r.recovering and r.deadline>clock_timestamp()
    and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
    and j.status='running' and j.cancel_requested_at is null
    and u.status='running' and s.status='running'
    and j.repository_full_name=e.full_name and j.branch=e.source->>'branch'
    and j.head_sha=e.source->>'headSha' and j.pull_request_number::text=e.source->>'pullNumber'
    and b.base_sha is not null and (r.machine='macos-latest' or e.linux_workflows is not null)
    and private.workflow_enabled(e,b.workflow_path,b.machine);
