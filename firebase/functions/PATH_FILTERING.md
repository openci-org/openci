# Changed-path workflow selection

`CITrigger.push` and `CITrigger.pullRequest` accept either `triggerPaths` or
`pathsIgnore`. Each takes a nonempty literal list of case-sensitive glob patterns
relative to the repository root. With `triggerPaths`, at least one changed file
must match a pattern. With `pathsIgnore`, at least one changed file must fall
outside all ignored patterns. Omit both to run whenever the event and branch
match. Multiple matching triggers produce at most one job per workflow.
An unfiltered matching trigger runs
without fetching changed files. Negative patterns, absolute paths, parent-path
segments, computed lists and empty lists are configuration errors.

```dart
CITrigger.pullRequest(
  branch: '*',
  triggerPaths: ['apps/example/**', 'openci/apps/example/ci.dart', 'pubspec.lock'],
)
```

Deploy the updated Dart planner before adopting `triggerPaths` in workflows.
Older planners ignore the new argument and run the workflow on every matching
event and branch. The updated planner also reads `paths` from workflows pinned
to SDK 0.2–0.12.

The planner parses workflow source without executing it. PR filtering uses the
whole PR file list, paginated at 100 files, with head/base SHAs and counts checked
before and after retrieval. Each stacked PR is compared against its own base.
Base retargets (`pull_request.edited` with `changes.base`) trigger replanning;
title/body edits do not. Pushes compare the immutable webhook before/after SHAs.
Removed paths and both old/new rename paths count as changes.

Only complete data for the planned head can skip a workflow. PRs at the 3,000-file
cap and comparisons at the 300-file cap are conservatively incomplete. Missing
base revisions, new branches, force/divergent pushes, revision races, malformed
file lists, timeouts, transport errors, rate limits and 5xx comparison/file API
responses run the applicable workflows and persist `WebhookTask.pathFilterReason`.
Token, authorization and configuration failures retain their existing error/retry
behavior. Fork PRs use the same filters on dedicated workflows read from the
base SHA. The head and base repository IDs must match the webhook during
pagination and final verification. Deleted branches retain the existing zero-job behavior.

## Storage and GitHub reporting

`CompleteWebhookTask` atomically publishes runnable BuildJobs, inserts a
`SkippedWorkflowCheck` per excluded workflow and completes the task. The skipped
row ID is stable across equivalent PR plans. Other events use the task ID and
workflow filename. Transaction rollback and the conditional pending-to-completed
transition protect concurrent or duplicate deliveries. Skipped workflows have no BuildJob, BuildRun, dispatch, VM or billing
execution. Their records cascade with the webhook task or GitHub connection.

`reportSkippedWorkflowChecks` handles each exclusion in the completion event
once. It claims the row in SQL before calling GitHub, verifies the connection
and requests a repository-scoped Checks-write token. It looks up the workflow
Check by App and `external_id`, then creates or updates it with
`status: completed` and `conclusion: skipped`.

A GitHub error, including a lost response, marks that notification `failed`
with `github_check_reporting_failed`. The reporter continues with the next
workflow in the event. If the sender stops before saving the outcome, the claim
retains `github_check_reporting_unconfirmed`. An expired claim, a previously
failed attempt or a duplicate event cannot send the same notification again.
If GitHub never received the Check, a PR requiring it can remain blocked.

## Workflow layout and path examples

Mirror the directory being checked under `openci/`. For example,
`openci/firebase/dart_functions/ci.dart` runs in `firebase/dart_functions/`.
Each package below checks its own formatting, runs `dart analyze --fatal-infos`
and runs its own tests on matching PRs and pushes to `develop`.

| Package directory                  | Workflow under `openci/`                                             | Other package inputs                       |
| ---------------------------------- | -------------------------------------------------------------------- | ------------------------------------------ |
| `apps/dashboard`                   | `apps/dashboard/ci.dart`                                             | `openci_shared`, `openci_integration_test` |
| `apps/openci_cli`                  | `apps/openci_cli/openci_cli_cicd.dart`                               | `openci_shared`                            |
| `firebase/dart_functions`          | `firebase/dart_functions/ci.dart`                                    | `openci_shared`                            |
| `packages/openci_integration_test` | `packages/openci_integration_test/openci_integration_test_cicd.dart` | —                                          |
| `packages/openci_shared`           | `packages/openci_shared/openci_shared_cicd.dart`                     | —                                          |
| `packages/openci_workflow`         | `packages/openci_workflow/openci_workflow_cicd.dart`                 | —                                          |

All six checks include the workflow SDK, their own workflow definition,
the root analysis and Git ignore settings, workspace manifests, the lockfile
and FVM configuration. The planner reads each trigger's inline list of paths.

Changing only `firebase/dart_functions/lib/src/plan_jobs.dart` runs the Dart
Functions check. Run workflow tests locally with `cd openci && dart test`.
A change to
`packages/openci_shared/` runs the shared package check and its three consumers.
The CLI runs a pub.dev dry run on PRs and develop pushes. It publishes only on GitHub releases.
Deployment, E2E and golden workflows have their own path filters.

Dashboard CI restores `firebase_options.dart` before analysis and runs Flutter
tests with the `golden` tag excluded. The PR workflow
`apps/dashboard/test/goldens.dart` runs those tests separately on Linux.

The Dashboard Android release APK and unsigned iOS archive skip PRs that
only change files under `apps/genuineci-server/` or `openci/apps/genuineci-server/`.
If any other file changes, even the root README, both builds still run.
Both workflows request Lightning. TestFlight distribution runs only on release.

`ci/cd: website` covers `apps/website/`. The Node.js Functions check covers
`firebase/functions/`, `firebase/generated/`, `firebase/scripts/`, the health
check and Firebase configuration. Both jobs also watch the root npm manifests,
`vite.config.mts` and `.node-version`. On pushes to `develop`, a website-only
change runs Website CI and a root README-only change skips all workflows.

## Validation and rollout

Run Dart format/analyze/tests in `firebase/dart_functions`, analyze the `openci`
workflow package, and run the Firebase Node format/check/test scripts. Generate
connector SDKs, format generated sources, and run the SQL Connect emulator tests
for planning, webhooks and dispatch. Planning integration tests use the actual
Dart HTTP Function, local GitHub fixture and SQL database, including the real
workflow files, transactional rollback, authorization and single-attempt reporting.

For an existing installation, retire the old scheduled function before releasing
the updated connector and Functions. Production CD handles deletions in a
separate reviewed rollout. Run this command from the repository root.

```sh
npm exec --package=firebase-tools@15.37.0 -- firebase functions:delete openci:recoverSkippedWorkflowChecks --region asia-northeast1 --project openci-b1b91 --config firebase/firebase.json
```

Verify that its Cloud Scheduler job
`firebase-schedule-recoverSkippedWorkflowChecks-asia-northeast1` was removed.

Deploy the path-filtering components in the following order.

1. Review/apply the additive SQL schema and deploy the `webhooks` connector.
   Existing planners remain compatible through default empty skipped inputs.
2. Deploy `reportSkippedWorkflowChecks` from the Node codebase.
   It uses `OPENCI_API_SERVICE_ACCOUNT`, `GITHUB_APP_ID`,
   `GITHUB_API_BASE_URL`, `GITHUB_BASE_URL` and `GITHUB_APP_PRIVATE_KEY`. Reconcile
   the new Eventarc target's invocation grant in `infra/orchard/runtime_iam.tf`.
3. Deploy the Dart planner. Its GitHub installation needs `contents:read` and
   `pull_requests:read`; reporting needs `checks:write`. Confirm existing App
   installations have accepted these permissions.
4. Change only a website page. Expect Website CI and both Dashboard release
   builds on the PR, then only Website CI on the push to `develop`. Verify
   skipped builds allocate no resources and required checks permit the merge.

Rollback by removing `triggerPaths` conditions (or restoring the old planner).
Keep the connector and reporter available for in-flight events during rollback.
Verify Eventarc delivery and billed usage in production.
