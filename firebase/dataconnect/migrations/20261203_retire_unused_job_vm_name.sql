-- Run after the connectors and schema have retired the job-side VM name.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

LOCK TABLE public.build_jobs IN ACCESS EXCLUSIVE MODE;
LOCK TABLE public.build_job_dispatches IN SHARE MODE;

DO $migration$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.build_jobs j
    WHERE j.vm_name IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.build_job_dispatches d
      WHERE d.job_id = j.id AND d.vm_name = j.vm_name
    )
  ) THEN
    RAISE EXCEPTION 'A build job VM name is missing from its own dispatch history';
  END IF;
END;
$migration$;

ALTER TABLE public.build_jobs DROP COLUMN vm_name;

COMMIT;
