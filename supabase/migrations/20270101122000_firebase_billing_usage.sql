-- Import only separately approved postpaid measurements. Keep the source run
-- identity across retries, even where history records only the final attempt.
alter table private.billing_runs
  add column firebase_project text,
  add column firebase_run_id text,
  add column firebase_evidence bytea,
  add unique(firebase_project,firebase_run_id);

create function private.import_firebase_usage(
  p_project text,p_team uuid,p_mode text,p_month date,p_execution jsonb,p_apply boolean default false
) returns text language plpgsql security invoker set search_path='' as $$
declare
  month_start timestamptz := p_month::timestamp at time zone 'Asia/Tokyo';
  source_run text := p_execution->>'runId';
  runner text := p_execution->>'runsOn';
  started bigint := (p_execution->>'startedAtMs')::bigint;
  observed bigint := (p_execution->>'observedAtMs')::bigint;
  ready bigint := ceil(1000*extract(epoch from (p_execution->>'vmReadyAt')::timestamptz))::bigint;
  measured_start bigint := greatest(started,ready,(1000*extract(epoch from month_start))::bigint);
  result public.build_status;
  job uuid;
  prior private.billing_runs;
  evidence bytea := sha256(convert_to(p_execution::text,'UTF8'));
begin
  if not coalesce(
    p_month=date_trunc('month',clock_timestamp() at time zone 'Asia/Tokyo')::date
    and p_mode in ('test','live') and p_apply is not null and btrim(source_run)<>''
    and p_execution->>'periodType'='postpaid'
    and p_execution->'statementClosed'='false'::jsonb
    and p_execution->'measurementIncomplete'='false'::jsonb
    and p_execution->>'outcome' in ('success','failure','cancelled','timed_out')
    and runner in ('linux-small','linux-medium','linux-large','linux-latest','macos-latest')
    and started>0 and ready is not null and p_execution->>'vmReadyAt' ~ '(Z|[+-][0-9]{2}:[0-9]{2})$'
    and observed=(p_execution->>'finishedAtMs')::bigint and observed>measured_start
    and observed<=1000*extract(epoch from now())
    and observed-measured_start=(p_execution->>'measuredMillis')::bigint,false)
  then raise exception 'Incomplete or inconsistent current-month evidence'; end if;
  result := case p_execution->>'outcome' when 'success' then 'succeeded'
    when 'failure' then 'failed' else p_execution->>'outcome' end;

  perform pg_advisory_xact_lock(hashtextextended(p_team::text,1));
  perform from private.billing_accounts a where a.team_id=p_team
    and a.firebase_team_id=p_execution->>'teamId' and a.registered and a.mode=p_mode
    and a.consent_at<=to_timestamp(started/1000.0) for share;
  if not found then raise exception 'Unverified postpaid job or consent'; end if;
  select j.job_id into job from private.firebase_jobs j
    join private.firebase_teams t using(project,team_id)
    where j.project=p_project and j.team_id=p_team and j.firebase_job_id=p_execution->>'jobId'
      and t.firebase_team_id=p_execution->>'teamId' for share of j,t;
  -- An existing installation may have imported the team's job history before
  -- the generic importer. Reject even a partial overlap of the two ledgers.
  if to_regclass('genuineci_admin.legacy_jobs') is not null then
    if exists(select from genuineci_admin.legacy_jobs where team_id=p_team or
       (project=p_project and (source_team_id=p_execution->>'teamId' or source_id=p_execution->>'jobId')))
    then
      if exists(select from private.firebase_teams where team_id=p_team or
           (project=p_project and firebase_team_id=p_execution->>'teamId')) or
         exists(select from private.firebase_jobs where project=p_project and firebase_job_id=p_execution->>'jobId') or
         exists(select from genuineci_admin.legacy_jobs where (team_id=p_team or
           (project=p_project and source_team_id=p_execution->>'teamId')) and
           (team_id,project,source_team_id) is distinct from (p_team,p_project,p_execution->>'teamId'))
      then raise exception 'Ambiguous Firebase job mapping'; end if;
      select job_id into strict job from genuineci_admin.legacy_jobs
        where project=p_project and team_id=p_team and source_team_id=p_execution->>'teamId'
          and source_id=p_execution->>'jobId' for share;
    end if;
  end if;
  if job is null then raise exception 'Unverified postpaid job or consent'; end if;
  if exists(select from private.billing_statements where team_id=p_team and mode=p_mode and month=p_month)
    or exists(select from private.build_requests where team_id=p_team)
    or exists(select from private.billing_runs where team_id=p_team and mode=p_mode and
      (outcome is null or active or (incomplete and observed_at>=month_start)))
  then raise exception 'Closed statement or unsettled target usage'; end if;

  select * into prior from private.billing_runs
    where firebase_project=p_project and firebase_run_id=source_run for share;
  if found then
    if (prior.team_id,prior.job_id,prior.mode,prior.firebase_evidence) is distinct from
      (p_team,job,p_mode,evidence) then raise exception 'Changed usage replay'; end if;
    return 'existing';
  end if;
  if exists(select from private.billing_runs where team_id=p_team and mode=p_mode
    and (firebase_run_id is null or job_id=job)
    and started_at<to_timestamp(observed/1000.0) and observed_at>to_timestamp(measured_start/1000.0))
  then raise exception 'Overlapping usage at cutover'; end if;
  if not p_apply then return 'ready'; end if;
  insert into private.billing_runs(run_id,job_id,team_id,mode,machine,started_at,observed_at,
    outcome,firebase_project,firebase_run_id,firebase_evidence)
  values(gen_random_uuid(),job,p_team,p_mode,runner,to_timestamp(measured_start/1000.0),
    to_timestamp(observed/1000.0),result,p_project,source_run,evidence);
  return 'imported';
end;
$$;
revoke execute on function private.import_firebase_usage(text,uuid,text,date,jsonb,boolean)
  from public,anon,authenticated,service_role,genuineci_billing;
