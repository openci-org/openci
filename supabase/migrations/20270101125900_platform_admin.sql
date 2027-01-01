-- Operators are provisioned by a database owner, never from client metadata.
-- Bind a grant to both the user ID and the verified address at grant time.
create table if not exists private.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  is_admin boolean not null default false,
  granted_email text,
  first_ci boolean not null default true,
  streak boolean not null default true,
  every_failure boolean not null default false,
  recovered boolean not null default true,
  check (not is_admin or granted_email is not null)
);

create or replace function private.bind_admin_email() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.granted_email := null;
  if new.is_admin then
    select lower(email) into strict new.granted_email from auth.users
      where id=new.user_id and email_confirmed_at is not null and deleted_at is null
        and (banned_until is null or banned_until<=now()) and not is_anonymous;
  end if;
  return new;
end;
$$;
revoke execute on function private.bind_admin_email() from public, anon, authenticated, service_role;
create or replace trigger bind_admin_email before insert or update of user_id, is_admin
  on private.admin_users for each row execute function private.bind_admin_email();

alter table private.admin_users enable row level security;
revoke all on private.admin_users from public, anon, authenticated, service_role;

create or replace function public.is_platform_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select from private.admin_users a join auth.users u on u.id=a.user_id
    where a.user_id=auth.uid() and a.is_admin and a.granted_email=lower(u.email)
      and u.email_confirmed_at is not null and u.deleted_at is null and not u.is_anonymous
      and (u.banned_until is null or u.banned_until<=now())
  )
$$;

revoke execute on function public.is_platform_admin() from public, anon, authenticated, service_role;
grant execute on function public.is_platform_admin() to authenticated;
