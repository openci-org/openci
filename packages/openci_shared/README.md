# openci_shared

Shared Dart models and utilities for the Dashboard, CLI and workflow SDK.

The [Supabase runtime](../../supabase/runtime/README.md) provides authentication,
team access and build history. The [GitHub integration](../../supabase/functions/GITHUB.md)
verifies repository access and passes workflow sources to the [Dart planner](../../supabase/planner).

`BuildJobPlan.fromJson` accepts older planner payloads by ignoring the legacy
`githubBaseUrl` field.
