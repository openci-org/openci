# Team secrets

Open **Manage secrets** under the selected team in the Supabase Dashboard flow.
Members can list keys, add, replace, rename or delete them. The Dashboard and
its API never return saved values. Leaving the new value blank preserves it.
Deleting a key or team deletes its Vault entry.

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
4. Use the Dashboard to save a test credential and confirm that only its name
   and update time appear in the list.

## Which jobs receive secrets?

[Enabled Linux and macOS CI workflows](GITHUB.md) on every repository in the
team receive ordinary team secrets automatically on branch pushes and
same-repository pull requests. This includes unprotected branches. Fork pull
requests and manual commands never receive them.

Treat everyone who can push code to any enabled repository as having access to
all team secrets. Workflow code, tests and dependencies can read or export the
values. Use separate teams for repositories with different trust requirements.

The worker checks the live lease and repository access immediately before it
passes the values to the Dart command and its children. Checkout and
`flutter pub get` do not receive them. A delivery or retry skips keys created,
renamed or replaced after the original event was received.

Deleting a key stops future access. If a credential may have been exposed,
cancel running jobs and rotate it at the source.

## Delivery credentials

An operator can restrict individual Vault entries by adding a row to
`private.delivery_secrets` in the same transaction that creates the secret. Use
a trusted database connection with parameters for all values. Assign the secret
ID, GitHub host, App ID, repository ID, exact workflow paths, event and
production branch. Restrictions follow the secret ID through updates and
renames. If you delete and recreate a credential, create its restriction again.
Never register an unrestricted signing key through the team form.

For OpenCI use the following bindings with the workflow paths in
[the GitHub guide](GITHUB.md).

| Names                                                                                                                                                            | Workflows                  | Event     | Production branch |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------- | --------- | ----------------- |
| `FIREBASE_HOSTING_SERVICE_ACCOUNT_JSON_BASE64`                                                                                                                   | Dashboard Web and Website  | `hosting` | `develop`         |
| `PUB_DEV_SERVICE_ACCOUNT_JSON_BASE64`                                                                                                                            | CLI and three SDK packages | `release` | null              |
| `SHOREBIRD_TOKEN`, `OPENCI_GENERATED_ASC_ISSUER_ID`, `OPENCI_GENERATED_ASC_KEY_ID`, `OPENCI_GENERATED_P8_BASE64`, `OPENCI_GENERATED_IOS_CERTIFICATE_PRIVATE_KEY` | TestFlight                 | `release` | null              |

Hosting previews use the same Firebase account as production. Only allow trusted
contributors to push branches to this repository. Release credentials are
unavailable to PRs and branch pushes. Forks receive no secrets.

## Limits and logs

Keys are case-sensitive and match `[A-Za-z_][A-Za-z0-9_.-]{0,254}`. Runtime
names such as `PATH`, `CI` and `OPENCI_CONTEXT` are reserved. A value must be 1
to 65,536 UTF-8 bytes without NUL. Each team can store up to 64 keys and 256 KiB
of values. When saving, the service reserves five log masks per value plus one
for each distinct nonempty line that differs from the full value. It rejects
writes that exceed 1,024 reserved masks across the team.

The worker masks exact values, individual lines, JSON escapes, URI components
and Base64 variants within each output stream before storing log chunks. Never
print secrets, decoded files or transformed credentials. Masking cannot prevent
deliberate disclosure.
