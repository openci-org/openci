-- A contact is an acknowledgement by an operator. No messages are sent here.
create table private.admin_contacts (
  run_id uuid unique references public.build_runs on delete cascade,
  user_id uuid unique references auth.users(id) on delete cascade,
  contacted_at timestamptz not null default now(),
  check (num_nonnulls(run_id,user_id)=1)
);

alter table private.admin_contacts enable row level security;
revoke all on private.admin_contacts from public, anon, authenticated, service_role;

-- A GitHub job has no reliable individual actor. Only provide a contact for
-- a team with a single verified member. Never expose commands or log content.
create view private.admin_recent_runs with (security_invoker=true) as
select r.id, r.job_id as "jobId", t.id as "teamId", t.name as team,
  coalesce(j.repository_full_name,'') as repository, coalesce(j.workflow_name,'') as workflow,
  coalesce(j.pull_request_number,j.run_number) as number,
  -- Retries get fresh job IDs. Count the entire delivery, even outside the 24h window.
  case when g.job_id is not null and j.run_number is not null then (
    select count(*)::int from private.github_builds b
    join public.build_jobs prior on prior.id=b.job_id
    where b.delivery_id=g.delivery_id and b.workflow_path=g.workflow_path
      and prior.team_id=j.team_id and prior.run_number<=j.run_number
  ) end as attempt,
  r.finished_at as time, r.status, failed.position as step, failed.exit_code as "exitCode",
  split_part(owner.email,'@',1) as name, owner.email, c.run_id is not null as contacted
from public.build_runs r
join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
left join private.github_builds g on g.job_id=j.id
join public.teams t on t.id=r.team_id
left join private.admin_contacts c on c.run_id=r.id
left join lateral (
  select s.position,s.exit_code from public.build_steps s
  where s.run_id=r.id and s.status in ('failed','timed_out','running')
    and r.status in ('failed','timed_out')
  order by s.position desc limit 1
) failed on true
left join lateral (
  select u.email from public.team_members m join auth.users u on u.id=m.user_id
  where m.team_id=t.id and m.created_at<=r.finished_at
    and u.email_confirmed_at is not null and u.deleted_at is null and not u.is_anonymous
    and (u.banned_until is null or u.banned_until<=now())
    and not exists (select from public.team_members other
      where other.team_id=t.id and other.user_id<>m.user_id)
) owner on true
where r.finished_at between now()-interval '24 hours' and now()
  and r.status in ('succeeded','failed','timed_out');

-- Count first CI from membership onwards. For a member of multiple teams,
-- show the furthest verified milestone, not one row for every team.
create view private.admin_signups with (security_invoker=true) as
select u.id, split_part(u.email,'@',1) as name, u.email, progress.team,
  u.email_confirmed_at as "registeredAt",
  greatest(u.email_confirmed_at,progress.last_change) as "progressAt",
  case when progress.started then 'complete' when progress.enabled then 'waiting'
       when progress.connected then 'workflow' when progress.selecting then 'repository'
       else 'github' end as stage,
  c.user_id is not null as contacted
from auth.users u
left join private.admin_contacts c on c.user_id=u.id
left join lateral (
  select t.name as team, first_run.at is not null as started,
    coalesce(repo.enabled,false) as enabled, repo.at is not null as connected,
    oauth.expires_at is not null as selecting,
    greatest(m.created_at,first_run.at,repo.at,oauth.expires_at-interval '10 minutes') as last_change
  from public.team_members m join public.teams t on t.id=m.team_id
  cross join lateral (
    select min(r.started_at) as at from public.build_runs r
    where r.team_id=m.team_id and r.started_at>=greatest(m.created_at,u.email_confirmed_at)
  ) first_run
  cross join lateral (
    select max(g.verified_at) as at,bool_or(g.linux_ci) as enabled
    from public.github_repositories g where g.team_id=m.team_id and not g.needs_authorization
  ) repo
  cross join lateral (
    select max(a.expires_at) as expires_at from private.github_authorizations a
    where a.user_id=u.id and a.team_id=m.team_id and a.expires_at>now() and a.renew_id is null
  ) oauth
  where m.user_id=u.id
  order by started desc,enabled desc,connected desc,selecting desc,last_change desc,t.id
  limit 1
) progress on true
where u.email_confirmed_at between now()-interval '7 days' and now()
  and u.email is not null and u.deleted_at is null and not u.is_anonymous
  and (u.banned_until is null or u.banned_until<=now())
  and not exists (select from private.firebase_users f where f.user_id=u.id);

revoke all on private.admin_recent_runs, private.admin_signups from public, anon, authenticated, service_role;

create function public.admin_dashboard() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  month_start date := date_trunc('month',now() at time zone 'Asia/Tokyo')::date;
  unverified int;
  unverified_stale int;
begin
  if not public.is_platform_admin() then raise insufficient_privilege; end if;
  -- No address, user ID or other profile data for pending signups.
  select count(*),count(*) filter(where u.created_at<=now()-interval '24 hours')
    into unverified,unverified_stale
    from auth.users u
    where u.created_at between now()-interval '7 days' and now()
      and u.email is not null and u.email_confirmed_at is null
      and u.deleted_at is null and not u.is_anonymous
      and (u.banned_until is null or u.banned_until<=now())
      and not exists (select from private.firebase_users f where f.user_id=u.id);
  return jsonb_build_object(
    'now', now(),
    'runs', coalesce((select jsonb_agg(r order by r.time desc,r.id)
      from private.admin_recent_runs r),'[]'),
    'users', coalesce((select jsonb_agg(u order by u."progressAt",u.id)
      from private.admin_signups u),'[]'),
    'unverified', unverified,
    'unverifiedStale', unverified_stale,
    'usage', coalesce((select jsonb_agg(usage_row order by usage_row.amount desc,usage_row."teamId") from (
      -- Preserve tenths of a yen until the statement is closed.
      select t.id as "teamId", t.name as team, b.linux_minutes as linux, b.mac_minutes as macos,
        greatest(0,b.linux_minutes*0.1+b.mac_minutes-b.credit_jpy) as amount,
        b.credit_jpy as credit,
        (select count(*) from public.team_members m where m.team_id=t.id) as members,
        (select jsonb_agg(item order by item.repository) from (
          -- Repositories use measured minutes. Only team totals are rounded up.
          -- The usage ledger has no user attribution.
          select coalesce(j.repository_full_name,'') as repository, null::text as name,
            round(coalesce(sum(l.milliseconds) filter(where l.machine<>'macos-latest'),0)/60000,2) as linux,
            round(coalesce(sum(l.milliseconds) filter(where l.machine='macos-latest'),0)/60000,2) as macos
          from private.billing_lines(t.id,s.mode,month_start) l
          left join public.build_jobs j on j.id=l.job_id and j.team_id=t.id
          group by coalesce(j.repository_full_name,'')
        ) item) as breakdown,
        coalesce((select jsonb_agg(jsonb_build_object('time',c.created_at,'amount',c.amount_jpy)
          order by c.created_at desc) from private.billing_credits c
          where c.team_id=t.id and c.mode=s.mode and c.month=month_start),'[]') as credits
      from public.teams t cross join private.billing_settings s
      cross join lateral private.billing_total(t.id,s.mode,month_start) b
      where b.linux_minutes+b.mac_minutes>0
    ) usage_row),'[]'),
    'preferences', (select jsonb_build_object(
      'firstCi',first_ci,'streak',streak,'every',every_failure,'recovered',recovered)
      from private.admin_users where user_id=auth.uid())
  );
end;
$$;

create function public.admin_set_contact(
  p_run_id uuid default null, p_user_id uuid default null, p_contacted boolean default true
) returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_platform_admin() then raise insufficient_privilege; end if;
  if num_nonnulls(p_run_id,p_user_id)<>1 or p_contacted is null then
    raise invalid_parameter_value;
  end if;
  if p_contacted then
    if p_run_id is not null and not exists (select from private.admin_recent_runs
        where id=p_run_id and status<>'succeeded' and email is not null)
      or p_user_id is not null and not exists (select from private.admin_signups
        where id=p_user_id and stage<>'complete')
    then raise insufficient_privilege; end if;
    insert into private.admin_contacts(run_id,user_id) values(p_run_id,p_user_id)
      on conflict do nothing;
  else
    delete from private.admin_contacts where run_id=p_run_id or user_id=p_user_id;
  end if;
end;
$$;

create function public.admin_set_notifications(
  p_first_ci boolean, p_streak boolean, p_every boolean, p_recovered boolean
) returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_platform_admin() then raise insufficient_privilege; end if;
  update private.admin_users set first_ci=p_first_ci, streak=p_streak,
    every_failure=p_every, recovered=p_recovered where user_id=auth.uid() and is_admin;
end;
$$;

-- A reset offsets today's billable balance with a whole-yen credit. Do not
-- erase measurements, modify a closed statement, or contact Stripe.
create function public.admin_reset_usage(
  p_team_id uuid, p_month date, p_linux bigint, p_macos bigint, p_credit bigint
) returns void language plpgsql security definer set search_path = '' as $$
declare
  selected text;
  total record;
  reference_id text := 'admin-reset:'||p_linux||':'||p_macos||':'||p_credit;
begin
  if not public.is_platform_admin() then raise insufficient_privilege; end if;
  if p_team_id is null or reference_id is null
    or p_month is distinct from date_trunc('month',now() at time zone 'Asia/Tokyo')::date
  then raise invalid_parameter_value; end if;
  select mode into strict selected from private.billing_settings for share;
  perform pg_advisory_xact_lock(hashtextextended(p_team_id::text,1));
  if selected='self_hosted' or not exists (select from public.teams where id=p_team_id)
    or exists (select from private.billing_statements
      where team_id=p_team_id and mode=selected and month=p_month)
  then raise insufficient_privilege; end if;

  -- A retry after a lost response cannot apply a second credit.
  if exists (select from private.billing_credits where team_id=p_team_id
    and mode=selected and month=p_month and reference=reference_id)
  then return; end if;
  select * into strict total from private.billing_total(p_team_id,selected,p_month);
  if (p_linux,p_macos,p_credit) is distinct from (total.linux_minutes,total.mac_minutes,total.credit_jpy)
    or total.amount_jpy<=0
  then raise invalid_parameter_value; end if;
  perform private.record_billing_credit(p_team_id,selected,p_month,reference_id,total.amount_jpy);
end;
$$;

revoke execute on function public.admin_dashboard(), public.admin_reset_usage(uuid,date,bigint,bigint,bigint),
  public.admin_set_contact(uuid,uuid,boolean), public.admin_set_notifications(boolean,boolean,boolean,boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.admin_dashboard(), public.admin_reset_usage(uuid,date,bigint,bigint,bigint),
  public.admin_set_contact(uuid,uuid,boolean), public.admin_set_notifications(boolean,boolean,boolean,boolean)
  to authenticated;
