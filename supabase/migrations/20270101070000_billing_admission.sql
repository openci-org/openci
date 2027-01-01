-- Billing is a deployment decision, never a client or repository setting.
-- Existing installations stay free until an operator explicitly switches.
do $$
begin
  if not exists (select from pg_roles where rolname='genuineci_billing') then
    create role genuineci_billing nologin;
  end if;
end;
$$;
grant genuineci_billing to postgres with inherit false;
grant usage on schema private to genuineci_billing;

create table private.billing_settings (
  singleton boolean primary key default true check (singleton),
  mode text not null check (mode in ('self_hosted','shadow','test','live')),
  verify_url text,
  check (mode in ('self_hosted','shadow') or nullif(verify_url,'') is not null)
);
insert into private.billing_settings(mode) values ('self_hosted');

-- Keep consent and customer ownership after deletion for reconciliation.
create table private.billing_accounts (
  team_id uuid primary key,
  mode text not null check (mode in ('test','live')),
  customer_id text unique,
  creation_key uuid not null unique default gen_random_uuid(),
  created_at timestamptz not null default now(),
  session_id text unique,
  consent_by uuid,
  consent_at timestamptz,
  terms text,
  registered boolean not null default false,
  verified_at timestamptz,
  verify_token uuid unique,
  verify_until timestamptz,
  check (not registered or (customer_id is not null and session_id is not null
    and consent_by is not null and consent_at is not null
    and terms is not distinct from 'ci-jpy1-tax-included-monthly-v1')),
  check (registered or verified_at is null)
);

create table private.billing_events (
  event_id text primary key,
  received_at timestamptz not null default now()
);
revoke all on private.billing_settings,private.billing_accounts,private.billing_events
  from public,anon,authenticated,service_role;
grant select(mode) on private.billing_settings to genuineci_billing;
grant select,insert,update on private.billing_accounts to genuineci_billing;
grant insert,select on private.billing_events to genuineci_billing;

-- As in the old teamBilling endpoint all current members may manage a card.
-- The service supplies a user identity verified by Auth. Lock against removal
-- for the duration of the action, including any Stripe response.
create function private.billing_member(p_team uuid, p_user uuid) returns boolean
language sql security definer set search_path='' as $$
  select exists(select from public.teams t join public.team_members m on m.team_id=t.id
    where t.id=p_team and m.user_id=p_user for share of t,m)
$$;
revoke execute on function private.billing_member(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function private.billing_member(uuid,uuid) to genuineci_billing;

-- Cron issues short-lived, single-use tokens only for teams with blocked jobs.
-- A fresh check can admit a burst of already queued jobs. A job created later
-- requires another Stripe check. Neither a webhook nor the VM can grant access.
create function private.wake_billing_verifier() returns void
language plpgsql security definer set search_path='' as $$
declare
  settings private.billing_settings;
  token uuid;
begin
  select * into settings from private.billing_settings where mode in ('test','live');
  if not found then return; end if;
  for token in
    update private.billing_accounts a set verify_token=gen_random_uuid(),
      verify_until=now()+interval '45 seconds'
    where a.team_id in (
      select b.team_id from private.billing_accounts b
      where b.mode=settings.mode and b.registered
        and (b.verify_until is null or b.verify_until<now())
        and exists(select from public.build_jobs j where j.team_id=b.team_id and j.status='queued'
          and (b.verified_at is null or b.verified_at<greatest(j.created_at,now()-interval '30 seconds')))
      order by b.verify_until nulls first limit 20 for update skip locked
    ) returning a.verify_token
  loop
    perform net.http_post(url:=settings.verify_url,
      headers:=jsonb_build_object('Authorization','Bearer '||token),timeout_milliseconds:=30000);
  end loop;
end;
$$;
revoke execute on function private.wake_billing_verifier() from public,anon,authenticated,service_role;
select cron.schedule('genuineci-billing-verify','5 seconds','select private.wake_billing_verifier()');

create function private.billing_admitted(p_team uuid, p_queued timestamptz) returns boolean
language sql stable set search_path='' as $$
  select case when s.mode in ('self_hosted','shadow') then a.team_id is null
    else a.mode=s.mode and a.registered and a.verified_at>=p_queued
      and a.verified_at>now()-interval '30 seconds' end
  from private.billing_settings s left join private.billing_accounts a on a.team_id=p_team
$$;
revoke execute on function private.billing_admitted(uuid,timestamptz) from public,anon,authenticated,service_role;

-- Filter BEFORE the queue limit. A team without a card must not starve others.
create or replace view private.next_build_request as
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
      j.status is distinct from 'queued' or
      (busy.used<d.capacity and private.billing_admitted(j.team_id,j.created_at)
        and not exists (
          select from private.build_requests earlier where earlier.live_site=r.live_site
            and earlier.message_id<r.message_id
        ) and (
          d.macos_capacity is null or
          case when r.machine='macos-latest' then busy.macs<d.macos_capacity
            else busy.used-busy.macs<d.capacity-d.macos_capacity end
        ))
    )
  order by q.msg_id limit 1;

-- Meter only after the VM actually accepts work. Never charge for queueing,
-- VM startup, stalled-worker recovery or teardown. The ledger survives deletion.
create table private.billing_runs (
  run_id uuid primary key, job_id uuid not null, team_id uuid not null,
  mode text not null check(mode in ('shadow','test','live')),
  machine text not null,
  started_at timestamptz, observed_at timestamptz,
  active boolean not null default false,
  outcome public.build_status,
  incomplete boolean not null default false,
  check (observed_at>=started_at)
);
create index billing_runs_team on private.billing_runs(team_id,mode,started_at);
revoke all on private.billing_runs from public,anon,authenticated,service_role;

create function private.billing_run() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  selected text;
begin
  if tg_op='INSERT' then
    -- An imported historical run has already been settled by the old system.
    if new.finished_at is not null and new.status not in ('running','queued')
      and not exists(select from private.build_requests where job_id=new.job_id)
      then return new; end if;
    select mode into strict selected from private.billing_settings for share;
    if selected='self_hosted' then return new; end if;
    if not coalesce(private.billing_admitted(new.team_id,
        (select created_at from public.build_jobs where id=new.job_id)),false) then
      raise insufficient_privilege;
    end if;
    insert into private.billing_runs(run_id,job_id,team_id,mode,machine)
      select new.id,new.job_id,new.team_id,selected,machine from private.build_requests
      where job_id=new.job_id and team_id=new.team_id;
    if not found then raise exception 'Missing build request'; end if;
  else
    update private.billing_runs set outcome=new.status, incomplete=active, active=false
      where run_id=new.id and outcome is null;
  end if;
  return new;
end;
$$;
create trigger billing_run after insert or update of finished_at on public.build_runs
  for each row execute function private.billing_run();

create function private.billing_step() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_op='INSERT' then
    update private.billing_runs set started_at=coalesce(started_at,new.started_at),
      observed_at=greatest(observed_at,new.started_at),active=true
      where run_id=new.run_id and outcome is null;
  elsif new.exit_code is not null then
    update private.billing_runs set observed_at=greatest(observed_at,new.finished_at),active=false
      where run_id=new.run_id and outcome is null;
  end if;
  return new;
end;
$$;
create trigger billing_step after insert or update of finished_at on public.build_steps
  for each row execute function private.billing_step();

create function private.billing_observe() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  update private.billing_runs set observed_at=greatest(observed_at,least(new.heartbeat_at,new.deadline))
    where run_id=new.run_id and active;
  return new;
end;
$$;
create trigger billing_observe after update of heartbeat_at on private.build_requests
  for each row when (new.run_id is not null and not new.recovering)
  execute function private.billing_observe();

-- Never drop a pending consent or an execution mid-month. The operator checks
-- existing subscriptions/settlement and resolves the account before deletion.
create function private.billing_before_delete() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select from private.billing_accounts where team_id=old.id)
    or exists(select from private.billing_runs where team_id=old.id and outcome is null)
  then raise exception 'Resolve billing before deleting the team'; end if;
  return old;
end;
$$;
create trigger billing_before_delete before delete on public.teams
  for each row execute function private.billing_before_delete();
revoke execute on function private.billing_run(),private.billing_step(),private.billing_observe(),
  private.billing_before_delete() from public,anon,authenticated,service_role;
