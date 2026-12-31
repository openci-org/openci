create schema if not exists private;
create extension if not exists pgcrypto with schema extensions;

-- Only the authenticated user's teams can see their repository metadata.
-- One GitHub App can serve multiple teams, but never for the same repository.
create table public.github_repositories (
  team_id uuid not null references public.teams(id) on delete cascade,
  host text not null,
  app_id bigint not null,
  installation_id bigint not null,
  repository_id bigint not null,
  owner_id bigint not null,
  full_name text not null,
  default_branch text not null,
  needs_authorization boolean not null default false,
  verified_at timestamptz not null default now(),
  primary key (host, app_id, repository_id)
);

create index on public.github_repositories (team_id);
create index on public.github_repositories (host, app_id, installation_id);
alter table public.github_repositories enable row level security;
revoke all on public.github_repositories from public, anon, authenticated;
grant select on public.github_repositories to authenticated;
create policy "Members can see their team's GitHub repositories"
on public.github_repositories for select to authenticated
using (team_id in (select team_id from public.team_members where user_id = (select auth.uid())));

-- The short-lived decryption key is held only by the initiating Dashboard.
-- Removing the membership invalidates every unfinished authorization.
create table private.github_authorizations (
  key_hash bytea primary key,
  user_id uuid not null,
  team_id uuid not null,
  host text not null,
  app_id bigint not null,
  renew_id bigint,
  credential bytea not null,
  expires_at timestamptz not null default now() + interval '10 minutes',
  foreign key (team_id, user_id) references public.team_members(team_id, user_id) on delete cascade
);

create index on private.github_authorizations (expires_at);
create table private.github_deliveries (
  delivery_id text primary key,
  received_at timestamptz not null default now()
);

revoke all on private.github_authorizations, private.github_deliveries from public, anon, authenticated;
alter table private.github_authorizations enable row level security;
alter table private.github_deliveries enable row level security;
