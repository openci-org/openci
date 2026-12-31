create extension if not exists pgmq;
create extension if not exists pg_cron;
create extension if not exists pg_net;
select pgmq.create('genuineci_builds');

-- Cron is inert until an operator supplies the private worker URL.
create table private.build_dispatch (
  singleton boolean primary key default true check (singleton),
  worker_url text,
  capacity integer not null default 1 check (capacity between 1 and 256),
  wake_token uuid,
  wake_until timestamptz
);
insert into private.build_dispatch default values;

-- Keep the VM identity even if the team is deleted mid-build. The finalizer
-- removes this row together with the queue message after checking VM cleanup.
create table private.build_requests (
  job_id uuid primary key,
  team_id uuid not null,
  commands jsonb not null,
  message_id bigint not null unique,
  run_id uuid unique,
  owner uuid not null default gen_random_uuid(),
  slot integer unique,
  heartbeat_at timestamptz,
  deadline timestamptz,
  recovering boolean not null default false,
  check ((run_id is null) = (slot is null))
);

revoke all on private.build_dispatch, private.build_requests,
  pgmq.q_genuineci_builds, pgmq.a_genuineci_builds from public, anon, authenticated;
alter table private.build_dispatch enable row level security;
alter table private.build_requests enable row level security;

-- Only the trusted scheduler supplies argv. Commands never enter Realtime.
create function private.enqueue_build(p_team uuid, p_commands jsonb, p_timeout integer default 3600)
returns uuid language plpgsql set search_path = '' as $$
declare
  job uuid;
  command jsonb;
  message bigint;
begin
  if p_commands is null or jsonb_typeof(p_commands) <> 'array'
      or jsonb_array_length(p_commands) not between 1 and 100 then
    raise exception 'Expected a nonempty list of steps';
  end if;
  for command in select jsonb_array_elements(p_commands) loop
    if jsonb_typeof(command) <> 'array' or coalesce(command->>0, '') = ''
      or exists (select from jsonb_array_elements(command) arg where jsonb_typeof(arg) <> 'string') then
      raise exception 'Expected a command argument array';
    end if;
  end loop;

  insert into public.build_jobs (team_id, timeout_seconds)
    values (p_team, p_timeout) returning id into job;
  select pgmq.send('genuineci_builds', jsonb_build_object('job', job)) into message;
  insert into private.build_requests (job_id, team_id, message_id, commands)
    values (job, p_team, message, p_commands);
  return job;
end;
$$;

-- Serialize dispatch on one row. The one-use wake-up conveys no job data or
-- persistent credential through pg_net. Reaping takes priority at capacity.
create function private.wake_build_worker() returns void
language plpgsql set search_path = '' as $$
declare
  target private.build_dispatch;
begin
  update private.build_dispatch d
    set wake_token = gen_random_uuid(), wake_until = now() + interval '30 seconds'
    where worker_url is not null and (wake_until is null or wake_until <= now())
      and (exists (select from private.build_requests where heartbeat_at < now() - interval '2 minutes')
        or (exists (select from private.build_requests where slot is null)
          and (select count(slot) from private.build_requests) < d.capacity))
    returning * into target;
  if found then
    perform net.http_post(url := target.worker_url,
      headers := jsonb_build_object('Authorization', 'Bearer ' || target.wake_token),
      timeout_milliseconds := 15000);
  end if;
end;
$$;

create function private.claim_build(p_token uuid) returns setof private.build_requests
language plpgsql set search_path = '' as $$
declare
  slots integer;
  available integer;
  msg bigint;
  req private.build_requests;
  seconds integer;
begin
  update private.build_dispatch set wake_token = null, wake_until = null
    where wake_token = p_token and wake_until > now() returning capacity into slots;
  if not found then raise insufficient_privilege; end if;

  select * into req from private.build_requests
    where heartbeat_at < now() - interval '2 minutes'
    order by heartbeat_at limit 1 for update skip locked;
  if found then
    return query update private.build_requests set recovering = true, heartbeat_at = now()
      where job_id = req.job_id returning *;
    return;
  end if;

  select s into available from generate_series(1, slots) s
    where not exists (select from private.build_requests where slot = s)
      and (select count(slot) from private.build_requests) < slots limit 1;
  if available is null then return; end if;

  -- Visibility covers the maximum build duration and cleanup. A redelivery
  -- cannot acquire a second lease, even after an extended worker outage.
  select msg_id into msg from pgmq.read('genuineci_builds', 90000, 1);
  if not found then return; end if;
  select * into req from private.build_requests where message_id = msg for update;
  if not found then
    perform pgmq.delete('genuineci_builds', msg);
    return;
  end if;
  if req.run_id is not null then return; end if;
  update public.build_jobs set status = 'running'
    where id = req.job_id and status = 'queued' returning timeout_seconds into seconds;
  if not found then
    perform pgmq.delete('genuineci_builds', msg);
    delete from private.build_requests where job_id = req.job_id;
    return;
  end if;

  insert into public.build_runs (team_id, job_id)
    values (req.team_id, req.job_id) returning id into req.run_id;
  return query update private.build_requests
    set slot = available, run_id = req.run_id, heartbeat_at = now(),
        deadline = now() + make_interval(secs => seconds)
    where job_id = req.job_id returning *;
end;
$$;

create function public.cancel_build(p_job_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  previous public.build_status;
begin
  select status into previous from public.build_jobs
    where id = p_job_id and team_id in (
      select team_id from public.team_members where user_id = (select auth.uid())
    ) for update;
  if not found then raise insufficient_privilege; end if;
  if previous not in ('queued','running') then return false; end if;
  update public.build_jobs set cancel_requested_at = now(),
    status = case when previous = 'queued' then 'cancelled' else previous end,
    finished_at = case when previous = 'queued' then now() end
    where id = p_job_id;
  return true;
end;
$$;

revoke execute on function public.cancel_build(uuid) from public, anon;
grant execute on function public.cancel_build(uuid) to authenticated;
revoke execute on function private.enqueue_build(uuid, jsonb, integer),
  private.wake_build_worker(), private.claim_build(uuid) from public, anon, authenticated;

select cron.schedule('genuineci-dispatch', '5 seconds', 'select private.wake_build_worker()');
select cron.schedule('genuineci-log-expiry', '17 3 * * *',
  $job$delete from public.build_log_chunks where created_at < now() - interval '14 days'$job$);
