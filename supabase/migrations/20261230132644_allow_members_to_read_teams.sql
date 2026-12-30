grant select on public.team_members, public.teams to authenticated;

create policy "Users can only read their own team memberships"
on public.team_members for select
to authenticated
using (user_id = auth.uid());

create policy "Users can only read teams they belong to"
on public.teams for select
to authenticated
using (
  id in (
    select team_id
    from public.team_members
    where user_id = (select auth.uid())
  )
);
