-- Private migration ledger. Keep source IDs even after removal so rerunning
-- an old export can never recreate an account, team or revoked membership.
create table private.firebase_users (
  project text not null,
  firebase_uid text not null,
  reservation uuid not null unique default gen_random_uuid(),
  user_id uuid unique,
  provisioned boolean not null default false,
  primary key(project,firebase_uid)
);
create table private.firebase_teams (
  project text not null,
  firebase_team_id text not null,
  team_id uuid unique not null,
  manifest_digest text not null check (manifest_digest ~ '^[0-9a-f]{64}$'),
  imported_at timestamptz not null default now(),
  primary key(project,firebase_team_id)
);
create table private.firebase_jobs (
  project text not null,
  firebase_job_id text not null,
  job_id uuid unique not null,
  team_id uuid not null references private.firebase_teams(team_id),
  primary key(project,firebase_job_id)
);
revoke all on private.firebase_users,private.firebase_teams,private.firebase_jobs
  from public, anon, authenticated, service_role;
alter table private.firebase_users enable row level security;
alter table private.firebase_teams enable row level security;
alter table private.firebase_jobs enable row level security;
