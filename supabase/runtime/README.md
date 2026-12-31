# Self-hosted CI Dashboard

The `dashboard` profile runs Kong, Flutter web, Auth, REST, Realtime and the
signed GitHub webhook alongside Postgres, the planner and the build runtime. It
assumes an existing
[Supabase Postgres 17 installation](https://supabase.com/docs/guides/self-hosting/docker)
with the [repository migrations](../migrations) applied.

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
`GITHUB_DASHBOARD_URL`. Keep the [worker](../functions/INCUS.md) and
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

Public signup is disabled. Provision a verified account via the private Auth
admin API and add its user ID to the repository team's `public.team_members`.
Open a matching PR, click the GenuineCI Check's Details link and sign in with
the six-digit OTP. Verify `/?build=<job UUID>` opens the running job and the
authenticated WebSocket receives log inserts. A nonmember should see no job
data. The link itself grants no access.
