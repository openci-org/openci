# Dart build job planner Functions

The self-hosted [Dart planner](bin/planner.dart) receives files from the
Supabase Edge Function. It accepts workflows from `genuineci/` or, when that
directory is absent, `openci/`. Each request uses one directory. The planner
keeps the directory prefix in the returned paths.

The private Firebase HTTP Function `process-webhook-task` receives only a task
ID. It reads the saved webhook from FSC, validates GitHub metadata, resolves the
active GitHub connection, obtains a repository-scoped installation token, fetches
workflow Dart files under `openci/`, and applies the Dart AST parser.
The planner stores paths relative to `openci/`, including nested directories,
so `dashboard/ios/build.dart` and `sdk/build.dart` identify distinct jobs.
It atomically inserts the matching `QUEUED` jobs and completes the task through
the privileged FSC connector operations. Source code is never executed.

The Node `createBuildJobs` mutation trigger only invokes this Function with an
ID token and awaits completion. It owns Eventarc retries. Transient GitHub/FSC
failures leave the task pending; invalid payloads and workflow configurations
are marked failed. Concurrent calls and lost completion responses are reconciled
without inserting duplicate jobs or resetting existing jobs.

`planJobs` and the parser/payload tests cover the workflow planning rules.
PRs require a base repository matching the webhook and a known head repository.
The planner rechecks both IDs against GitHub. Closed PRs can still cancel work
after the head repository has been deleted. Same-repository PRs use
`CITrigger.pullRequest` and read workflow files at the head SHA.

For a fork PR, only a dedicated workflow containing `ForkCITrigger.pullRequest`
on the target revision can schedule jobs. The planner reads that revision's
workflow tree and saves its SHA in `BuildJob.forkWorkflowSha` alongside the fork
flag. Both PR types match the target branch and test the PR head against it.
`triggerPaths` filters jobs using complete PR/push changed-file lists. Excluded
workflows are saved atomically for skipped GitHub Check reporting; incomplete
comparisons run with a recorded reason. See [changed-path selection](../functions/PATH_FILTERING.md).
Execution-slot reservation belongs to the [dispatcher](../functions/BUILD_DISPATCH.md).
The [Cloud Run executor](../functions/BUILD_EXECUTOR.md) runs builds and updates
GitHub Checks.

## Runtime configuration

The Function uses Tokyo, 1 CPU, 128 MiB, concurrency 1, minimum instances 0,
a 480-second timeout and private invocation. Configure these in this codebase:

- `GITHUB_APP_ID` and Secret Manager `GITHUB_APP_PRIVATE_KEY`.
- `GITHUB_API_BASE_URL` (default `https://api.github.com`) and `GITHUB_BASE_URL`
  (default `https://github.com`); the host/App must match the FSC connection.
- The Firebase CLI supplies `GCLOUD_PROJECT`. FSC service/location are
  `openci-b1b91-service` / `asia-northeast1`.

FSC access uses `googleapis_auth` Application Default Credentials with the
runtime service account, calling `impersonateQuery` / `impersonateMutation`
without user impersonation, as the Node Admin SDK does. Grant that account
permission to execute privileged operations on the `webhooks` and `github`
connectors. Grant the calling Node Function's service account `roles/run.invoker`
on this Function and set its URL as `PROCESS_WEBHOOK_TASK_URL` in the Node codebase.
Only a loopback SQL emulator with a `demo-*` project and `FUNCTIONS_EMULATOR=true`
can bypass Google authentication. GitHub HTTP is also limited to loopback in
emulator mode. Requests, error responses and logs exclude source and tokens.

Dart Functions are [experimental](https://firebase.google.com/docs/functions/start-dart).
`firebase_functions` is pinned to 0.6.0 for the existing analyzer 12 parser;
0.8 requires analyzer 13+. SDK 0.6 emits a secret's variable identifier as its
Secret Manager name, so the binding in `bin/server.dart` deliberately matches
`GITHUB_APP_PRIVATE_KEY`. Verify the generated manifest when upgrading.

## Local validation

From the repository root, run `flutter pub get`. Then from this directory:

```sh
dart analyze --fatal-infos
dart test
dart run build_runner build --build-filter=functions.yaml
dart format --output=none --set-exit-if-changed .
dart compile exe bin/server.dart -o bin/server --target-os=linux --target-arch=x64
```

The FSC integration test runs this actual Dart Function against the SQL Connect
emulator and a local GitHub HTTP fixture. It covers token scope, commit selection,
AST matching, atomic inserts, concurrent deliveries, retries and permanent
failures. See [the Node Functions README](../functions/README.md) for commands.
The pinned CLI does not emulate FSC mutation-event delivery, so Eventarc/IAM
and 128 MiB memory headroom still require deployed validation.

## Deployment

The [production Functions CD workflow](../functions/FUNCTIONS_CD.md) deploys
the planner with the TypeScript Functions when the latest stable GitHub Release is
published and production credentials are configured. It supplies the Node API
runtime service account as `OPENCI_PLANNER_INVOKER` so each update preserves
private invocation.

For a manual deployment, set `OPENCI_PLANNER_INVOKER` in this codebase's
project dotenv to the calling service account's email. The default `private`
invoker requires restoring the caller's IAM grant after deployment. From the
repository root, after deploying the `webhooks` and `github` connectors:

```sh
FIREBASE_CLI_EXPERIMENTS=dartfunctions npx --yes firebase-tools@15.34.2 deploy \
  --config firebase/firebase.json --project openci-b1b91 \
  --only functions:openci-planner
```

The CLI generates the manifest and compiles the Linux binary locally. No custom
Docker image or separate Cloud Run definition is needed for this Function.
Local tests do not deploy it.

### OpenCI repository cutover

The first four `OPENCI_GENUINECI_CUTOVER` settings apply only to GitHub.com's `openci-org/openci`
(repository 809190606) in `openci-b1b91`. Set it in the planner's project
dotenv for a manual deployment. Production [Functions CD](../functions/FUNCTIONS_CD.md)
defaults to `all` unless overridden in its pinned runtime configuration.

| Value | New jobs still planned by Firebase |
| --- | --- |
| `off` or unset on manual deploy | All matching workflows |
| `ci` | Hosting PRs and pushes, all releases |
| `web` | All releases |
| `all` | Only `openci/firebase/functions_cd.dart` on releases |
| `retired` | None, for **every GitHub.com repository** in this Cloud project |

Verify matching events on the new App before advancing each stage. Restore
the previous value and redeploy the planner to roll back. The first four
settings leave explicit retries unchanged.

### Retiring a repository

These switches are restricted to `openci-b1b91` and GitHub.com. They have no
effect on other projects or GitHub Enterprise. They never delete jobs, teams
or credentials.

1. Verify the new App and team mapping before routing new jobs there. Record
   the legacy GitHub App, installation, account, repository and team IDs.
   Require a repository-specific legacy connection. If the installation covers
   multiple repositories, do not suspend the entire installation. Resolve
   transferred repositories, old installation IDs and historical jobs missing
   a repository ID before proceeding.
2. Set `OPENCI_GENUINECI_RETIRED_REPOSITORIES` to comma-separated, positive
   decimal GitHub account ID/repository ID pairs, for example `34/120,45/210`.
   Each repository may appear once. Deploy the same settings to both the Dart
   planner and Node Functions. Functions CD validates the list before taking
   the deployment lock. The planner completes delayed deliveries and GitHub
   Check reruns without creating work. PR closure cleanup continues. Legacy
   OAuth cannot reconnect a matching repository.
3. Let queued and active jobs, outstanding Check publications and executor
   cleanup finish. Confirm all previous planner and OAuth revisions have
   drained. **Direct Data Connect retries require a separate step.**
   In a maintenance window, suspend the exact legacy `GitHubConnection` by
   setting its status to `suspended` with an administrative operation scoped
   to the recorded IDs and GitHub.com host. Keep the row. An inactive explicit
   row blocks the installation-wide fallback in `RetryBuildJob`. Verify a retry
   against a terminal job is denied and recheck for racing jobs before enabling
   the new Check. Never stop the dispatcher or cleanup while any work remains.
4. Only after all Cloud repositories including Functions CD have moved, clear
   the list and set `OPENCI_GENUINECI_CUTOVER=retired`. Suspend remaining
   GitHub.com installation-wide connections after their final drain. Keep
   delivery and cleanup handlers available for late notifications.

To roll back, pause the new trigger and drain its jobs. Restore the previous
configuration on both runtimes, then reauthorize only the verified legacy
connections. Redeliver any events completed during the pause as needed.

The legacy polling launcher and its API adapters have been removed. This package
plans FSC webhook tasks through the Firebase Function entry point only.
