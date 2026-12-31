-- As in the Firebase dashboard, only the initial team uses the user's ID.
-- On a retry we must never join an existing team or overwrite its name.
create function public.ensure_initial_team(team_name text)
returns void
language sql
security definer
set search_path = ''
as $$
  with created as (
    insert into public.teams (id, name)
    select u.id, team_name
    from auth.users u
    where u.id = auth.uid()
      and u.email_confirmed_at is not null
      and not exists (
        select 1 from public.team_members where user_id = u.id
      )
    on conflict (id) do nothing
    returning id
  )
  insert into public.team_members (team_id, user_id)
  select id, id from created;
$$;

revoke execute on function public.ensure_initial_team(text) from public, anon;
grant execute on function public.ensure_initial_team(text) to authenticated;

grant update (name) on public.teams to authenticated;

create policy "Members can rename their teams"
on public.teams for update
to authenticated
using (
  id in (
    select team_id from public.team_members where user_id = (select auth.uid())
  )
);

create function public.normalize_team_name()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.name := regexp_replace(new.name, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  if new.name = '' then
    raise check_violation using message = 'Team name is required';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

create trigger normalize_team_name
before insert or update of name on public.teams
for each row execute function public.normalize_team_name();
