-- Keep capacity as a hard limit for the runtime. NULL preserves the original
-- shared pool until the operator reserves slots for each VM backend.
alter table private.build_dispatch
  add column macos_capacity integer check (macos_capacity between 0 and capacity);

-- Keep one durable queue and its existing message IDs. Both the wake-up and
-- the claim use the oldest visible job whose pool has room. Count live leases,
-- including those awaiting VM cleanup, even after the team was deleted.
create view private.next_build_request as
  select r.job_id, q.msg_id as message_id
  from pgmq.q_genuineci_builds q
  left join private.build_requests r on r.message_id=q.msg_id
  left join public.build_jobs j on j.id=r.job_id
  cross join private.build_dispatch d
  cross join (
    select count(*) as used, count(*) filter (where machine='macos-latest') as macs
    from private.build_requests where slot is not null
  ) busy
  where r.slot is null and q.vt<=clock_timestamp()
    and (
      -- Cancelled or deleted jobs need acknowledgement but no VM slot.
      j.status is distinct from 'queued' or
      (busy.used<d.capacity and (
        d.macos_capacity is null or
        case when r.machine='macos-latest' then busy.macs<d.macos_capacity
          else busy.used-busy.macs<d.capacity-d.macos_capacity end
      ))
    )
  order by q.msg_id limit 1;
revoke all on private.next_build_request from public, anon, authenticated, service_role;

create or replace function private.wake_build_worker() returns void
language plpgsql set search_path = '' as $$
declare
  target private.build_dispatch;
begin
  update private.build_dispatch
    set wake_token = gen_random_uuid(), wake_until = now() + interval '30 seconds'
    where worker_url is not null and (wake_until is null or wake_until <= now())
      and (exists (select from private.build_requests where heartbeat_at < now() - interval '2 minutes')
        or exists (select from private.next_build_request))
    returning * into target;
  if found then
    perform net.http_post(url := target.worker_url,
      headers := jsonb_build_object('Authorization', 'Bearer ' || target.wake_token),
      timeout_milliseconds := 15000);
  end if;
end;
$$;

create or replace function private.claim_build(p_token uuid) returns setof private.build_requests
language plpgsql security definer set search_path = '' as $$
declare
  slots integer;
  available integer;
  candidate private.next_build_request;
  req private.build_requests;
  seconds integer;
begin
  -- Lock the dispatch row before checking limits. A concurrent resize or
  -- claim cannot grant another slot against the same capacity snapshot.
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

  select * into candidate from private.next_build_request;
  if not found then return; end if;
  if candidate.job_id is null then
    perform pgmq.delete('genuineci_builds', candidate.message_id);
    return;
  end if;
  -- A conditional read leaves skipped messages visible in their original order.
  perform 1 from pgmq.read('genuineci_builds', 90000, 1,
    jsonb_build_object('job',candidate.job_id)) where msg_id=candidate.message_id;
  if not found then return; end if;
  select * into strict req from private.build_requests where message_id = candidate.message_id for update;
  if req.run_id is not null then return; end if;
  update public.build_jobs set status = 'running'
    where id = req.job_id and status = 'queued' returning timeout_seconds into seconds;
  if not found then
    perform pgmq.delete('genuineci_builds', candidate.message_id);
    delete from private.build_requests where job_id = req.job_id;
    return;
  end if;

  select s into strict available from generate_series(1, slots) s
    where not exists (select from private.build_requests where slot = s) limit 1;
  insert into public.build_runs (team_id, job_id)
    values (req.team_id, req.job_id) returning id into req.run_id;
  return query update private.build_requests
    set slot = available, run_id = req.run_id, heartbeat_at = now(),
        deadline = now() + make_interval(secs => seconds)
    where job_id = req.job_id returning *;
end;
$$;
