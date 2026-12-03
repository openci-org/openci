-- Apply after deploying the builds, dispatch and webhooks connectors and the
-- reduced SQL Connect schema. Run as the owner of the public schema.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

LOCK TABLE public.build_jobs, public.webhook_tasks IN ACCESS EXCLUSIVE MODE;

DO $migration$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.build_jobs
    WHERE workflow_id IS NOT NULL OR workflow_run_id IS NOT NULL
      OR failure_summary_status IS NOT NULL
  ) OR EXISTS (
    SELECT 1 FROM public.webhook_tasks WHERE retry_count IS DISTINCT FROM 0
  ) THEN
    RAISE EXCEPTION 'A retired field contains a value that must be preserved';
  END IF;
END;
$migration$;

ALTER TABLE public.build_jobs
  DROP COLUMN workflow_id,
  DROP COLUMN workflow_run_id,
  DROP COLUMN failure_summary_status;
ALTER TABLE public.webhook_tasks DROP COLUMN retry_count;

COMMIT;
