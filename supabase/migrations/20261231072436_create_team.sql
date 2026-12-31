create extension if not exists "uuid-ossp" with schema extensions;

create function public.create_team(team_name text, request_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
  -- A retry after a lost response has the same ID only for the same caller.
  new_id uuid := extensions.uuid_generate_v5(caller, request_id::text);
begin
  if not exists (
    select 1 from auth.users where id = caller and email_confirmed_at is not null
  ) then
    raise insufficient_privilege;
  end if;

  insert into public.teams (id, name) values (new_id, team_name)
  on conflict (id) do nothing;

  if found then
    insert into public.team_members (team_id, user_id) values (new_id, caller);
  elsif not exists (
    select 1 from public.team_members where team_id = new_id and user_id = caller
  ) then
    -- A replay must not restore a revoked membership.
    raise insufficient_privilege;
  end if;

  return new_id;
end;
$$;

revoke execute on function public.create_team(text, uuid) from public, anon;
grant execute on function public.create_team(text, uuid) to authenticated;
