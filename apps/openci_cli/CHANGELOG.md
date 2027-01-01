## 0.14.0

- Remove the Firebase login, emulator flags and Data Connect backend from the CLI and MCP. Run `openci login` again to switch a legacy profile to Supabase email codes. Existing profiles stay on disk.
- Self-hosted servers use `--supabase-url` and `--supabase-publishable-key`.

## 0.13.0

- Run `openci login` to sign in to OpenCI Cloud with an email code. If you
  previously used Firebase, sign in again to activate the Supabase profile
  for the CLI and MCP.
- Open Cloud build links from MCP in the public Dashboard.
- For self-hosted Supabase, supply both `--supabase-url` and
  `--supabase-publishable-key`. Self-hosted Firebase login now requires
  both `--server` and `--firebase-api-key`.

## 0.12.0

- Add the `cancel_job` MCP tool to cancel a queued or running job in the active team.

## 0.11.0

- Add the `register_secret` MCP tool. Enter the value in a masked local
  browser form to create or update a secret for the active team.

## 0.10.0

- Add `openci --update-goldens` to render Flutter golden PNGs on an OpenCI
  Linux runner using the current working tree and write them back locally.

## 0.9.0

- Add `openci mcp`, a local MCP server that uses the active CLI login and team.
  Find CI jobs by GitHub pull request or commit and read a failed step's logs,
  including logs from a specific retry.

## 0.8.0

- Install `openci_cli_plus` with `dart install openci_cli_plus` and run `openci`
  to use your existing OpenCI profiles and settings.
- `openci update` checks `openci_cli_plus` for updates. Newly created App Store
  Connect keys are named `OpenCI`.

Versions before 0.8.0 shipped as [`genuineci_cli`](https://pub.dev/packages/genuineci_cli). The entries below use subcommand names.

## 0.7.0

- **Breaking:** Generate `Secret` references instead of String getters in
  `secrets.g.dart`. Use `.key` for the original environment name and `.value`
  for its runtime value. Update `openci_workflow` to 0.1.5 or later and deploy
  the server parser update before using the new format.

## 0.6.0

- Automatically sync workspace paths and secret definitions after successfully
  saving a secret with `register secret` or `register
  secretFile`. Report sync failures without undoing the saved secret.
- Use `openci_shared` 2.0.0 for the current server API and team models.
- Add Freezed value equality and `copyWith()` to App Store Connect credentials,
  authentication results, Firebase sign-in results, and key registration models.

## 0.5.4

- Add `setup ios-certificate-key` to prepare only the iOS certificate
  private key for the active team, preserving existing keys without Apple login
  or ASC credential setup.

## 0.5.3

- Prepare the iOS certificate private key during `setup asc-keys`,
  including retries with `--key-directory`. Keep existing certificate keys and
  report success only after both ASC credential saves and key preparation succeed.
- Store the certificate key as `OPENCI_GENERATED_IOS_CERTIFICATE_PRIVATE_KEY`.

## 0.5.2

- Add `delete secret SECRET_NAME` to delete a secret from the active
  team, with English and Japanese messages and a nonzero exit code on failure.

## 0.5.1

- Display the selected App Store Connect provider's organization name when asc
  includes it in the authentication response, alongside its provider IDs.

## 0.5.0

- Add `setup asc-keys` for Apple Silicon Macs, including a verified,
  pinned asc installation, interactive Apple login and two-factor authentication,
  provider verification, and App Manager API key creation.
- Save generated credentials as three encrypted OpenCI team secrets:
  `OPENCI_GENERATED_ASC_KEY_ID`, `OPENCI_GENERATED_ASC_ISSUER_ID`, and
  `OPENCI_GENERATED_P8_BASE64`, matching the existing text and Base64 file formats.
- Add `--key-directory` to retry saving an existing local key without issuing
  another key. Confirm the destination before saving and retain local key files
  when a save fails or is interrupted.

## 0.4.0

- **Breaking:** `sync` now generates both secrets and workspace paths.
  Use `--secrets` or `--paths` instead of the previous subcommands to generate
  only one file. Generated files now live in `openci/generated/`; update workflow
  imports to use `generated/secrets.g.dart` and `generated/paths.g.dart`.
- Add Bash and Zsh completion for all commands and options with `cli_completion`,
  including language arguments, help targets, and locally saved login values.
  Skip update checks during completion requests and completion setup.

## 0.3.2

- Fix `sync paths` failing on directory names such as `switch` by
  appending an underscore to reserved getter names while preserving their paths.
- Support `sync paths` in single-package projects without a `workspace`
  declaration, generating paths relative to the root package.

## 0.3.1

- Fix team and secret-file selection failing during terminal cleanup after
  confirmation or cancellation.

## 0.3.0

- Add `list teams` to show team names and IDs, mark the selected team,
  and support redirected output with English and Japanese messages.

## 0.2.0

- Check for newer stable releases with `pub_updater` and offer to update with a
  yes/no prompt in interactive terminals.
- Add `update` and `--no-check-updates`, with English and Japanese
  messages. Skip automatic update prompts in CI, with redirected streams, and
  when update checks fail.

## 0.1.0

- Extend `status` to fetch and show the active team's current name,
  while retaining the saved profile, server, and team ID display.
- Support English and Japanese status messages, automatic token refresh, and
  guidance for missing teams, authentication failures, and connection errors.

## 0.0.3

- Add `status` to show the saved active profile, server, and selected
  team ID without connecting to the server.

## 0.0.2

- Use the hosted `dart_console_plus` package for console support.
- Remove the bundled dart_console source and native tests from the CLI.

## 0.0.1

- Initial pub.dev release as `genuineci_cli`, providing the `genuineci` command for OpenCI.
- Log in to remote and local servers and switch teams interactively.
- List, register, and sync secrets, including Base64-encoded secret files.
- Generate typed workflow paths from Dart workspace packages.
- Start and stop the local OpenCI development services and Orchard worker.
- Support English and Japanese command messages.
- Include the dart_console PR #16 terminal fixes while awaiting an upstream
  hosted release.
