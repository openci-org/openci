-- Existing apps may have shipped much higher build numbers on another runner.
-- Configure the floor before enabling delivery. Never renumber past jobs.
create table private.build_number_floors (
  team_id uuid primary key references public.teams on delete cascade,
  first_number bigint not null check (first_number between 1 and 9007199254740991)
);
revoke all on private.build_number_floors from public,anon,authenticated,service_role;

create or replace function private.schedule_workflow(
  delivery text, workflow text, label text, flutter text, checkout text, base text, skip boolean,
  p_machine text default 'linux-medium'
) returns uuid language plpgsql set search_path = '' as $$
declare
  e private.active_events;
  job uuid;
  num bigint;
begin
  select * into strict e from private.active_events evt where delivery_id = delivery
    and private.workflow_enabled(evt,workflow,p_machine)
    and (not (evt.source ? 'forkRepositoryId') or p_machine in ('linux-medium','linux-large'));
  perform 1 from public.teams where id = e.team_id for no key update;
  select greatest(coalesce(max(run_number), 0) + 1,
      (select first_number from private.build_number_floors where team_id=e.team_id))
    into num from public.build_jobs where team_id = e.team_id;
  if skip then
    insert into public.build_jobs(team_id,status,finished_at)
      values (e.team_id,'skipped',now()) returning id into job;
  else
    job := private.enqueue_build(e.team_id, jsonb_build_array(jsonb_build_array('dart','run',workflow)),
      case when e.source ? 'releaseId' then 7200 else 3600 end);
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
