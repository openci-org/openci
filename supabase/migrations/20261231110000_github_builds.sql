-- Existing installations opt in explicitly while the Firebase App is active.
alter table public.github_repositories add column linux_ci boolean not null default false;
-- Null allows every matching Linux workflow. An explicit list permits a
-- gradual rollout for repositories that also have deployment workflows.
alter table public.github_repositories add column linux_workflows text[];
alter type public.build_status add value 'skipped';
alter table public.build_jobs
  add column repository_full_name text,
  add column workflow_name text,
  add column head_sha text,
  add column branch text,
  add column pull_request_number integer,
  add column run_number bigint;
create unique index build_number on public.build_jobs(team_id, run_number);
create index build_history on public.build_jobs(team_id, created_at desc);

-- Only the minimal signed event is retained. Discovery and Checks are retried
-- independently of VM execution, including after a runtime restart.
create table private.github_events (
  delivery_id text primary key references private.github_deliveries,
  team_id uuid not null references public.teams on delete cascade,
  host text not null,
  app_id bigint not null,
  installation_id bigint not null,
  repository_id bigint not null,
  full_name text not null,
  source jsonb not null,
  received_at timestamptz not null default clock_timestamp(),
  attempts int not null default 0,
  due timestamptz default now()
);
create index github_event_due on private.github_events(due) where due is not null;

-- Draining a repository must still publish the final Check. Revocation stops both.
create view private.linked_events as
  select e.*, r.linux_workflows, r.linux_ci from private.github_events e
  join public.github_repositories r using(team_id, host, app_id, installation_id, repository_id, full_name)
  where not r.needs_authorization;

create view private.active_events as select * from private.linked_events where linux_ci;

create table private.github_builds (
  job_id uuid primary key references public.build_jobs on delete cascade,
  delivery_id text not null references private.github_events on delete cascade,
  workflow_path text not null,
  flutter_version text,
  checkout_sha text not null,
  base_sha text,
  check_id bigint,
  attempts int not null default 0,
  due timestamptz default now()
);
create index github_build_due on private.github_builds(due) where due is not null;
create index github_build_delivery on private.github_builds(delivery_id);

create table private.github_dispatch (
  singleton boolean primary key default true check (singleton),
  worker_url text,
  wake_token uuid,
  wake_until timestamptz
);
insert into private.github_dispatch default values;
revoke all on private.github_events, private.linked_events, private.active_events, private.github_builds,
  private.github_dispatch from public, anon, authenticated;
alter table private.github_events enable row level security;
alter table private.github_builds enable row level security;
alter table private.github_dispatch enable row level security;

-- Keep retries pinned to the original merge commit and workflow. Neither
-- installation credentials nor commands can be supplied through the public RPC.
create function private.schedule_workflow(
  delivery text, workflow text, label text, flutter text, checkout text, base text, skip boolean
) returns uuid language plpgsql set search_path = '' as $$
declare
  e private.active_events;
  job uuid;
  num bigint;
begin
  select * into strict e from private.active_events where delivery_id = delivery
    and (linux_workflows is null or workflow = any(linux_workflows));
  perform 1 from public.teams where id = e.team_id for no key update;
  select coalesce(max(run_number), 0) + 1 into num from public.build_jobs where team_id = e.team_id;
  if skip then
    insert into public.build_jobs(team_id,status,finished_at)
      values (e.team_id,'skipped',now()) returning id into job;
  else
    job := private.enqueue_build(e.team_id, jsonb_build_array(jsonb_build_array('dart','run',workflow)));
  end if;
  update public.build_jobs set repository_full_name = e.full_name, workflow_name = label,
    head_sha = e.source->>'headSha', branch = e.source->>'branch', run_number = num,
    pull_request_number = (e.source->>'pullNumber')::integer where id = job;
  insert into private.github_builds(job_id, delivery_id, workflow_path, flutter_version, checkout_sha, base_sha)
    values (job, delivery, workflow, flutter, checkout, base);
  return job;
end;
$$;

create function public.retry_build(p_job_id uuid) returns uuid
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
      and (e.linux_workflows is null or g.workflow_path = any(e.linux_workflows))
      and j.status in ('succeeded','failed','cancelled','timed_out');
  if not found then raise insufficient_privilege; end if;
  select workflow_name into label from public.build_jobs where id = p_job_id;
  return private.schedule_workflow(b.delivery_id,b.workflow_path,label,b.flutter_version,
                                    b.checkout_sha,b.base_sha,false);
end;
$$;
revoke execute on function public.retry_build(uuid) from public, anon;
grant execute on function public.retry_build(uuid) to authenticated;

-- Changes made by cancellation, a crashed worker's reaper and normal completion
-- all use the same outbox. A failed HTTP call must never repeat the build.
create function private.notify_github() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update private.github_builds set due = now(), attempts = 0 where job_id = new.id;
  return new;
end;
$$;
create trigger github_status after update of status on public.build_jobs
  for each row when (old.status is distinct from new.status) execute function private.notify_github();

create function private.wake_github() returns void language plpgsql set search_path = '' as $$
declare
  target private.github_dispatch;
begin
  update private.github_dispatch
    set wake_token = gen_random_uuid(), wake_until = now() + interval '30 seconds'
    where worker_url is not null and (wake_until is null or wake_until <= now())
      and (exists (select from private.active_events where due <= now() and attempts < 8)
        or exists (select from private.github_builds b join private.linked_events e using(delivery_id)
                    where b.due <= now() and b.attempts < 8))
    returning * into target;
  if found then
    perform net.http_post(url := target.worker_url,
      headers := jsonb_build_object('Authorization', 'Bearer ' || target.wake_token),
      timeout_milliseconds := 15000);
  end if;
end;
$$;
revoke execute on function private.schedule_workflow(text,text,text,text,text,text,boolean),
  private.notify_github(), private.wake_github() from public, anon, authenticated;
select cron.schedule('genuineci-github', '5 seconds', 'select private.wake_github()');
