-- Direct reads of team_members stay limited to the caller's own memberships.
create function public.list_team_members(p_team_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  caller uuid := auth.uid();
begin
  if not exists (
    select 1 from public.team_members where team_id = p_team_id and user_id = caller
  ) then
    raise insufficient_privilege;
  end if;

  return (
    select jsonb_agg(
      jsonb_build_object('user_id', m.user_id, 'email', u.email)
      order by (m.user_id = caller) desc, m.created_at, m.user_id
    )
    from public.team_members m
    join auth.users u on u.id = m.user_id
    where m.team_id = p_team_id
  );
end;
$$;

create function public.add_team_member(p_team_id uuid, p_email text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  address text := lower(regexp_replace(p_email, '^[[:space:]]+|[[:space:]]+$', '', 'g'));
  target record;
begin
  -- Serialize membership changes before checking access or looking up emails.
  update public.teams set updated_at = now() where id = p_team_id;
  if not exists (
    select 1 from public.team_members where team_id = p_team_id and user_id = auth.uid()
  ) then
    raise insufficient_privilege;
  end if;

  if address is null or length(address) > 320 or
     address !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then
    raise exception 'invalid_email';
  end if;
  begin
    select id, email_confirmed_at, banned_until into strict target
    from auth.users
    where lower(email) = address and deleted_at is null
    for share;
  exception
    when no_data_found then raise exception 'member_not_registered';
    when too_many_rows then raise exception 'member_unavailable';
  end;
  if target.banned_until > now() then
    raise exception 'member_unavailable';
  end if;
  if target.email_confirmed_at is null then
    raise exception 'member_email_not_verified';
  end if;

  insert into public.team_members (team_id, user_id) values (p_team_id, target.id)
  on conflict do nothing;
  if not found then
    raise exception 'member_already_added';
  end if;
end;
$$;

create function public.remove_team_member(p_team_id uuid, p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Recheck membership after taking the lock so two members cannot remove each other.
  update public.teams set updated_at = now() where id = p_team_id;
  if p_user_id = auth.uid() or not exists (
    select 1 from public.team_members where team_id = p_team_id and user_id = auth.uid()
  ) then
    raise insufficient_privilege;
  end if;

  delete from public.team_members where team_id = p_team_id and user_id = p_user_id;
  if not found then
    raise no_data_found;
  end if;
end;
$$;

revoke execute on function public.list_team_members(uuid),
  public.add_team_member(uuid, text), public.remove_team_member(uuid, uuid) from public, anon;
grant execute on function public.list_team_members(uuid),
  public.add_team_member(uuid, text), public.remove_team_member(uuid, uuid) to authenticated;
