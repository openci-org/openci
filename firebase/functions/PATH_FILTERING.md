# Changed-path workflow selection

`CITrigger.push` and `CITrigger.pullRequest` accept `triggerPaths`, a nonempty
literal list of repository-root-relative, case-sensitive glob patterns. Omit it
(or use `null`) to run whenever event and branch match. Patterns within one
trigger are ORed; event, branch and paths are ANDed. Applicable triggers are ORed
and produce at most one job per workflow. An unfiltered matching trigger runs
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
behavior. External-fork and unknown-source PRs remain rejected. Deleted branches
retain the existing zero-job behavior.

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
`openci/firebase/dart_functions/ci.dart` checks `firebase/dart_functions/`.
The repository-wide format check lives directly under `openci/`, and
`openci/openci/ci.dart` checks the workflow package itself.

Only the top-level `openci/test/` directory holds workflow tests.
`openci/apps/dashboard/test/goldens.dart` runs the Dashboard golden tests.

| Workflow                            | Main paths                                                              | Additional inputs                                                                     |
| ----------------------------------- | ----------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| Website CI                          | `apps/website/**`                                                       | root `package.json`, `package-lock.json`, `vite.config.mts`, `.node-version`          |
| ci: Firebase Functions(nodejs)      | `firebase/functions/**`, `firebase/generated/**`, `firebase/scripts/**` | Firebase healthcheck, package and TypeScript config, root npm inputs and Node version |
| ci/cd: openci_workflow package      | `packages/openci_workflow/**`                                           | root `analysis_options.yaml`                                                          |
| ci/cd: openci_shared package        | `packages/openci_shared/**`                                             | root `analysis_options.yaml`                                                          |
| ci: firebase functions dart         | `firebase/dart_functions/**`, `packages/openci_shared/**`               | root `analysis_options.yaml`                                                          |
| Dart Format Check & Static Analysis | `**/*.dart`                                                             | analysis options, package manifests, lockfile, Git ignore files and FVM configuration |

The five package workflows above also include their own workflow definition under
`openci/`, the workflow SDK and generated workflow imports. All six workflows
in the table include `**/pubspec.yaml`, the root `pubspec.lock` and `.fvmrc`.
The static parser reads these patterns from inline literal lists.

Among these six workflows, changing only `apps/website/src/components/Pricing.astro`
runs Website CI and skips the other five. Editing the root README skips all six.
Changing the root lockfile runs all six.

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
4. Verify a PR and push that change only the website component above. Expect one
   runnable Check and five completed/skipped Checks. Verify skipped builds allocate
   no resources and that required checks permit the merge.

Rollback by removing `triggerPaths` conditions (or restoring the old planner).
Keep the connector and reporter available for in-flight events during rollback.
Verify Eventarc delivery and billed usage in production.
