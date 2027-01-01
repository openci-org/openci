# Operating a dedicated GenuineCI host

## Install from a reviewed revision

Use a dedicated Linux host or VM. Keep the deployment checkout, Docker daemon,
database and management network inaccessible to CI guests. Install Docker with
Compose v2, Git, the repository's pinned Flutter SDK (including Dart), and age.
The optional timer examples use systemd and flock. Use a dedicated operator
account. Anyone with Docker access can read the host's credentials.

1. Clone the repository at the reviewed commit. Run
   `dart pub get --enforce-lockfile` from `supabase/`. Run all commands below
   there. Use a clean environment. Inherited Compose environment variables
   override an env file.
2. Prepare [Incus and ZFS](../functions/INCUS.md), plus
   [Orchard](../functions/ORCHARD.md) for macOS. Configure a
   [dedicated GitHub App](../functions/GITHUB.md) and OTP SMTP delivery. Leave
   webhook delivery and public ingress off until verified.
3. Copy [host.example.json](host.example.json) outside the checkout, set mode
   0600 and fill in the blanks. Use absolute paths for an existing CA file and
   Flutter web directory. Set `origin` to Kong's HTTPS origin. Omit the trailing
   slash. If the public Dashboard lives elsewhere, add `webOrigin` for OAuth
   return, Check links and billing. Serve `github-auth.html` on that exact Web
   origin. Register the GitHub callback under the **API** origin. For Enterprise
   use the full HTTPS API base including `/api/v3`.
4. Set `githubOwnerId` to the numeric ID of a trusted installation owner for
   automatic CI on new Dashboard connections. The default null setting leaves
   unapproved connections paused. Enabling this policy trusts new repositories
   from that owner with eligible team secrets. Keep fork and delivery policies
   separate. Set `macos` only when Orchard is configured in `build`. Signup is
   off by default. Enable it intentionally for a new public installation, or
   import accounts before signing in.
5. Run the following commands for **empty volumes**. The generator refuses
   existing settings. Keep `.env.*` private and preserve the single-quoted
   format. Never print the full Compose configuration or dump container env.

```sh
dart tool/host.dart configure /etc/genuineci/install.json
dart tool/host.dart init
```

Build [Flutter web](README.md#deploy-and-verify) using only `origin` and
`SUPABASE_PUBLISHABLE_KEY` from `.env.kong`. Copy the output to `webRoot`. Keep
the release SHA and build artifacts for recovery. The full profile enables
private Storage for [artifacts](../functions/ARTIFACTS.md) and Lightning. Cloud
[billing](../functions/BILLING.md) requires separate opt-in and reconciliation.

```sh
dart tool/host.dart deploy
dart tool/host.dart check
```

Publish only Kong's loopback port through a trusted HTTPS proxy supporting
WebSockets. Keep PostgreSQL, the worker, Storage, the second local webhook port
and Docker private. Verify OTP, repository authorization, a disposable PR and
its Check link. Replay any GitHub deliveries missed during maintenance.

## Dashboard administrators

Apply the platform admin and dashboard migrations before serving the new UI. No
account is an administrator by default. A database owner can grant access after
verifying the intended Supabase Auth UUID and confirmed address. Supply both as
psql variables over a private database connection.

```sql
insert into private.admin_users(user_id, is_admin)
select id, true from auth.users
where id = :'user_id'::uuid and lower(email) = lower(:'email')
  and email_confirmed_at is not null and deleted_at is null
on conflict (user_id) do update set is_admin = true
returning user_id, is_admin;
```

Check that exactly one row was returned. To revoke the grant, set
`private.admin_users.is_admin` to false for that UUID. Every operations RPC
checks the grant and current verified address. Changing the address invalidates
the grant. The application never grants platform privileges to team owners.

The Admin screen covers completed runs over 24 hours and signups over seven
days. Alerts are checked when the operator opens the bell. Support messages open
in the operator's mail client. Mark contact only after sending. Resetting a
balance requires confirmation and posts a whole-yen credit for the current Japan
month. Usage records, fractional estimates and closed invoices are preserved.

## Deploy and monitor

`deploy` builds the planner, pauses dispatch, refuses active VMs, applies new
SQL files in order, recreates the application containers, verifies private
buckets and the gateway and then resumes dispatch. Deployments have downtime. On
failure inspect the cause and run again. A busy deployment leaves dispatch
paused so existing VMs can finish. After an interrupted deployment, check the
schema and services before using `activate`. Revert application code with a
compatible forward commit. Use a separate restore for incompatible changes.

`init` creates an append-only migration ledger. Edited, reordered or missing
applied files block deployment. For an existing installation, first reconcile
the schema, roles and volumes against a restored copy. Do not initialize or
blindly baseline a running database. Database image upgrades, host secrets, CA
files and Dashboard builds have their own maintenance windows.

For pull-based CD use a clean dedicated clone with read-only origin access.
Protect `genuineci-deploy` and restrict promotion to reviewed, tested commits by
operators. A commit promoted here can execute arbitrary code on the host. Do not
grant promotion or host access to PR jobs. `dart tool/host.dart update` requires
a fast-forward, stops services with bind-mounted source before switching
revisions and records success in `.env.deployed`. Disable timers during manual
changes. Take a backup before promoting a release.

`check` fails on missing services, database filesystem use at 90%, stale
heartbeats, exhausted discovery or Check retries, queue delays above 30 minutes
and paused dispatch. It probes Auth, REST, Realtime, GitHub redirects and
private route boundaries. Also monitor the public HTTPS path, free space on
Storage and backup freshness outside the host.

For automation, adapt the paths and user in [systemd](systemd/), copy the
service and desired timer files to `/etc/systemd/system/` and reload systemd.
Use `systemctl enable --now genuineci-check.timer`, then enable
`genuineci-update.timer` only after protecting the branch. The timers serialize
using `.env.operation.lock`. Register the failed service units and a missing
timer heartbeat with your alerting system. Test an alert before relying on it.

## Back up and restore

Use two independently held age identities. Only the public recipients belong on
the host. Schedule a maintenance window. A snapshot refuses active VMs and
returns the queue to its previous state. The stack stops during archiving. The
data archive contains PostgreSQL and Storage. The separate keys archive contains
PostgreSQL configuration including the Vault key, plus service env files. Retain
the CA, external VM images and exact source revision separately.

```sh
dart tool/host.dart snapshot /mnt/backups/new-directory "$DATA_RECIPIENT" "$KEY_RECIPIENT"
```

For the optional nightly `genuineci-backup.timer`, set `GENUINECI_BACKUP_DIR`,
`GENUINECI_DATA_RECIPIENT` and `GENUINECI_KEY_RECIPIENT` in
`/etc/genuineci/backup.conf`. Run `dart tool/host.dart backup` once manually
with those variables exported. Verify a complete manifest and both encrypted
archives. Transfer off host to separate protected locations. Monitor retention
and free space. No automatic deletion is configured.

Restore a trusted archive pair in a separate clean checkout and isolated
network. Use the same Postgres image, operator UID and a new project name. Keep
identities outside the checkout. Do not connect a rehearsal to production
webhooks, SMTP, Stripe, storage, workers or public ingress.

```sh
dart tool/host.dart restore /mnt/backups/new-directory /secure/data.key /secure/vault.key trial
docker compose -p trial --env-file .env.host -f runtime/compose.yaml --profile dashboard --profile lightning up -d --wait db storage
```

Restore checks both digests before allocating volumes and leaves workers off.
Inspect the recorded schema, membership counts, a disposable Vault canary and a
private artifact checksum. Compare run numbers and reconcile pending jobs,
billing and delivery IDs. Restore the CA and Dashboard artifacts. Only after
fencing the old host and approving the restored settings, run `deploy`, check
the gateway and resume ingress. Do not run two copies against the same App.

## Rehearse migration

Use only synthetic input for a trial. For a fresh stack the SQL smoke test
exercises the constrained webhook and scheduler roles and rolls back.

```sh
docker compose --env-file .env.host -f runtime/compose.yaml --profile dashboard exec -T db psql -X -U supabase_admin -d postgres -v ON_ERROR_STOP=1 < test/host/onboarding.sql
```

Use the [reviewed import format](../tool/migration/README.md) on stdin.
`dart tool/host.dart import` runs the inventory against this Compose database.
Pause dispatch with `dart tool/host.dart pause` before `import --apply`. The
wrapper opens a single local database connection through Docker, suppresses
parameter logging for that session and mints an in-memory ten-minute Auth admin
token. Large imports can be resumed by team. The Storage service key cannot
administer Auth. Rehearse identical input twice and compare counts.

Follow the [cutover checklist](CUTOVER.md). In this installation replace
`dart run tool/migration/cutover.dart` with `dart tool/host.dart cutover` to use
the same private connection. Keep the imported repositories paused until
reauthorized and approved. After reconciliation, resume global dispatch with
`dart tool/host.dart activate` and run `check`. Public Dashboard releases use a
[separate opt-in profile](../../apps/dashboard/SUPABASE.md).
