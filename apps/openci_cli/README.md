# OpenCI CLI

Use the `openci` command to authenticate with OpenCI, manage teams and secrets,
and configure App Store Connect for your workflows.

Install the CLI with Dart:

```sh
dart pub global activate openci_cli_plus
```

Run `openci --help` to list the available commands. Use
`openci <command> --help` for command-specific options.

Create a `genuineci/` directory at the project root for your Dart workflows.
`openci sync` writes generated files to `genuineci/generated/`. It uses
`openci/generated/` only if the project has no `genuineci/` directory.

## Sign in to OpenCI Cloud

```sh
openci login
openci status
openci list teams
```

Enter your email and the one-time code sent to that address. When the CLI
lists multiple teams, run `openci login --team-id TEAM_ID` with the selected ID.
Use `openci switch team` to change teams later.

If you previously signed in with Firebase, upgrade and run `openci login`
again. This activates the `cloud` profile for both CLI and MCP. Your old
profiles stay on disk. The CLI refreshes expiring sessions automatically.
Restart your MCP client after updating the CLI.

## Sign in to a self-hosted deployment

Use the public URL and publishable key from the Supabase Dashboard configuration.
HTTPS is required except for a loopback address in local development.

```sh
openci login --supabase-url "$SUPABASE_URL" --supabase-publishable-key "$SUPABASE_PUBLISHABLE_KEY"
```

For an existing self-hosted Firebase deployment, pass both `--server` and
`--firebase-api-key`. Use `--local` for the Firebase emulator.

## Use Supabase with CLI and MCP

The CLI lists only secret names. Registration and deletion use the
`team-secrets` Edge Function. In MCP, `find_jobs` requires the
`find_build_jobs` database migration. Use `get_job_logs` for excerpts and
pass the observed `retry_count` to `cancel_job` or `retry_job`.
Supabase retries each receive a new job ID. Check the job list before
repeating a retry request if its result is unknown.

See the [OpenCI documentation](https://openci.org/en/docs/cli/) for more details.
