-- Existing workflows read these four signing inputs by name. Keep SDK and
-- runtime configuration, including all other ANDROID_ names, reserved.
create or replace function private.manage_team_secret(
  p_user uuid, p_team uuid, p_action text, p_id uuid, p_name text, p_value text
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  target uuid;
  masks integer;
begin
  perform 1 from public.teams where id = p_team for no key update;
  if not exists (select from public.team_members where team_id=p_team and user_id=p_user)
    then raise insufficient_privilege; end if;

  if p_action = 'delete' then
    delete from public.team_secrets where team_id=p_team and id=p_id;
    if not found then raise insufficient_privilege; end if;
    return p_id;
  end if;
  if p_action is null or p_action not in ('create','update') or
     (p_action = 'create') <> (p_id is null)
    then raise exception 'invalid_request' using errcode='22023'; end if;
  if p_name is null or p_name !~ '^[A-Za-z_][A-Za-z0-9_.-]{0,254}$'
      or (p_name ~* '^(OPENCI(?!_GENERATED_)|LOKI|LD|DYLD|BASH|GIT|INCUS|DART|FLUTTER|FVM|ANDROID|XDG|GRADLE|NODE|NPM|JAVA)_'
          and p_name not in ('ANDROID_KEY_ALIAS','ANDROID_KEY_PASSWORD',
                             'ANDROID_KEY_STORE_PASSWORD','ANDROID_KEY_JKS'))
      or upper(p_name) in ('PATH','HOME','USER','SHELL','LANG','ENV','IFS','SHELLOPTS',
        'BASHOPTS','CDPATH','CI','CLASSPATH','TMPDIR','JDK_JAVA_OPTIONS','_JAVA_OPTIONS',
        'PUB_CACHE','PUB_HOSTED_URL','RUBYOPT','PYTHONPATH','PYTHONHOME','ZDOTDIR')
    then raise exception 'invalid_name' using errcode='22023'; end if;
  if octet_length(p_value) > 65536 or (p_action='create' and coalesce(p_value,'')='')
    then raise exception 'invalid_value' using errcode='22023'; end if;

  if p_action='create' then
    insert into public.team_secrets(team_id,name) values(p_team,p_name) returning id into p_id;
  else
    update public.team_secrets set name=p_name,updated_at=clock_timestamp()
      where team_id=p_team and id=p_id;
    if not found then raise insufficient_privilege; end if;
    if coalesce(p_value,'')='' then return p_id; end if;
  end if;

  -- A single oversized team would break every workflow. Reserve up to five
  -- representations per value plus each distinct line, under the team lock.
  select 5 + count(distinct line) into masks
    from regexp_split_to_table(p_value, E'[\r\n]+') as line
    where line<>'' and line<>p_value;
  if exists (
    select from public.team_secrets s join private.team_secret_values v on s.id=v.secret_id
    where s.team_id=p_team and s.id<>p_id
    having count(*) >= 64 or coalesce(sum(v.value_bytes),0)+octet_length(p_value)>262144
      or coalesce(sum(v.mask_count),0)+masks>1024
  ) then raise exception 'team_limit' using errcode='54000'; end if;

  if p_action='create' then
    insert into private.team_secret_values(secret_id,vault_id,value_bytes,mask_count)
      values(p_id,vault.create_secret(p_value),octet_length(p_value),masks);
  else
    update private.team_secret_values set value_bytes=octet_length(p_value),mask_count=masks
      where secret_id=p_id returning vault_id into strict target;
    perform vault.update_secret(target,p_value);
  end if;
  return p_id;
end;
$$;
