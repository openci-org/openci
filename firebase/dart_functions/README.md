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

`OPENCI_GENUINECI_CUTOVER` applies only to GitHub.com's `openci-org/openci`
(repository 809190606) in `openci-b1b91`. Set it in the planner's project
dotenv for a manual deployment. Production [Functions CD](../functions/FUNCTIONS_CD.md)
defaults to `all` unless overridden in its pinned runtime configuration.

| Value | New jobs still planned by Firebase |
| --- | --- |
| `off` or unset on manual deploy | All matching workflows |
| `ci` | Hosting PRs and pushes, all releases |
| `web` | All releases |
| `all` | Only `openci/firebase/functions_cd.dart` on releases |

Verify matching events on the new App before advancing each stage. Restore
the previous value and redeploy the planner to roll back. In-flight jobs,
PR closure cancellation and explicit retries are unaffected.

The legacy polling launcher and its API adapters have been removed. This package
plans FSC webhook tasks through the Firebase Function entry point only.
