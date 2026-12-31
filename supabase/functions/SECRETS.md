# Team secrets

Open **Manage secrets** under the selected team in the Supabase Dashboard flow.
Members can list keys, add, replace, rename or delete. They cannot retrieve a
saved value. Leaving the new value blank preserves it. Renaming removes workflow
grants. Deleting a key or team deletes its Vault entry.

## Configure the services

1. Apply all migrations through `20261231114500_team_secrets.sql` on Postgres 17
   with Supabase Vault. Keep `private` and `vault` outside the Data API. Protect
   the Vault encryption key separately from database backups and test recovery
   before storing credentials.
2. Provision two separate Postgres logins without administrative roles. Grant
   each login permission to switch to just its group. Use direct connections
   that support the Postgres startup parameter `role`.

   ```sql
   grant genuineci_secret_writer to <writer_login> with inherit false;
   grant genuineci_build_worker to <worker_login> with inherit false;
   ```

3. Deploy `team-secrets` with the import map and JWT setting from `config.toml`.
   Set `TEAM_SECRETS_DB_URL` on this function. It validates each bearer against
   Supabase Auth using `SUPABASE_URL` and `SUPABASE_ANON_KEY`. Set
   `BUILD_WORKER_DB_URL` in the [private build runtime](INCUS.md). Local CLI
   functions fall back to `SUPABASE_DB_URL` with an explicit role switch. Keep
   privileged URLs, the service role and the Vault key out of clients and
   guests. Use TLS and disable logging of request bodies, SQL parameters and
   Incus exec payloads.
4. Use the Dashboard to save a test credential. Existing Firebase secrets stay
   in their original store. No workflow has access by default.

## Authorize a workflow

After [enabling Linux CI](GITHUB.md), add the workflow to the repository's
allowlist if necessary. From a trusted database session, bind one key to an
exact installation, repository, path, event and branch. This example lets
OpenCI's Dashboard workflow read `Secrets.firebaseOptionsDartBase64.value` on
pushes to `develop`. Verify one inserted row.

```sql
insert into private.workflow_secret_grants
  (secret_id, host, app_id, repository_id, installation_id, workflow_path, event, branch)
select s.id, r.host, r.app_id, r.repository_id, r.installation_id,
       'openci/apps/dashboard/ci.dart', 'push', 'develop'
from public.team_secrets s join public.github_repositories r using (team_id)
where s.team_id = '<team-uuid>' and s.name = 'FIREBASE_OPTIONS_DART_BASE64'
  and r.host = 'github.com' and r.app_id = <app-id>
  and r.full_name = 'openci-org/openci' and r.linux_ci and not r.needs_authorization
returning secret_id;
```

- A push requires GitHub to report the protected branch's exact head SHA after
  fetch. A lookup failure withholds push secrets.
- A separate `pull_request` grant matches the base branch of same-repository
  PRs. Use disposable test credentials only. All code in the job, including
  modified workflow code and dependencies, can read or export these values.
  Forks and manual commands receive no team secrets.
- The worker checks the live lease, repository access and grants again just
  before the Dart command. The environment is scoped to that invocation and its
  children. Neither checkout nor `flutter pub get` receives the values. A retry
  of an older event cannot pick up a later grant or replacement.
- Delete the corresponding row in `private.workflow_secret_grants` to revoke
  future access. Cancel running jobs and rotate the credential at its source if
  it may have been exposed.

## Limits and logs

Keys are case-sensitive and match `[A-Za-z_][A-Za-z0-9_.-]{0,254}`. Runtime
names such as `PATH`, `CI` and `OPENCI_CONTEXT` are reserved. A value must be 1
to 65,536 UTF-8 bytes without NUL. A workflow can receive up to 64 keys, 256 KiB
of values and 1,024 distinct automatic log masks. Exceeding a limit stops the
workflow before the Dart invocation.

The worker masks exact values, individual lines, JSON escapes, URI components
and Base64 variants within each output stream before storing log chunks. Never
print secrets, decoded files or transformed credentials. Masking cannot prevent
deliberate disclosure.
