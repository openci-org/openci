-- Run after migrations in a new installation. The scheduler and the webhook
-- bypass RLS only on their granted tables. Neither login can read Vault.
grant usage on schema private,public to gc_webhook,gc_scheduler;
grant select on public.github_repositories,private.github_builds,
  private.github_events,private.active_events,public.build_jobs to gc_webhook;
grant insert,select on private.github_deliveries to gc_webhook;
grant update(needs_authorization) on public.github_repositories to gc_webhook;
grant insert,update(due) on private.github_events to gc_webhook;
grant update(status,finished_at,cancel_requested_at) on public.build_jobs to gc_webhook;

grant select on private.github_dispatch,private.github_events,private.active_events,
  private.linked_events,private.github_builds,private.build_number_floors,
  public.build_jobs,public.teams to gc_scheduler;
grant update(wake_token,wake_until) on private.github_dispatch to gc_scheduler;
grant update(due,attempts,source) on private.github_events to gc_scheduler;
grant update(due) on private.active_events to gc_scheduler;
grant update(name) on public.teams to gc_scheduler;
grant insert,update on public.build_jobs to gc_scheduler;
grant insert,update(check_id,due,attempts) on private.github_builds to gc_scheduler;
grant insert,update(machine),select(job_id) on private.build_requests to gc_scheduler;
grant usage on schema pgmq to gc_scheduler;
grant insert,select on pgmq.q_genuineci_builds to gc_scheduler;
grant usage on sequence pgmq.q_genuineci_builds_msg_id_seq to gc_scheduler;
grant execute on function private.schedule_workflow(text,text,text,text,text,text,boolean,text),
  private.workflow_enabled(private.active_events,text,text),
  private.enqueue_build(uuid,jsonb,integer) to gc_scheduler;
