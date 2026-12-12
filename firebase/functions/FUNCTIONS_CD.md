# Production SQL Connect and Functions CD

`openci/firebase/functions_cd.dart` runs when a GitHub Release is published.
The Dart workflow lists dependency installation, formatting, analysis and tests.
It checks the TypeScript Functions and runs Dart analysis and tests
in `firebase/dart_functions` against the same commit. The SQL Connect emulator
tests the tagged schema and operations with the committed SDKs in `demo-openci`.
Under one production lock, CD migrates PostgreSQL, publishes the SQL Connect
schema and connectors, and deploys the TypeScript `openci` and Dart
`openci-planner` Functions. Firebase CLI 15.37.0 uses its `dartfunctions` experiment
to generate the planner manifest and compile the Linux executable.

The job builds and tests the tagged commit. After obtaining the shared lock,
it checks GitHub's latest stable release and verifies that its tag still resolves
to the tested commit. Jobs for other tags skip deployment. A newer release waits
for any deployment already in progress.

## Authentication and one-time activation

Use the dedicated service account
`openci-functions-cd@openci-b1b91.iam.gserviceaccount.com`. The script writes its
JSON key to a mode-0600 file outside the source tree and sets
`GOOGLE_APPLICATION_CREDENTIALS` for the Firebase CLI process. This is
[Application Default Credentials](https://firebase.google.com/docs/cli#use_the_cli_with_ci_systems).
The CLI uses an isolated configuration directory, with `FIREBASE_TOKEN` removed.
It sets `FIREBASE_SKIP_INFORMATIONAL_IAM=true` because the CLI otherwise requires
access to the default App Engine account during its preliminary check. Google
Cloud authorizes each deployment using the configured runtime and build identities.
Temporary files are deleted on normal exit or failure; executor VM destruction
removes them after an abrupt interruption.

Provision these resources before enabling the workflow:

1. The dedicated deployment service account. Grant the permissions required for
   [Firebase Functions deployment](https://firebase.google.com/docs/projects/iam/permissions),
   including Functions administration and `iam.serviceAccounts.actAs` on the
   Functions' runtime/build service accounts, including the planner identity.
   The deployment account needs permission to update the planner Cloud Run
   service and read and set its invocation policy. Scope access to existing runtime
   Secret Manager metadata and any trigger/build services as required by the
   current deployment. Do not give it Owner or Editor. Verify these permissions
   with a supervised deployment before enabling automatic production changes.
2. A private bucket named `openci-b1b91-functions-cd`, with uniform bucket-level
   access and public access prevention enforced. Grant the deployment account
   `roles/storage.objectAdmin` on this bucket only. Do not configure lifecycle
   deletion of the lock object. The bucket stores deployment metadata, not keys.
3. Two infrastructure-owned Secret Manager secrets containing, respectively,
   the Base64-encoded SA JSON and the Base64-encoded complete production dotenv
   configuration for `firebase/.env.openci-b1b91`. Encode without line wrapping.
   Keep runtime secrets such as GitHub private keys in their existing bindings;
   the dotenv file contains the reviewed runtime configuration and parameter
   values. The Dart dotenv receives the shared GitHub App ID and any configured
   GitHub URLs, Data Connect service ID or planner runtime account.
   `OPENCI_PLANNER_INVOKER` is set to the Node API service account from
   `OPENCI_API_SERVICE_ACCOUNT` (default `openci-functions` in this project).
   The planner continues to read its GitHub private key from Secret Manager.
   Before taking the deployment lock, CD loads the Node parameter declarations
   from the tested build. It fills absent parameters with their literal defaults
   in the temporary Node dotenv and preserves explicit production overrides.
   Parameters with a computed default need an explicit value for unattended
   deployment. The job reports missing parameter names before contacting
   production. Firebase resolves secret parameters through Secret Manager.
4. Grant the executor's service account access to the two secrets. Set these
   variables in the production Functions dotenv for `buildGuestEvent`, which
   prepares the release workflow inside its VM. During migration, keep the
   same settings on the Cloud Run Job for reservations it already owns.

   | Variable                            | Value                                                       |
   | ----------------------------------- | ----------------------------------------------------------- |
   | `OPENCI_FUNCTIONS_CD_TEAM_ID`       | The verified OpenCI team's ID                               |
   | `OPENCI_FUNCTIONS_CD_REPOSITORY_ID` | The numeric GitHub ID of `openci-org/openci`                |
   | `OPENCI_FUNCTIONS_CD_SA_VERSION`    | `projects/openci-b1b91/secrets/SECRET_NAME/versions/NUMBER` |
   | `OPENCI_FUNCTIONS_CD_ENV_VERSION`   | `projects/openci-b1b91/secrets/SECRET_NAME/versions/NUMBER` |

   Use numeric secret versions, not `latest`. Rotate keys/configuration by
   publishing a new version and updating the corresponding runtime setting.
   When rotating the dotenv, include its new numeric version in the new
   configuration so the next release uses that configuration.

5. For the initial bootstrap, deploy the `webhooks` and `dispatch` connectors so
   release jobs carry their verified tag into the executor. Follow the guest rollout order
   in [BUILD_EXECUTOR.md](BUILD_EXECUTOR.md#configuration-and-deployment)
   before publishing a release with this workflow. Require CI on PRs and
   restrict direct pushes to `develop`.
6. Grant the CD account the project custom role `openciReleaseSqlConnect`.
   It permits reading the existing Cloud SQL database metadata, listing SQL
   Connect locations, reading/listing services and schemas, updating the schema,
   reading/listing/creating/updating connectors and reading operations. Grant
   `roles/cloudsql.client` and `roles/cloudsql.instanceUser` with an IAM
   condition matching `projects/openci-b1b91/instances/openci-b1b91-instance`.
   Register `openci-functions-cd@openci-b1b91.iam` there as a Cloud IAM service
   account with the PostgreSQL role `firebaseowner_openci-b1b91-database_public`.

Do **not** register either CD credential in the team's ordinary OpenCI Secrets.
The executor filters `FIREBASE_FUNCTIONS_CD_SERVICE_ACCOUNT_JSON_BASE64` and
`FIREBASE_FUNCTIONS_CD_ENV_BASE64` out of ordinary secrets, even when CD is disabled.
It loads the infrastructure versions only for the configured team/repository,
GitHub.com and the exact workflow path `firebase/functions_cd.dart` or its
original path `firebase_functions_cd.dart`. The executor requires a tag recorded
from the Release webhook and checks that the tagged commit is in `develop` history
before loading either secret.

## Deployment coordination and completion

The script atomically creates `production/openci/lock.json` using Cloud Storage's
`ifGenerationMatch=0`. A waiting job retries for up to 20 minutes. The lock has
no automatic expiration: a stopped Firebase CLI may still have cloud operations
in progress. Unlocking uses the acquired object's exact generation.

The single deployment helper, `firebase/scripts/deploy-functions.mjs`, handles
ADC files, the shared lock, Firebase CLI execution and the smoke check. The
workflow selects the Node version in `.node-version` using
`openci/tool/with_node.sh`. On `base-macos` it can use the existing mise
installation even when the initial workflow PATH has no Node or npm. The
helper verifies the Node distribution checksum when a download is needed.
The selected Node installation's npm runs the version in `package.json`'s
`packageManager`. The workspace scripts use the lockfile's Vite+ for formatting,
lint and Vitest. At deployment time, npm runs the `firebase` executable from the
pinned `firebase-tools` package.

The script passes `--non-interactive` and never passes `--force`. Removed or
renamed Functions that require deletion must be handled in a separate reviewed
rollout. It refuses to overwrite existing local dotenv or generated config files;
run it in a clean checkout. Node, npm and Firebase CLI versions are pinned.

After deployment, a GET to `githubWebhookFsc` must return 405. An anonymous
GET to the configured planner URL must return 403, and the planner service's
invocation policy must grant the Node API account access. Both probes use GET
to avoid creating a task or build. Once these checks pass, CD records the
tag, commit and run identity in `production/openci/last-success.json` and releases
the lock.

SQL Connect uses the tagged `firebase/dataconnect/dataconnect.yaml`. CD checks
the live datasource and previews all configured connectors with Firebase CLI.
It validates the tagged GraphQL schema against PostgreSQL in `COMPATIBLE`
mode. If Firebase reports a non-destructive SQL diff, CD applies it in one
transaction as the target schema owner and validates again. An empty diff skips
the database connection. CD publishes the schema using its original etag,
waits for completion, then deploys the connectors by ID with Firebase CLI.
CD deploys `startBuildGuest` before the remaining Functions so the executor
can admit all jobs selected by the updated dispatcher.
The release account can perform these steps using its existing database identity.

Keep operations compatible with deployed Dashboard and Functions versions
throughout the rollout. For a rename, add the replacement, move callers, and
retire the old field in a later release. Destructive migrations and the removal
of obsolete physical objects require a separately reviewed database change.

## Failure and recovery

A failed preview or initial validation releases the lock. Starting the database
transaction or publishing the schema marks the first production write. Any
later deployment, probe or success-record failure retains the lock. PostgreSQL,
SQL Connect and individual Functions can be at different revisions after a failure.

1. Inspect the failed stage, the live SQL schema and connectors, and Functions operations.
   Confirm the old CLI/VM has stopped and all cloud operations have completed.
2. Inspect `last-success.json` and the deployed revisions. Repair forward or
   revert the change through a PR, then publish a new release with the repair.
3. Only after reconciling the actual deployment, remove the lock with an object
   generation precondition. Rerun the job for GitHub's latest stable release if needed.

If OpenCI itself cannot start builds, use a clean checkout of the known-good
commit and the same SA/ADC. Check the SQL schema and the connectors required by
that commit. For Functions recovery, prepare both project dotenv files, including the
Node caller in `firebase/dart_functions/.env.openci-b1b91`. Run the Functions
checks, then run Firebase CLI 15.37.0 with `FIREBASE_CLI_EXPERIMENTS=dartfunctions`
and `FIREBASE_SKIP_INFORMATIONAL_IAM=true`,
`--config firebase/firebase.json --project openci-b1b91
--only functions:openci,functions:openci-planner --non-interactive`. Keep the
shared lock held during recovery and confirm the cloud operations and both
services' checks before releasing it. Restoring Functions does
not revert database migrations or application data.

## Local verification

From the repository root, using Flutter 3.50.3:

```sh
flutter pub get
bash openci/tool/with_node.sh bash firebase/scripts/ci.sh
bash openci/tool/with_node.sh node firebase/scripts/test-dataconnect.mjs
```

From both `firebase/dart_functions/` and `openci/`, run `dart analyze --fatal-infos`
and `dart test`. The deployment tests cover codebase selection, planner access,
superseded releases, moved tags, lock contention, partial failures and
credential-file cleanup using fake cloud responses.
