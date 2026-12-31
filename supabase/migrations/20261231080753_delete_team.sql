-- All Dashboard deletions go through the membership and last-team checks below.
revoke delete, truncate on public.teams from public, anon, authenticated;

create function public.delete_team(p_team_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
begin
  -- Lock in a consistent order across concurrent deletions and member changes.
  -- Recheck membership after waiting for any in-flight changes to commit.
  perform 1
  from public.teams t
  join public.team_members m on m.team_id = t.id
  where m.user_id = caller
  order by t.id
  for update of t;

  if not exists (
    select 1 from public.team_members where team_id = p_team_id and user_id = caller
  ) then
    raise insufficient_privilege;
  end if;

  if not exists (
    select 1 from public.team_members where team_id <> p_team_id and user_id = caller
  ) then
    return false;
  end if;

  -- The team_members foreign key removes every membership of this team.
  delete from public.teams where id = p_team_id;
  return true;
end;
$$;

revoke execute on function public.delete_team(uuid) from public, anon;
grant execute on function public.delete_team(uuid) to authenticated;
