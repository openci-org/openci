# Self-hosted CI Dashboard

For a fresh installation, automated deployment, monitoring and recovery, use
[the operator guide](OPERATIONS.md). The manual steps below describe an existing
database. For an imported team see [the cutover procedure](CUTOVER.md).

The `dashboard` profile runs Kong, Flutter web, Auth, REST, Realtime, the
Dashboard API and the signed GitHub webhook alongside Postgres, the planner and
the build runtime. It assumes an existing
[Supabase Postgres 17 installation](https://supabase.com/docs/guides/self-hosting/docker)
with the [repository migrations](../migrations) applied.

The optional [Lightning profile](../functions/LIGHTNING.md) adds private,
file-backed Supabase Storage for Android release and iOS archive bases.

## Prepare the existing database

1. Drain active builds. Back up the data and the Vault key separately. Set
   `POSTGRES_DATA_VOLUME` and `POSTGRES_CONFIG_VOLUME` to the existing Docker
   volume names. Stop the previous database container before Compose starts
   `db`. Never run two servers against the same data directory.
2. Verify password logins for `supabase_auth_admin`, `authenticator` and
   `supabase_admin`. Use `\password` in a trusted psql session to provision
   missing credentials. The existing volume retains its role passwords when
   environment variables change.
3. As `supabase_admin`, run
   `create schema if not exists _realtime authorization supabase_admin;`. Verify
   the schema owner, logical replication and the inclusion of
   `public.build_log_chunks` in the `supabase_realtime` publication.

## Configure the host

Export `SUPABASE_NETWORK` (existing private Docker network), `INCUS_CA_FILE`
(absolute PEM path) and `DASHBOARD_ORIGIN` (HTTPS origin without a path or
trailing slash). Compose passes this origin to GitHub Checks as
`GITHUB_DASHBOARD_URL` unless `DASHBOARD_WEB_ORIGIN` overrides the browser
origin. Keep the [worker](../functions/INCUS.md) and
[GitHub](../functions/GITHUB.md) settings in `supabase/.env.build` and
`supabase/.env.webhook`. Protect all server env files with mode `0600`.

Create the following files under `supabase/`. Use the existing JWT signing
secret for Auth, REST and the Realtime API. Database URLs target
`db:5432/postgres`. Percent-encode passwords in URLs.

| File            | Settings                                                                                                               |
| --------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `.env.db`       | `POSTGRES_PASSWORD`, `POSTGRES_DB=postgres`, `JWT_SECRET`, `JWT_EXP`                                                   |
| `.env.auth`     | `GOTRUE_DB_DATABASE_URL` as `supabase_auth_admin`, `GOTRUE_JWT_SECRET`, SMTP settings below                            |
| `.env.rest`     | `PGRST_DB_URI` as `authenticator`, `PGRST_JWT_SECRET`                                                                  |
| `.env.realtime` | `DB_PASSWORD` for `supabase_admin`, `API_JWT_SECRET`, `METRICS_JWT_SECRET`, `SECRET_KEY_BASE`, persistent `DB_ENC_KEY` |
| `.env.kong`     | `SUPABASE_PUBLISHABLE_KEY` (`sb_publishable_` prefix) and `ANON_KEY` (signed JWT with role `anon`)                     |

For OTP delivery set `GOTRUE_SMTP_HOST`, `GOTRUE_SMTP_PORT`, `GOTRUE_SMTP_USER`,
`GOTRUE_SMTP_PASS`, `GOTRUE_SMTP_ADMIN_EMAIL` and `GOTRUE_SMTP_SENDER_NAME`. For
[Cloudflare SMTP](https://developers.cloudflare.com/email-service/api/send-emails/smtp/),
use `smtp.mx.cloudflare.net` on port `465` with implicit TLS, user `api_token`,
an Email Sending token and a From address on the configured sending subdomain.
Workers Free requires verified recipients. For isolated testing only, add
`--profile test-inbox` and use `mailpit:1025` without SMTP credentials. Keep the
inbox private.

## Connect GitHub and Vault

Set the GitHub App's OAuth callback to
`<DASHBOARD_ORIGIN>/functions/v1/github-app/callback`. Compose supplies that URL
and the Dashboard origin to `github-app`. Keep the signed webhook at
`<DASHBOARD_ORIGIN>/functions/v1/github-webhook`. Kong disables proxy access and
error logs because upstream failures can include the OAuth callback query. Check
individual service health and logs when troubleshooting. Disable query string
and request body logging at any upstream proxy.

The Dashboard API reads `supabase/.env.dashboard-api`. Configure it as follows.

- `SUPABASE_URL=http://kong:8000` and `SUPABASE_ANON_KEY` set to the
  **publishable key** from `.env.kong`. Dashboard functions use these to verify
  the caller's bearer token with Auth.
- `GITHUB_APP_ID`, `GITHUB_APP_SLUG`, `GITHUB_APP_CLIENT_ID` and
  `GITHUB_APP_CLIENT_SECRET` for the [GitHub App](../functions/GITHUB.md). Set
  `GITHUB_API_BASE_URL` for GitHub Enterprise.
- `SUPABASE_DB_URL` for the dedicated GitHub connection login and
  `TEAM_SECRETS_DB_URL` for the separate
  [secret writer login](../functions/SECRETS.md). Each function receives only
  its own database URL. Keep the App private key, webhook secret and Incus
  credentials out of this file.

Grant `genuineci_github_connector` to the GitHub login and
`genuineci_secret_writer` to the writer login, both `with inherit false`. Use
direct PostgreSQL connections that support `SET ROLE` at startup. Use an owner
policy in `private.ci_on_connect` for new repositories or register an explicit
team, repository and Linux workflow list in `private.github_ci_enrollments`
before connecting.

## Optional AI edits to workflow drafts

Apply the [workflow quota](../migrations/20270101140000_workflow_ai.sql) and
[draft storage](../migrations/20270101141000_flow_drafts.sql) migrations. After
host configuration, set `GEMINI_API_KEY` in `supabase/.env.dashboard-api`. Use a
single-quoted value on one line and keep file permissions at 0600. Only the
`workflow-ai` worker receives the key. Keep it out of Flutter builds, repository
secrets used by CI jobs and client requests.

The default model is
[Gemini Helium](https://aistudio.google.com/docs/models/gemini-helium)
(`gemini-helium`). To override it, set `WORKFLOW_AI_MODEL` to a Gemini API model
that supports structured JSON output and minimal thinking. Recreate
`dashboard-api` and Kong when deploying the route. Without a key the endpoint
returns HTTP 503. Manual editing stays available.

`POST /functions/v1/workflow-ai` verifies the caller's session, team membership
and active GitHub connection. The platform account must have a confirmed email.
A proposal sends the instruction (up to 800 Unicode characters), branch and
ordered push and pull request steps to the Google Gemini API. Keep secrets and
source code out of instructions. The worker has no GitHub or Vault credentials
and returns only a validated flow for review. It never runs a build or writes a
repository file.

The database allows 20 attempts per account per UTC day across all teams. Each
provider request consumes one attempt even on failure. HTTP 429 means the daily
allowance is exhausted. HTTP 422 indicates an unsupported request or refusal.
HTTP 502 indicates a provider failure or an invalid proposal.

## Deploy and verify

From the repository root, export the same public `SUPABASE_PUBLISHABLE_KEY` used
by Kong. Only the public URL and publishable key belong in Flutter.

```sh
(cd apps/dashboard && ../../.fvm/flutter_sdk/bin/flutter build web --release --no-web-resources-cdn \
  --dart-define=SUPABASE_URL="$DASHBOARD_ORIGIN" \
  --dart-define=SUPABASE_PUBLISHABLE_KEY="$SUPABASE_PUBLISHABLE_KEY")
docker compose -p genuineci-build -f supabase/runtime/compose.yaml --profile dashboard up -d --build
```

For a separate build host, copy `apps/dashboard/build/web` to the server and set
`DASHBOARD_WEB_ROOT` to its absolute path. Forward HTTPS and WebSocket upgrades
only to Kong at `127.0.0.1:8000` (override with `KONG_HTTP_PORT`). Keep the
webhook port, database, build workers and Incus API private.

The default profile disables public signup. Provision a verified account via the
private Auth admin API or sign up if enabled. Add its user ID to the repository
team's `public.team_members`. Connect a test repository from the team's GitHub
settings. Verify the browser returns through `/github-auth.html`. Create, update
and delete a disposable secret and check that its saved value is never returned.
Open a matching PR, click the GenuineCI Check's Details link and sign in with
the six-digit OTP. Verify `/?build=<job UUID>` opens the running job and the
authenticated WebSocket receives log inserts. A nonmember should see no job
data. The link itself grants no access.
