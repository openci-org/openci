-- Transactional smoke test for a freshly bootstrapped Compose installation.
-- No external GitHub calls or durable jobs. Run with psql -v ON_ERROR_STOP=1.
begin;
insert into auth.users(id) values (gen_random_uuid()) returning id as member_id \gset
insert into public.teams(name) values ('Trial') returning id as team \gset
insert into public.team_members(team_id,user_id) values (:'team',:'member_id');
insert into private.ci_on_connect(host,app_id,macos,require_consent) values ('fixture.invalid',42,true,true);
set local role genuineci_github_connector;
select set_config('genuineci.ci_consent', :'team' || ':555', true);
insert into public.github_repositories
  (team_id,host,app_id,installation_id,repository_id,owner_id,full_name,default_branch)
  values (:'team','fixture.invalid',42,33,555,11,'example/second-app','main');
reset role;
set local role gc_webhook;
select repository_id from public.github_repositories where team_id=:'team' and linux_ci
  and linux_workflows is null and macos_workflows is null for update \gset
insert into private.github_deliveries(delivery_id) values ('trial-event') on conflict do nothing returning 1;
insert into private.github_events(delivery_id,team_id,host,app_id,installation_id,repository_id,full_name,source)
  values ('trial-event',:'team','fixture.invalid',42,33,:repository_id,'example/second-app',
    '{"branch":"main","headSha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","pullNumber":null}');
reset role;
set local role gc_scheduler;
update private.github_events set attempts=attempts+1,due=null where delivery_id=(
 select delivery_id from private.active_events where delivery_id='trial-event'
 for update of active_events skip locked) returning delivery_id \gset
select private.schedule_workflow(:'delivery_id','genuineci/apps/test.dart','Test',null,
  repeat('a',40),null,false,'linux-medium') as job \gset
select private.schedule_workflow(:'delivery_id','genuineci/apps/mac.dart','Archive',null,
  repeat('a',40),null,false,'macos-latest') as mac_job \gset
reset role;
set local role genuineci_build_worker;
select job_id from private.github_builds where job_id=:'job' and machine='linux-medium' \gset
select job_id from private.github_builds where job_id=:'mac_job' and machine='macos-latest' \gset
rollback;
