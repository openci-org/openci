-- Keep a single counter per account, never the instruction or proposed steps.
create table private.workflow_ai_usage (
  user_id uuid primary key references auth.users(id) on delete cascade,
  usage_day date not null,
  requests integer not null check (requests between 1 and 20)
);
alter table private.workflow_ai_usage enable row level security;
revoke all on private.workflow_ai_usage from public, anon, authenticated, service_role;

-- Invoked using the caller's JWT. The RPC can only consume the caller's own
-- quota, even when called directly, and exposes no provider credentials.
create function public.reserve_workflow_ai(p_team_id uuid, p_repository_id bigint)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
begin
  -- Reject ambiguous numeric IDs shared by multiple GitHub hosts or Apps.
  if 1 <> (
    select count(*) from public.team_members m
      join public.github_repositories r using (team_id)
      join auth.users u on u.id = m.user_id
    where m.team_id = p_team_id and m.user_id = caller
      and r.repository_id = p_repository_id and not r.needs_authorization
      and u.email_confirmed_at is not null and not u.is_anonymous
      and u.deleted_at is null and (u.banned_until is null or u.banned_until <= now())
  ) then raise insufficient_privilege; end if;

  -- Serialize concurrent requests on the account row. A late request from
  -- yesterday cannot reset a counter that has already rolled over.
  insert into private.workflow_ai_usage as usage (user_id, usage_day, requests)
  values (caller, (now() at time zone 'UTC')::date, 1)
  on conflict (user_id) do update
    set usage_day = excluded.usage_day,
        requests = case when usage.usage_day < excluded.usage_day
          then 1 else usage.requests + 1 end
    where usage.usage_day < excluded.usage_day
       or (usage.usage_day = excluded.usage_day and usage.requests < 20);
  return found;
end;
$$;

revoke execute on function public.reserve_workflow_ai(uuid, bigint)
  from public, anon, authenticated, service_role;
grant execute on function public.reserve_workflow_ai(uuid, bigint) to authenticated;
