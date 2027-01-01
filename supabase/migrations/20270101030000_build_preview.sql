-- Expose only the Hosting link and expiry, never the worker's private build row.
create function public.build_preview(p_job_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('url', b.preview->>'url', 'expiresAt', b.preview->>'expiresAt')
  from public.build_jobs j
    join public.team_members m on m.team_id=j.team_id
    join private.github_builds b on b.job_id=j.id
    join private.github_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
  where j.id=p_job_id and m.user_id=(select auth.uid()) and j.status='succeeded'
    and j.pull_request_number>0 and j.pull_request_number::text=e.source->>'pullNumber'
    and not (e.source ? 'forkRepositoryId')
    and b.preview->>'url' ~ ('^https://[a-z0-9]+(-[a-z0-9]+)*--openci-pr-'
      || j.pull_request_number || '-[a-z0-9]{1,32}\.web\.app/?$')
    and case when b.preview->>'expiresAt' ~ '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}(\d{3})?Z$'
              and pg_input_is_valid(b.preview->>'expiresAt', 'timestamptz')
      then (b.preview->>'expiresAt')::timestamptz > now() end;
$$;
revoke execute on function public.build_preview(uuid) from public, anon;
grant execute on function public.build_preview(uuid) to authenticated;
