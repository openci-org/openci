# Switching an imported team to the new GitHub App

Switch one team at a time. The operator tool changes the CI settings for all
reviewed repositories in one database transaction. GitHub App settings,
Firebase, membership, billing and Vault stay under separate control.

## Prepare a review

1. Complete the [import checks](../tool/migration/README.md). Compare members,
   secret names and delivery scopes with the source. Verify the team's next
   build number, runner access and any Cloud billing requirements.
2. Install the new App and reauthorize each imported repository in Dashboard.
   The imported rows stay paused after authorization. Ensure the webhook is
   receiving signed deliveries. A valid delivery received while paused leaves
   only its ID, so redelivery after activation cannot start an old build.
3. Review the Firebase project and team ID against `private.firebase_teams`.
   Compare the target team UUID and **every** row in
   `public.github_repositories` with the App installation, numeric owner and
   repository IDs, current name and default branch. Review the actual workflows
   at that branch. Keep the same file for rollback. It contains no tokens or
   secret values.

```json
{
  "project": "openci-b1b91",
  "firebaseTeamId": "example-source-team",
  "teamId": "00000000-0000-4000-8000-000000000001",
  "legacyDisabled": false,
  "repositories": [
    {
      "host": "github.com",
      "appId": 10,
      "installationId": 11,
      "repositoryId": 12,
      "ownerId": 13,
      "name": "example/app",
      "branch": "main",
      "linuxWorkflows": ["genuineci/ci.dart"],
      "macosWorkflows": ["genuineci/ios/archive.dart"]
    }
  ]
}
```

Use paths from `genuineci/`, or `openci/` when the repository still uses the
fallback. Specify both lists, with `[]` for a platform with no workflows. Each
enabled repository requires at least one approved path. Review host-level
restrictions on forks and releases separately.

If a reviewed repository has no workflows, include its full identity and set
`"paused": true`, `"linuxWorkflows": []` and `"macosWorkflows": []`. Activation
checks the same identity and authorization as for enabled repositories and
leaves CI disabled on both platforms. A paused repository cannot have grants.
Omitting `paused` or setting it to `false` requires at least one path.

## Activate

Run from `supabase/` with `MIGRATION_DB_URL` supplied privately through a local
connection or an authenticated tunnel to the reviewed target. The default mode
checks the database without changing it.

```sh
dart run tool/migration/cutover.dart activate < review.json
```

For each repository, block new jobs, Check reruns and direct client retries on
the source installation. Use the
[drain procedure for the last Firebase
version](https://github.com/openci-org/openci/blob/55be2584a7276503f12dd259cc6ea96c0b9c6201/firebase/dart_functions/README.md#retiring-a-repository)
if the source still serves builds. Keep a stopped source offline. Reconcile any
changes made since import. Only then set `legacyDisabled` to `true` in the
review. This is an operator acknowledgement. The tool cannot inspect the legacy
project.

```sh
dart run tool/migration/cutover.dart activate --apply < review.json
```

The transaction locks the team and repository rows and rejects changed
identities, incomplete authorization, existing grants, queued or running builds,
VM cleanup, pending discovery and outstanding Checks, including exhausted
retries. Resolve those conditions before trying again. If the connection drops,
inspect the live settings before taking further action.

Use a **new commit** to verify a single expected set of Checks, the correct
Dashboard team, streaming logs and final results. Keep the old App available for
rollback while its CI remains disabled.

## Roll back

Pause new submissions, allow active jobs and Check updates to finish, then
validate against the original review and its exact workflow grants.

```sh
dart run tool/migration/cutover.dart rollback < review.json
dart run tool/migration/cutover.dart rollback --apply < review.json
```

Verify CI is disabled, both lists are empty and reauthorization is required for
every repository, including those marked `paused`. Reconcile deployment results
and build numbers before restoring the old connection and triggers. Preserve
delivery IDs and history. Future activation requires fresh Dashboard
authorization and another legacy drain.
