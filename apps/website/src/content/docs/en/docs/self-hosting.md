---
title: Self-hosting
description: Run Supabase with Docker Compose and connect Linux and macOS build machines.
---

## Requirements

Prepare a dedicated Linux host with Docker Compose, an SMTP service for email sign-in codes and a GitHub App. To try a Dart workflow locally, see the [quickstart](/en/docs/quickstart/).

| Component                            | Role                                                   |
| ------------------------------------ | ------------------------------------------------------ |
| Supabase Auth, Postgres and Realtime | Sign users in, store teams and builds, and stream logs |
| Supabase Vault and Storage           | Protect secrets and store artifacts and caches         |
| GitHub App and Edge Functions        | Receive webhooks, run jobs and update Checks           |
| Dart planner                         | Parse repository workflows and select jobs             |
| Incus and ZFS                        | Provision VMs for Linux jobs                           |
| Orchard and Apple Silicon Macs       | Provision VMs for macOS jobs                           |

## Setup

1. Follow the [installation guide](https://github.com/openci-org/openci/blob/develop/supabase/runtime/OPERATIONS.md) to configure Supabase and the Dashboard. Keep build VMs isolated from the database and management network.
2. Prepare the [Linux runner](https://github.com/openci-org/openci/blob/develop/supabase/functions/INCUS.md). For macOS jobs, connect [Orchard](https://github.com/openci-org/openci/blob/develop/supabase/functions/ORCHARD.md).
3. Configure the [GitHub App](https://github.com/openci-org/openci/blob/develop/supabase/functions/GITHUB.md), then connect a repository from the Dashboard. Open a test pull request and follow the GitHub Check to see live logs.

To connect the [CLI and MCP](/en/docs/cli/), use the Supabase HTTPS URL and publishable key from your administrator.
