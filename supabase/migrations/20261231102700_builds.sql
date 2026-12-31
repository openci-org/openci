-- One job is one request for a build. A run owns its VM and ordered steps.
-- Composite keys keep every descendant in the same tenant as its parent.
create type public.build_status as enum (
  'queued', 'running', 'succeeded', 'failed', 'cancelled', 'timed_out'
);

create table public.build_jobs (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams on delete cascade,
  status public.build_status not null default 'queued',
  timeout_seconds integer not null default 3600 check (timeout_seconds between 1 and 86400),
  created_at timestamptz not null default now(),
  cancel_requested_at timestamptz,
  finished_at timestamptz,
  unique (team_id, id)
);

create table public.build_runs (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null,
  job_id uuid not null unique,
  status public.build_status not null default 'running',
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  unique (team_id, id),
  foreign key (team_id, job_id) references public.build_jobs(team_id, id) on delete cascade
);

create table public.build_steps (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null,
  run_id uuid not null,
  position integer not null check (position > 0),
  status public.build_status not null default 'running',
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  exit_code integer check (exit_code >= 0),
  unique (run_id, position),
  unique (team_id, run_id, id),
  foreign key (team_id, run_id) references public.build_runs(team_id, id) on delete cascade
);

create table public.build_log_chunks (
  team_id uuid not null,
  run_id uuid not null,
  step_id uuid not null,
  sequence integer not null check (sequence > 0),
  entries jsonb not null check (jsonb_typeof(entries) = 'array' and octet_length(entries::text) <= 65536),
  created_at timestamptz not null default now(),
  primary key (step_id, sequence),
  foreign key (team_id, run_id, step_id) references public.build_steps(team_id, run_id, id) on delete cascade
);

create index on public.build_log_chunks (team_id, run_id);
create index on public.build_log_chunks (created_at);

do $$
declare
  relation regclass;
begin
  foreach relation in array array[
    'public.build_jobs'::regclass, 'public.build_runs'::regclass,
    'public.build_steps'::regclass, 'public.build_log_chunks'::regclass
  ] loop
    execute format('alter table %s enable row level security', relation);
    execute format('revoke all on %s from public, anon, authenticated', relation);
    execute format('grant select on %s to authenticated', relation);
    execute format('create policy team_read on %s for select to authenticated
      using (team_id in (select team_id from public.team_members where user_id = (select auth.uid())))', relation);
  end loop;
end;
$$;

-- Subscribe to INSERT with a run_id filter. Deletes do not carry log data.
alter publication supabase_realtime add table public.build_log_chunks;
