-- Drafts contain editable choices only. Saving one never authorizes a build,
-- writes a repository file or stores credentials, prompts or source text.
create function private.valid_flow_spec(spec jsonb)
returns boolean language plpgsql immutable strict set search_path = '' as $$
declare
  fields constant text[] := array['name','branch','push','pullRequest'];
  name text := spec->>'name';
  branch text := spec->>'branch';
  steps jsonb;
begin
  if jsonb_typeof(spec) <> 'object' then return false; end if;
  if not (spec ?& fields) or spec - fields <> '{}'::jsonb
    or jsonb_typeof(spec->'name') <> 'string'
    or jsonb_typeof(spec->'branch') <> 'string'
    or jsonb_typeof(spec->'push') <> 'array'
    or jsonb_typeof(spec->'pullRequest') <> 'array'
  then return false; end if;

  -- Match FlowSpec's Unicode scalar count and its C0/C1, line and bidi guards.
  if length(name) not between 1 and 64
    or name collate "C" ~ U&'[\0001-\001F\007F-\009F\2028-\202E\2066-\2069]'
    or name collate "C" ~ U&'(^[ \00A0\1680\2000-\200A\202F\205F\3000\FEFF]|[ \00A0\1680\2000-\200A\202F\205F\3000\FEFF]$)'
    or length(branch) not between 1 and 128 or branch = 'HEAD'
    or branch collate "C" !~ '^[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$'
    or branch ~ '([.][.]|[.]$|[.]lock(/|$))'
  then return false; end if;

  foreach steps in array array[spec->'push',spec->'pullRequest'] loop
    if jsonb_array_length(steps) > 6 or jsonb_array_length(steps) <> (
      select count(distinct step) from jsonb_array_elements_text(steps) as s(step)
      where step in ('format','analyze','test','apk','web','ios')
    ) then return false; end if;
  end loop;
  return spec->'push' <> '[]'::jsonb or spec->'pullRequest' <> '[]'::jsonb;
end;
$$;
revoke execute on function private.valid_flow_spec(jsonb)
  from public, anon, authenticated, service_role;

create table public.flow_drafts (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams(id) on delete cascade,
  host text not null,
  app_id bigint not null,
  repository_id bigint not null,
  path text not null check (
    length(path) <= 255 and strpos(path, '..') = 0
    and path collate "C" ~ '^(genuineci|openci)/(?!(generated|lib|test|tool)/)([A-Za-z0-9_-]+/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*[.]dart$'
  ),
  spec jsonb not null check (private.valid_flow_spec(spec)),
  version integer not null default 1 check (version > 0),
  foreign key (host,app_id,repository_id)
    references public.github_repositories(host,app_id,repository_id)
    on delete cascade on update cascade,
  unique (team_id,host,app_id,repository_id,path)
);

alter table public.flow_drafts enable row level security;
revoke all on public.flow_drafts from public, anon, authenticated, service_role;
grant select (id,team_id,repository_id,path,spec,version) on public.flow_drafts to authenticated;
create policy "Members read drafts for an authorized repository"
on public.flow_drafts for select to authenticated using (
  team_id in (select team_id from public.team_members where user_id = (select auth.uid()))
  and (
    select count(*) = 1 and bool_and(r.host = flow_drafts.host and r.app_id = flow_drafts.app_id)
    from public.github_repositories r
    where r.team_id = flow_drafts.team_id and r.repository_id = flow_drafts.repository_id
      and not r.needs_authorization
  )
);

-- The Dashboard knows the numeric repository ID, which isn't globally unique
-- across GitHub hosts or Apps. Reject ambiguous matches. Hold the membership
-- and connection locks until the edit commits so revocation cannot race it.
create function private.flow_draft_repository(p_team_id uuid, p_repository_id bigint)
returns public.github_repositories language plpgsql set search_path = '' as $$
declare
  repo public.github_repositories;
begin
  select r.* into strict repo from public.github_repositories r
    join public.team_members m on m.team_id = r.team_id
    where m.team_id = p_team_id and m.user_id = auth.uid()
      and r.repository_id = p_repository_id and not r.needs_authorization
    for share of m, r;
  return repo;
exception when no_data_found or too_many_rows then
  raise insufficient_privilege;
end;
$$;
revoke execute on function private.flow_draft_repository(uuid,bigint)
  from public, anon, authenticated, service_role;

create function public.save_flow_draft(
  p_team_id uuid, p_repository_id bigint, p_id uuid, p_version integer, p_path text, p_spec jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  repo public.github_repositories := private.flow_draft_repository(p_team_id,p_repository_id);
  draft public.flow_drafts;
begin
  if p_id is null and p_version is null then
    insert into public.flow_drafts(team_id,host,app_id,repository_id,path,spec)
    values (p_team_id,repo.host,repo.app_id,p_repository_id,p_path,p_spec)
    returning * into draft;
  else
    update public.flow_drafts set path=p_path, spec=p_spec, version=version+1
    where id=p_id and version=p_version and team_id=p_team_id
      and host=repo.host and app_id=repo.app_id and repository_id=p_repository_id
    returning * into draft;
    if not found then raise sqlstate 'PT409' using message='flow_draft_conflict'; end if;
  end if;
  return jsonb_build_object('id',draft.id,'repository_id',draft.repository_id,
    'version',draft.version,'path',draft.path,'spec',draft.spec);
exception when unique_violation then
  raise sqlstate 'PT409' using message='flow_draft_conflict';
end;
$$;

create function public.delete_flow_draft(
  p_team_id uuid, p_repository_id bigint, p_id uuid, p_version integer
) returns void language plpgsql security definer set search_path = '' as $$
declare
  repo public.github_repositories := private.flow_draft_repository(p_team_id,p_repository_id);
begin
  delete from public.flow_drafts
  where id=p_id and version=p_version and team_id=p_team_id
    and host=repo.host and app_id=repo.app_id and repository_id=p_repository_id;
  if not found then raise sqlstate 'PT409' using message='flow_draft_conflict'; end if;
end;
$$;

revoke execute on function public.save_flow_draft(uuid,bigint,uuid,integer,text,jsonb),
  public.delete_flow_draft(uuid,bigint,uuid,integer)
  from public, anon, authenticated, service_role;
grant execute on function public.save_flow_draft(uuid,bigint,uuid,integer,text,jsonb),
  public.delete_flow_draft(uuid,bigint,uuid,integer) to authenticated;
