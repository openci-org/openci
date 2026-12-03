-- Run after the updated connectors and schema are live.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

LOCK TABLE public.build_jobs, public.webhook_tasks IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.build_job_dispatches IN SHARE MODE;

DO $migration$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.build_jobs
    WHERE workflow_id IS NOT NULL OR workflow_run_id IS NOT NULL
      OR failure_summary_status IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Build jobs contain workflow IDs or failure summary status';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.webhook_tasks WHERE retry_count IS DISTINCT FROM 0
  ) THEN
    RAISE EXCEPTION 'Webhook tasks contain a retry count other than zero';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.build_jobs j
    WHERE j.vm_name IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.build_job_dispatches d
      WHERE d.job_id = j.id AND d.vm_name = j.vm_name
    )
  ) THEN
    RAISE EXCEPTION 'A build job VM name is missing from its own dispatch history';
  END IF;
END
$migration$;

ALTER TABLE public.build_jobs
  DROP COLUMN workflow_id,
  DROP COLUMN workflow_run_id,
  DROP COLUMN failure_summary_status,
  DROP COLUMN vm_name;
ALTER TABLE public.webhook_tasks DROP COLUMN retry_count;

COMMIT;
