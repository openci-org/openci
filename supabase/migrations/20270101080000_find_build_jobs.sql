-- The same owner/repository can exist on multiple GitHub hosts. Only the
-- private signed event identifies its host. Expose a bounded member-only page.
create function public.find_build_jobs(
  p_team_id uuid, p_host text, p_repository text,
  p_pull_number bigint default null, p_commit_sha text default null,
  p_offset integer default 0
) returns table(
  job_id uuid, workflow text, status public.build_status,
  commit_sha text, latest_run_id uuid
)
language sql stable security definer set search_path = '' as $$
  select j.id, coalesce(j.workflow_name, b.workflow_path), j.status, j.head_sha, r.id
  from public.build_jobs j
    join public.team_members m on m.team_id=j.team_id
    join private.github_builds b on b.job_id=j.id
    join private.github_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
    left join public.build_runs r on r.team_id=j.team_id and r.job_id=j.id
  where j.team_id=p_team_id and m.user_id=(select auth.uid())
    and e.host=lower(p_host) and lower(e.full_name)=lower(p_repository)
    and (p_pull_number is not null or p_commit_sha is not null)
    and (p_pull_number is null or j.pull_request_number=p_pull_number)
    and (p_commit_sha is null or j.head_sha=lower(p_commit_sha))
  order by j.created_at desc,j.id desc
  limit 21 offset p_offset;
$$;
revoke execute on function public.find_build_jobs(uuid,text,text,bigint,text,integer)
  from public, anon;
grant execute on function public.find_build_jobs(uuid,text,text,bigint,text,integer)
  to authenticated;
