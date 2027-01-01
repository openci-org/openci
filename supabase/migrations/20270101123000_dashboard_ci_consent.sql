-- Existing self-hosted policies keep their behavior. An operator can require
-- a Dashboard confirmation before allowing automatic workflow discovery.
alter table private.ci_on_connect
  add column require_consent boolean not null default false;

create function private.check_ci_consent() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Only the authenticated connector performs this insert. Its transaction
  -- carries the confirmed team and the freshly rechecked GitHub repository.
  if current_setting('genuineci.ci_consent', true)
      is distinct from new.team_id::text || ':' || new.repository_id::text
    and (select require_consent from private.ci_on_connect
      where host=new.host and app_id=new.app_id
        and (owner_id=new.owner_id or owner_id is null)
      order by owner_id nulls last limit 1)
  then raise exception 'CI consent required' using errcode='GC001'; end if;
  return null;
end;
$$;
revoke execute on function private.check_ci_consent() from public,anon,authenticated,service_role;

-- AFTER INSERT excludes ON CONFLICT renewals. Explicit repository grants
-- always have a non-null workflow list. Neither path changes here.
create trigger check_ci_consent after insert on public.github_repositories
  for each row when (current_user='genuineci_github_connector'
    and new.linux_ci and new.linux_workflows is null)
  execute function private.check_ci_consent();
