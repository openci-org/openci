-- Queue a site's live deployments in order. A late retry still has to pass
-- the branch-tip check in the worker. PR channels and other sites run freely.
alter table private.build_requests add column live_site text;

create function private.mark_live_hosting() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update private.build_requests r
    set live_site=jsonb_build_array(e.host,e.repository_id,new.workflow_path)::text
    from private.github_events e
    where r.job_id=new.job_id and e.delivery_id=new.delivery_id
      and e.source->>'pullNumber' is null and not (e.source ? 'releaseId')
      and exists (select from private.delivery_secrets d
        join public.team_secrets s on s.id=d.secret_id and s.team_id=e.team_id
        where d.host=e.host and d.app_id=e.app_id and d.repository_id=e.repository_id
          and d.event='hosting' and d.production_branch=e.source->>'branch'
          and new.workflow_path=any(d.workflows));
  return new;
end;
$$;
revoke execute on function private.mark_live_hosting() from public,anon,authenticated;
create trigger mark_live_hosting after insert on private.github_builds
  for each row execute function private.mark_live_hosting();

create or replace view private.next_build_request as
  select r.job_id, q.msg_id as message_id
  from pgmq.q_genuineci_builds q
  left join private.build_requests r on r.message_id=q.msg_id
  left join public.build_jobs j on j.id=r.job_id
  cross join private.build_dispatch d
  cross join (
    select count(*) as used, count(*) filter (where machine='macos-latest') as macs
    from private.build_requests where slot is not null
  ) busy
  where r.slot is null and q.vt<=clock_timestamp()
    and (
      -- Cancelled or deleted jobs need acknowledgement but no VM slot.
      j.status is distinct from 'queued' or
      (busy.used<d.capacity and not exists (
        select from private.build_requests earlier where earlier.live_site=r.live_site
          and earlier.message_id<r.message_id
      ) and (
        d.macos_capacity is null or
        case when r.machine='macos-latest' then busy.macs<d.macos_capacity
          else busy.used-busy.macs<d.capacity-d.macos_capacity end
      ))
    )
  order by q.msg_id limit 1;
