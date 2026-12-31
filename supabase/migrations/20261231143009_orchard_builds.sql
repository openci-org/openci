-- linux_ci remains the master opt-in during migration. An unrestricted Linux
-- installation never implicitly authorizes macOS jobs on shared Orchard hosts.
alter table public.github_repositories add column macos_workflows text[] not null default '{}';

create or replace view private.linked_events as
  select e.*, r.linux_workflows, r.linux_ci, r.macos_workflows from private.github_events e
  join public.github_repositories r using(team_id, host, app_id, installation_id, repository_id, full_name)
  where not r.needs_authorization;
create or replace view private.active_events as select * from private.linked_events where linux_ci;

-- Retry uses the original plan. Recovery needs the VM backend even after a
-- team deletion cascades to github_builds. Existing and manual jobs use Incus.
alter table private.github_builds add column machine text not null default 'linux-medium'
  check (machine in ('linux-medium','linux-large','macos-latest'));
alter table private.build_requests add column machine text not null default 'linux-medium'
  check (machine in ('linux-medium','linux-large','macos-latest'));
-- A reaper must not delete a replacement VM reusing the same Orchard name.
alter table private.build_requests add column orchard_uid uuid;
grant update(orchard_uid) on private.build_requests to genuineci_build_worker;

create function private.workflow_enabled(e private.active_events, workflow text, machine text)
returns boolean language sql immutable set search_path = '' as $$
  select case
    when machine = 'macos-latest' then workflow = any(e.macos_workflows)
    when machine in ('linux-medium','linux-large') then
      e.linux_workflows is null or workflow = any(e.linux_workflows)
    else false
  end;
$$;
revoke execute on function private.workflow_enabled(private.active_events,text,text)
  from public, anon, authenticated;
grant execute on function private.workflow_enabled(private.active_events,text,text)
  to genuineci_build_worker;

drop function private.schedule_workflow(text,text,text,text,text,text,boolean);
create function private.schedule_workflow(
  delivery text, workflow text, label text, flutter text, checkout text, base text, skip boolean,
  p_machine text default 'linux-medium'
) returns uuid language plpgsql set search_path = '' as $$
declare
  e private.active_events;
  job uuid;
  num bigint;
begin
  select * into strict e from private.active_events evt where delivery_id = delivery
    and private.workflow_enabled(evt,workflow,p_machine);
  perform 1 from public.teams where id = e.team_id for no key update;
  select coalesce(max(run_number), 0) + 1 into num from public.build_jobs where team_id = e.team_id;
  if skip then
    insert into public.build_jobs(team_id,status,finished_at)
      values (e.team_id,'skipped',now()) returning id into job;
  else
    job := private.enqueue_build(e.team_id, jsonb_build_array(jsonb_build_array('dart','run',workflow)));
    update private.build_requests set machine=p_machine where job_id=job;
  end if;
  update public.build_jobs set repository_full_name = e.full_name, workflow_name = label,
    head_sha = e.source->>'headSha', branch = e.source->>'branch', run_number = num,
    pull_request_number = (e.source->>'pullNumber')::integer where id = job;
  insert into private.github_builds(job_id, delivery_id, workflow_path, flutter_version, checkout_sha, base_sha, machine)
    values (job, delivery, workflow, flutter, checkout, base, p_machine);
  return job;
end;
$$;

revoke execute on function private.schedule_workflow(text,text,text,text,text,text,boolean,text)
  from public, anon, authenticated;

create or replace function public.retry_build(p_job_id uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  b private.github_builds;
  label text;
begin
  -- Membership changes take the same lock. Recheck access after waiting.
  perform 1 from public.teams t join public.build_jobs j on j.team_id = t.id
    where j.id = p_job_id for no key update of t;
  select g.* into b from private.github_builds g join public.build_jobs j on j.id = g.job_id
    join private.active_events e on e.delivery_id = g.delivery_id and e.team_id = j.team_id
    join public.team_members m on m.team_id = j.team_id
    where j.id = p_job_id and m.user_id = (select auth.uid())
      and private.workflow_enabled(e,g.workflow_path,g.machine)
      and j.status in ('succeeded','failed','cancelled','timed_out');
  if not found then raise insufficient_privilege; end if;
  select workflow_name into label from public.build_jobs where id = p_job_id;
  return private.schedule_workflow(b.delivery_id,b.workflow_path,label,b.flutter_version,
                                    b.checkout_sha,b.base_sha,false,b.machine);
end;
$$;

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
  where r.job_id=p_job and r.run_id=p_run and r.owner=p_owner and not r.recovering
    and r.deadline>clock_timestamp() and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
    and j.status='running' and j.cancel_requested_at is null
    and b.machine=r.machine and private.workflow_enabled(e,b.workflow_path,b.machine)
    -- A stale delivery or retry cannot acquire a newly added or rotated value.
    and s.updated_at<=e.received_at
    and j.repository_full_name=e.full_name and j.branch=e.source->>'branch'
    and j.head_sha=e.source->>'headSha'
    and ((j.pull_request_number is null and e.source->>'pullNumber' is null
            and b.checkout_sha=j.head_sha)
      or (j.pull_request_number::text=e.source->>'pullNumber' and b.base_sha is not null));
$$;
