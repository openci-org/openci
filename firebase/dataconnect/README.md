# Firebase SQL Connect

SQL Connect is the production store for team, build, billing, log and credential
metadata. The local schema defines 30 tables and eight connectors; the added skipped-Check
outbox requires schema deployment before enabling changed-path selection. See [the schema
inventory](SCHEMA.md) for relationships, timestamp units and retention rules.
The legacy servers and their one-time data import tools have been retired.

## Connectors and callers

| Connector  | Current callers                     | Client access                                                                               |
| ---------- | ----------------------------------- | ------------------------------------------------------------------------------------------- |
| `teams`    | Dashboard and team-member Functions | `GetMyTeams`, `GetTeamMembers`, `CreateTeam`, `RenameTeam`; member writes use Functions     |
| `builds`   | Dashboard and OpenCI CLI            | Members can find, read, retry and cancel individual jobs                                    |
| `logs`     | Dashboard and Cloud Run executor    | `GetBuildLogState` and `GetBuildLogs`; writes, retention and recovery reads are server-only |
| `secrets`  | Dashboard and Secrets Functions     | `GetSecrets` exposes names and timestamps only; values and writes use Functions             |
| `github`   | GitHub Functions and Dart planner   | All operations are server-only                                                              |
| `billing`  | Billing Functions and executor      | All operations are server-only                                                              |
| `webhooks` | Webhook receiver and Dart planner   | All operations are server-only                                                              |
| `dispatch` | Dispatch Functions and executor     | All operations are server-only                                                              |

Client operations require a non-anonymous Firebase user and check team membership
or the relationship between the requested team, job and run. `NO_ACCESS`
operations require Admin access; their presence in a generated SDK does not grant
client permission. Functions derive actor IDs from verified Firebase identities.

## Generated SDKs

`teams`, `builds`, `logs` and `secrets` generate Dart SDKs under
`apps/dashboard/lib/generated`. All eight connectors generate Node Admin SDKs
under `firebase/generated`, linked from the Firebase npm workspace.
Billing and GitHub use callable Functions and do not generate Dashboard SDKs.

From the repository root, with Node.js 22:

```sh
env -u DEBUG npx --yes firebase-tools@15.34.1 dataconnect:sdk:generate \
  --config firebase/dataconnect/firebase.json --project demo-openci
```

Generation compiles the local schema without deploying it. Connector singletons
use the selected Firebase app's project. The emulator regenerates SDKs on startup.
Commit both SDKs as generated. Formatting them separately creates a diff
the next time the emulator or the VS Code extension starts.

### FindBuildJobs

Search the selected team's jobs by GitHub pull request number or full commit SHA. Supply both to select a particular revision of a PR. The response includes job IDs, status, and stored run IDs for up to three recent attempts.

```dart
final search = BuildsConnector.instance.findBuildJobs(
  teamId: teamId,
  githubBaseUrl: 'https://github.com',
  owner: owner,
  repo: repo,
);
final result = await search.pullRequestNumber(BigInt.from(42)).limit(20).execute();
final jobs = result.data.jobs;
```

Use `commitSha(sha)` for a commit search. Supply `offset(offset)` to request the next page. The query accepts up to 21 jobs per page.

### CancelBuildJob

Pass the selected team ID, job ID and observed retry count to cancel the current attempt. The result includes the job’s status and retry count.

```dart
final result = await BuildsConnector.instance.cancelBuildJob(
  teamId: teamId,
  id: jobId,
  expectedRetryCount: retryCount,
).execute();
final job = result.data.result?.job;
```

## Team and GitHub access

New account registration creates the initial team and membership in one
transaction with `CreateTeam`. The Dashboard uses `RenameTeam` for team names
and callable Functions for adding/removing members. Team deletion belongs to the
billing flow because it must reconcile Stripe and credential cleanup.

GitHub OAuth requests store hashes and Secret Manager references. Functions
verify the GitHub user, installation, App ID and host before confirming a
connection. Confirmation checks current team membership, prevents cross-team
installation takeover, and consumes the OAuth session atomically.
The planner uses `GetGitHubRepositoryConnection` to look up the repository and
falls back to its verified installation when the repository has no connection.

See [team-member Functions](../functions/TEAMS.md) and
[GitHub connection Functions](../functions/GITHUB_CONNECTION.md).

## Billing and build execution

`GetBillingContext` checks team membership and returns the customer intent, card
setup, and historical Stripe and Checkout identities used for safe team deletion.
Customer creation uses an idempotency key. The billing connector can close a
historical Checkout after Functions verify that it has ended.

New Cloud runs require a verified card and a postpaid period. Each admission
checks the card session, customer and Stripe mode in the transaction that claims
the job. Composite foreign keys bind usage to the team's period. Each
admission/execution write advances the account usage revision. A stale heartbeat
expires at its last observation.

Job mutations trigger dispatch Functions. Cloud Tasks retry unavailable capacity;
team members can explicitly requeue terminal jobs through
[`RetryBuildJob`](../functions/JOB_RETRY.md), preserving run history and rejecting
duplicate retry requests through an observed retry counter.
Orchard and active dispatch reservations determine capacity. The executor reads
`GetBuildExecution`, admits Cloud usage to the team's postpaid period, runs the VM,
and persists logs and final status. Recovery enumerates
`GetRecoverableBuildExecutions`; it reads and closes the associated billing work.
`GetBillingJob` remains necessary to reconcile an individual admission.

`CancelBuildJob` accepts the selected team, job ID and observed retry count.
It marks one queued or running attempt as `CANCELLED`. The
`queueCancelledBuildJob` trigger wakes dispatch to release unclaimed reservations
and synchronize the GitHub Check. A retry can replace the Check once dispatch
acknowledges that attempt and the previous executor has finished cleanup.

`CompleteBuildExecution` releases a dispatch only after the current cleanup owner
has completed VM, billing and GitHub finalization. The old worker polling and
standalone dispatch completion operations are removed.

See [billing](../functions/BILLING.md), [dispatch](../functions/BUILD_DISPATCH.md)
and [executor](../functions/BUILD_EXECUTOR.md) for runtime and recovery contracts.

## Logs and Secrets

The Dashboard subscribes to `GetBuildLogState` for run status, the last log
sequence and all step summaries. It fetches only unseen log pages with
`GetBuildLogs`. Step ordering is stable by order and ID. Log pages are bounded
and run-scoped sequences support incremental reads.

Executor log writes are insert-only. A transaction advances the expected sequence
and writes the log entry. Ambiguous writes are resolved against the saved log ID
and payload. `GetBuildLogWriteState` and `GetBuildStepWriteState` support recovery.
`expireBuildLogs` removes expired log bodies in bounded batches, retaining run and
step summaries.

`GetSecrets` exposes metadata to members. `GetManagedSecretContext` is server-only;
`CommitManagedSecret`, `RenameManagedSecret` and `DeleteManagedSecret` lock the team,
recheck membership and compare the previous version before changing references.
Functions validate secret names and derive numeric version paths from Secret
Manager, create a version before publishing it, and reconcile ambiguous writes.

Unused versions are queued for delayed cleanup. The cleanup Function checks that
no active reference remains before destroying a version. The same cleanup policy
covers team deletion. The old encrypted database and import utilities are retired.

See [Logs and Secrets](../functions/LOGS_AND_SECRETS.md).

## Local validation

Use the isolated demo project; fixture mutations must never run against production.
From the repository root:

```sh
npm run build --workspace firebase
env -u DEBUG npx --yes firebase-tools@15.34.1 emulators:exec \
  --config firebase/dataconnect/firebase.json --only dataconnect --project demo-openci \
  'node --test --test-concurrency=1 firebase/dataconnect/test/*.test.mjs'
```

The suite covers current Admin SDK operations, member isolation, denied direct
client writes, concurrent purchase/execution changes, dispatch cleanup, log
idempotency and managed Secrets. Functions and Dashboard have separate unit tests.

## Deployment and retirement

Publishing a stable GitHub Release deploys the tagged schema and all configured
connectors to `openci-b1b91-service` in `asia-northeast1`, before Functions.
CD applies Firebase's non-destructive `COMPATIBLE` changes to
`openci-b1b91-instance` / `openci-b1b91-database`. Review schema changes in the
release PR. Obsolete physical columns and tables require an explicit migration
after callers have moved. See the [release and recovery procedure](../functions/FUNCTIONS_CD.md).

Unused trial and legacy skipped-workflow storage, legacy reference CRUD, migration-only
operations, and unused build artifact/summary metadata are removed. Existing
billing periods, purchases, consumed usage and build history remain supported.
See [the storage cleanup record](migrations/README.md),
[production deployment](../functions/DEPLOYMENT.md) and
[legacy retirement](../functions/LEGACY_RETIREMENT.md) for the cutover record.
