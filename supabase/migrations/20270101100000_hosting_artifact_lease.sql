create or replace view private.artifact_leases as
  select r.job_id,r.owner,r.run_id,r.artifact_hash,g.id golden,g.package,g.flutter,g.expires_at
  from private.build_requests r
    join public.build_jobs j on j.id=r.job_id and j.team_id=r.team_id
    join public.build_runs u on u.id=r.run_id and u.job_id=j.id
    join public.build_steps s on s.run_id=u.id and s.status='running'
    left join private.active_goldens g on g.job_id=j.id and g.team_id=j.team_id
    left join private.github_builds b on b.job_id=j.id and b.machine=r.machine
    left join private.active_events e on e.delivery_id=b.delivery_id and e.team_id=j.team_id
  where not r.recovering and r.deadline>clock_timestamp()
    and r.heartbeat_at>clock_timestamp()-interval '2 minutes'
    and j.status='running' and j.cancel_requested_at is null and u.status='running'
    and ((g.id is not null and r.machine='linux-medium' and s.position=2)
      or (not (e.source ? 'forkRepositoryId')
        -- The two Hosting previews create their output directory in step 6.
        -- Issue the bearer only to the final Dart command, never to mkdir.
        and s.position=case when b.machine<>'macos-latest' and e.host='github.com'
          and e.full_name='openci-org/openci' and j.pull_request_number>0
          and b.workflow_path ~ '^(genuineci|openci)/apps/(dashboard/web/hosting|website/website_cicd)\.dart$'
          then 7 else 6 end
        and private.workflow_enabled(e,b.workflow_path,b.machine)
        and j.repository_full_name=e.full_name and j.head_sha=e.source->>'headSha'));
