---
title: CLI reference
description: Install the OpenCI CLI, sign in, switch teams, manage secrets, and generate definitions for your workflows.
---

## Install

Install the CLI with Dart 3.11.5 or later.

```sh
dart install openci_cli_plus
openci --help
```

If the command is not found, check the [Dart PATH configuration](https://dart.dev/tools/dart-install).

## Log in

With CLI 0.13.0 or later, run `openci login` and enter your email address and the one-time code sent to it. If you used Firebase to sign in before, run this command again to activate the Supabase profile for CLI and MCP.

```sh
openci login
```

If you belong to multiple teams, the CLI lists their names and IDs. Replace `TEAM_ID` with the ID of the team you want and complete login.

```sh
openci login --team-id TEAM_ID
```

For self-hosted Supabase, specify the public HTTPS URL and publishable key supplied by your administrator.

```sh
openci login --supabase-url "$SUPABASE_URL" --supabase-publishable-key "$SUPABASE_PUBLISHABLE_KEY"
```

For a self-hosted Firebase project, provide both `--server` and `--firebase-api-key`.

## Check your status

View your current profile, server, and team.

```sh
openci status
```

## Switch teams

The team list marks your current team with `*`. To switch, run `openci switch team` in a terminal, select a team with the arrow keys, and press Enter. Press Esc to cancel.

```sh
openci list teams
openci switch team
```

Secret commands and MCP job searches use the team you select here.

## Investigate CI failures with Codex or Claude Code

Paste a PR URL into chat to find the failed step and read the logs around it. [MCP for Claude Code and Codex](/en/docs/mcp/)

- <a id="install-in-claude-code" href="/en/docs/mcp/#claude-code">Install the plugin in Claude Code</a>
- <a id="install-in-codex" href="/en/docs/mcp/#codex">Install the plugin in Codex</a>
- <a id="ask-about-a-failed-build" href="/en/docs/mcp/#investigate-a-failed-pull-request">Ask about a failed PR or the logs before a retry</a>
- <a id="register-the-mcp-server-directly" href="/en/docs/mcp/#register-the-mcp-server-directly">Register the MCP server directly</a>

## Commands

| Command                            | Purpose                                                                                                           |
| ---------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| `openci login`                     | Log in to a remote environment                                                                                    |
| `openci status`                    | Check your current profile and team                                                                               |
| `openci list teams`                | List your teams by name and ID                                                                                    |
| `openci switch team`               | Switch the active team                                                                                            |
| `openci mcp`                       | Start the MCP server for job searches, logs, and secret registration                                              |
| `openci list secrets`              | List secret names                                                                                                 |
| `openci register secret`           | Register or update a secret                                                                                       |
| `openci register secretFile`       | Register a file as Base64                                                                                         |
| `openci delete secret SECRET_NAME` | Delete the named secret from the team                                                                             |
| `openci sync`                      | Generate secret definitions and workspace paths                                                                   |
| `openci sync --secrets`            | Generate secret definitions only                                                                                  |
| `openci sync --paths`              | Generate workspace paths locally without signing in                                                               |
| `openci --update-goldens`          | Render Flutter golden images on Linux and write them back to the local package. Use `--dir` to select the package |
| `openci setup asc-keys`            | Prepare an App Store Connect API key and an iOS certificate private key on an Apple Silicon Mac                   |
| `openci setup ios-certificate-key` | Prepare the iOS certificate private key                                                                           |
| `openci update`                    | Update the CLI                                                                                                    |

Run `openci sync` from your workflow checkout. Files generated by `sync` are saved under `openci/generated/`. Import `generated/secrets.g.dart` and `generated/paths.g.dart` in your workflows. For a walkthrough of registering a value and using it in a workflow, see [Manage secrets](/en/docs/secrets/).

## Language and updates

Switch CLI messages between Japanese and English.

```sh
openci use japanese
openci use english
```

Check the installed version and update to the latest stable release on pub.dev.

```sh
openci --version
openci update
```
