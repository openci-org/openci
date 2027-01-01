# GitHub App connections

Use one GitHub App for Dashboard connections, Webhooks and Checks. During a
staged migration, a second App can serve one pinned repository. The receiver
verifies signatures and records access changes.

1. Apply all migrations, including `20270101123000_dashboard_ci_consent.sql`.
   Keep `private` outside the schemas exposed by the Data API. Give the
   dedicated GitHub connection login only `genuineci_github_connector`
   membership with `inherit false`. See the
   [Dashboard deployment](../runtime/README.md) for the separate service
   environments.
2. Configure the Edge Functions environment below. Use the gateway's public
   HTTPS origin for `<gateway>`.
3. Set the App's OAuth callback to `<gateway>/functions/v1/github-app/callback`
   and the Webhook URL to `<gateway>/functions/v1/github-webhook`. Configure the
   same Webhook secret in GitHub and the function. Preserve the raw request
   bytes when proxying deliveries.
4. Serve both functions with the import map and JWT settings in
   `supabase/config.toml`. The browser redirects and Webhooks are public. Every
   connection POST verifies the caller with Supabase Auth. The receiver verifies
   each delivery signature.
5. Build Dashboard with `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`. Serve
   `/github-auth.html` as a static file on the Dashboard origin before the
   single-page app fallback. Native clients return via
   `genuineci://github-auth`.

| Edge Function variable      | Value                                                                                        |
| --------------------------- | -------------------------------------------------------------------------------------------- |
| `GITHUB_APP_ID`             | Numeric App ID                                                                               |
| `GITHUB_APP_SLUG`           | Slug from the App's public URL                                                               |
| `GITHUB_APP_CLIENT_ID`      | OAuth client ID                                                                              |
| `GITHUB_APP_CLIENT_SECRET`  | OAuth client secret                                                                          |
| `GITHUB_OAUTH_REDIRECT_URI` | Exact callback URL from step 3                                                               |
| `GITHUB_DASHBOARD_URL`      | Web Dashboard origin, including the port for local development                               |
| `GITHUB_WEBHOOK_SECRET`     | Dedicated Webhook signing secret                                                             |
| `GITHUB_API_BASE_URL`       | Optional GitHub Enterprise API URL including `/api/v3`. Defaults to `https://api.github.com` |

Use `supabase functions serve --env-file supabase/.env.local` for local tests.
Keep credentials on the server. The runtime also supplies `SUPABASE_URL`,
`SUPABASE_ANON_KEY` and `SUPABASE_DB_URL`.

## Verification

Install the App on a repository where you have write access. Connect it from the
selected team's settings and verify a second team cannot claim it. Remove
repository access in GitHub and refresh the team page. The affected repository
should request reauthorization. Restore access, reauthorize, and confirm the
update. Canceling leaves the existing connection unchanged.

The user token is encrypted for the ten-minute selection session. A successful
confirmation consumes the session and stores only repository metadata. Removing
a member also removes that member's unfinished sessions. A signed
`installation.deleted`, `installation.suspend` or
`installation_repositories.removed` delivery marks affected repositories for
reauthorization. The delivery ID and update are committed together.

## Standalone CI webhook

If the CI host has no public Supabase gateway, enable the optional `webhook`
profile in [the worker Compose file](../runtime/compose.yaml). Create
`supabase/.env.webhook` with `GITHUB_APP_ID`, `GITHUB_WEBHOOK_SECRET`, a
dedicated `SUPABASE_DB_URL` for the receiver and, for Enterprise, the same
`GITHUB_API_BASE_URL` as the worker. Keep the App private key, Incus token and
worker credentials in the private runtime only.

With the [worker environment](INCUS.md) configured, run from the repository
root:

```sh
docker compose -p genuineci-build -f supabase/runtime/compose.yaml --profile webhook up -d --build
```

Forward HTTPS requests to `127.0.0.1:9840/functions/v1/github-webhook`, keeping
the path, body and GitHub headers intact. If the proxy runs outside the VM, set
`WEBHOOK_BIND` to its private interface address and restrict access to the
proxy. Keep the database, planner, build runtime and Incus API private. This
endpoint serves only GitHub deliveries. Dashboard OAuth still needs the gateway
above.

For a PR-only rollout, subscribe the separate App to Pull requests and install
it only on the target repository. Verify the signed ping returns 204, an invalid
signature returns 401 and `/build-worker` returns 404. Open a same-repository PR
matching an enabled workflow and look for `GenuineCI / <workflow name>` on the
head commit alongside the existing Firebase Check.

## Keep one existing repository on its original App

During a migration the host can receive deliveries from two Apps on the same
GitHub host. The primary App handles Dashboard OAuth and all new connections.
The second App can build one previously authorized repository. Omit all three
settings below for a single App.

Before changing configuration, drain discovery, builds and outstanding Check
updates. Review the existing team's UUID, numeric App, installation, owner and
repository IDs, workflow permissions and delivery secret bindings. Confirm that
the second App still has access. Leave the repository and its delivery grants on
their original App. Configure the primary credentials as usual. Add these
settings in the operator's private `github` configuration or the corresponding
service files for an existing deployment.

| Setting                            | Value                                                          | Service files                                      |
| ---------------------------------- | -------------------------------------------------------------- | -------------------------------------------------- |
| `GITHUB_MIGRATION_APP`             | `appId:installationId:repositoryId:teamUUID` of the second App | `.env.webhook`, `.env.dashboard-api`, `.env.build` |
| `GITHUB_MIGRATION_WEBHOOK_SECRET`  | Second App's distinct signing secret                           | `.env.webhook`                                     |
| `GITHUB_MIGRATION_APP_PRIVATE_KEY` | Second App's private key in the same format as the primary key | `.env.build`                                       |

Deploy all three services together. Both Apps use the same webhook URL. The
receiver verifies the signature over the raw body to select the App. The primary
App ignores the reserved repository, including during OAuth confirmation. Check
a signed ping for each App and a push or PR on each installation. Verify a
single set of Checks, the expected App on every Check, and a successful retry.

Suspension or removal still revokes access. The secondary App has no OAuth entry
point. Restoring that connection requires an operator to drain work, restore the
original App as primary for reauthorization or migrate the repository to the new
primary App. Before removing the three settings, drain both Apps and reconcile
any remaining App-specific delivery grants. Preserve historical events under
their original App IDs.

### Return the pinned repository to the primary App

1. Confirm the primary installation is active for the same GitHub owner and
   repository IDs. Check its event subscriptions, Check permissions and any PR
   comment permission. Record the old and new installation IDs.
2. Drain both Apps, including pending Checks, discovery and Golden requests.
   Temporarily fence the repository's webhook and OAuth traffic. Save the
   current deployment and grants for rollback.
3. In one transaction, lock the exact team, host, App, installation, owner and
   repository row in `public.github_repositories`. Verify it is authorized and
   there is no conflicting primary connection. Change only its `app_id`,
   `installation_id` and `verified_at`. Move the same team's matching
   `private.delivery_secrets` bindings to the primary App. Check the expected
   row counts before committing. Preserve the workflow lists and past events.
4. Convert the pinned paths to scoped `GENUINECI_RELEASE_TARGETS` for the new
   installation, preserving unrelated targets. Use `[]` if none are approved.
   Remove `GENUINECI_RELEASE_WORKFLOWS` and all three migration settings above.
   Recreate the webhook, Dashboard API, private runtime and Orchard relay.
5. Reopen traffic and verify a PR produces one set of Checks from the primary
   App. Reconcile any missed deliveries against existing jobs before redelivery.
   Release deduplication is per App. Disable the secondary webhook once
   verified.

## Run CI on connection

The self-hosted planner looks in `genuineci/` at the repository root. If that
directory is absent, it uses `openci/`. It never combines them. A present but
empty or filtered directory does not fall back. Forks use the base branch's
directory. Move trigger paths, workspace entries, delivery grants and explicit
allowlists together. A grant for one path never authorizes the other.

After applying `20270101050000_ci_on_connect.sql`, a host operator can opt a
GitHub owner into automatic discovery once. Only do this for owners trusted to
run code on this host and use ordinary team Secrets. For example, to enable
Linux on a dedicated installation, run the following during setup.

```sql
insert into private.ci_on_connect (host, app_id, owner_id, macos)
values ('github.com', <app-id>, <github-owner-id>, false);
```

Set `macos` to true only with Orchard configured. A null owner matches all
owners on that App. Without a matching rule, the existing opt-in process below
applies. A specific repository enrollment takes precedence. Renewing a
connection never replaces its CI settings. Release jobs still need explicit
paths. The Dashboard connection rechecks GitHub push permission before saving.

For a shared App, deploy the updated `github-app` function and Dashboard, then
enable consent for new connections on the host. With Incus and Orchard running,
the operator can use a single policy for all owners of that App.

```sql
insert into private.ci_on_connect (host, app_id, owner_id, macos, require_consent)
values ('github.com', <app-id>, null, true, true);
```

The **Connect and allow CI** action confirms that people with push access can
use shared team secrets and builds may incur charges. The connector binds this
choice to the selected team and repository for one transaction. A client that
omits consent receives HTTP 428 and creates no connection. Update the client and
try again. Existing connections retain their settings even if selected again.
Owner-specific rules take precedence over the App-wide rule. Explicit repository
grants, fork isolation, release targets and billing checks still apply. Removing
the rule only affects future connections.

## Run OpenCI's Linux CI

1. Complete [the Incus setup](INCUS.md), including the migrations and private
   worker URL. Provision Git with `--config-env` support and the pinned SDKs
   under `/home/admin/fvm/versions/<version>` in the clean image. OpenCI uses
   Flutter 3.50.3. Unpinned workflows use `/home/admin/fvm/default`. Allow
   outbound access to GitHub and dependency registries. The Supabase tests also
   need Node, npm and Docker inside the guest. Never mount the host Docker
   socket.
2. Give the separate GitHub App Contents read, Pull requests read and Checks
   write. Subscribe to Push and Pull request as well as the access events. Add
   Release when enabling publication. Use the same app ID and API base URL in
   the webhook and dedicated runtime. In `supabase/.env.build` set
   `GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY` (PEM, newlines may be escaped as
   `\n`) and optionally `GITHUB_API_BASE_URL`. Keep the signing key off the
   public webhook and out of the image.
3. Start the Compose services from the repository root as described in
   [the worker setup](INCUS.md). The Dart service on the internal planning
   network parses the workflow sources without running them. Only the Edge
   Functions have database access. The same Incus profile serves Linux Medium
   and Linux Large. Size it for the largest enabled workflow.
4. From a trusted database session, enable only the intended team, repository
   and workflows. Review [team secrets](SECRETS.md) before allowing trusted
   builds. To enable CI on the first connection, register the immutable GitHub
   IDs and the team's approved workflow paths before connecting in the
   Dashboard.

```sql
update private.github_dispatch
set worker_url = 'http://build-runtime:9000/github-builds';

insert into private.github_ci_enrollments
  (host, app_id, team_id, owner_id, repository_id, linux_workflows)
values ('github.com', <app-id>, '<team-uuid>', <owner-id>, <repository-id>,
  array['openci/ci.dart']);
```

GitHub authorization and confirmation are still required. A new connection
without a matching approval starts with CI disabled. Reauthorization preserves
the current CI settings. Changing or removing an enrollment only affects future
first connections. For an existing connection, update its settings directly, for
example during a gradual migration:

```sql
update public.github_repositories
set linux_ci = true, linux_workflows = array[
  'openci/firebase/dart_functions/ci.dart',
  'openci/supabase/ci.dart',
  'openci/supabase/rls.dart'
]
where host = 'github.com' and app_id = <app-id> and team_id = '<team-uuid>'
  and full_name = 'openci-org/openci' and not needs_authorization;
```

A null `linux_workflows` permits matching Linux PR and push workflows. Keep an
explicit list to avoid starting deployment workflows during migration. Disable
new work with `linux_ci = false`. Drain jobs before stopping the runtime. The
worker rechecks access before preparing a checkout.

### OpenCI pull request checks

For the OpenCI repository, keep the Dashboard, Supabase and mobile approvals
above and below. Add the following eight paths to the existing Linux list on the
intended team and installation. Add the fork and delivery paths below only after
configuring network isolation and scoped credentials.

```sql
update public.github_repositories
set linux_workflows = array(
  select distinct path from unnest(linux_workflows || array[
    'openci/apps/openci_cli/openci_cli_cicd.dart',
    'openci/packages/openci_integration_test/openci_integration_test_cicd.dart',
    'openci/packages/openci_shared/openci_shared_cicd.dart',
    'openci/packages/openci_workflow/openci_workflow_cicd.dart',
    'openci/firebase/dart_functions/ci.dart',
    'openci/firebase/functions/ci.dart',
    'openci/apps/dashboard/integration_test/dashboard_e2e.dart',
    'openci/apps/dashboard/test/goldens.dart'
  ]) as path order by path
)
where host = 'github.com' and app_id = <app-id> and team_id = '<team-uuid>'
  and full_name = 'openci-org/openci' and linux_ci and not needs_authorization
  and linux_workflows is not null;
```

The files still control path filters and push triggers. Check that the Incus
image includes the pinned Node.js version, Android CLI with apksim, Mesa EGL and
GLES. The Dashboard startup test checks the sign-in screen without using account
credentials. Use the Firebase client configuration matching the native app. The
fork fixture only supports checks that do not start Firebase.
[Lightning](LIGHTNING.md) can cache the debug APK. Reserve
[separate Linux and macOS slots](CAPACITY.md) and check that a busy Linux queue
does not block Orchard. The planner test for SDK and queue changes exercises all
twelve Linux and two macOS checks without publishing previews.

### Verify a push or pull request

Change a file under `firebase/dart_functions/` in a same-repository PR. Check
the team's Builds page for `ci: firebase functions dart`, open the last step and
compare its output and exit code with the Check on the PR head. A change under
`supabase/migrations/` should select both Supabase workflows on a PR. Push
builds use the pushed SHA. PRs use the verified GitHub test merge with the
current base and exact head as its parents. Tag pushes do not publish packages.
Forks and releases require the settings below. See [Orchard](ORCHARD.md) to
enable macOS jobs separately.

The credential used for Git fetch is scoped to one repository, masked in logs
and revoked before checkout. The worker selects the SDK, runs `flutter pub get`
and executes the selected Dart file with `OPENCI_CONTEXT`. A retry creates a new
job for the same SHA and file. If GitHub no longer serves that commit, checkout
fails. A closed PR cancels queued and running jobs.

### External pull requests

Forks are disabled by default and require a public repository. First isolate the
disposable Incus guests from the host, other guests and private networks,
including metadata and management endpoints. Use a clean image without
credentials or shared volumes. Treat all code in the guest as untrusted,
including dependencies and tests.

To enable the Dashboard fork checks, add `openci/apps/dashboard/fork_ci.dart` to
the repository's Linux list and set
`GENUINECI_FORK_WORKFLOWS=openci/apps/dashboard/fork_ci.dart` in
`supabase/.env.build`. This comma-separated list applies to all repositories on
the runtime. Redeploy the planner and build runtime before enabling it.

Only a matching `ForkCITrigger.pullRequest` in the base revision can schedule
the check. The guest fetches anonymously and restores the base revision's
`openci/` tree over GitHub's verified test merge before resolving dependencies.
A fork PR receives no team secrets, cache grants or publishing credentials.
Verify that a fork PR changing Dashboard code against `develop` runs only
`ci: fork PR dashboard`, even when the PR also edits the workflow.

### Pull request QR comments

For trusted Linux and macOS workflows that call `ci.pullRequest.postQrCode`,
grant the GitHub App Contents and Pull requests write access. Reserve
`openci/pr-qr` for images. Configure an exact mapping in `supabase/.env.build`
and restart the private build runtime.

```dotenv
GENUINECI_PR_QR_TARGETS='{"77:00000000-0000-4000-8000-000000000001:42:7:openci/ios.dart":["appdistribution.firebase.google.com"]}'
```

Each key joins the App ID, team UUID, installation ID, repository ID and full
workflow path with colons. Values list the HTTPS hosts that workflow may publish
to the PR. Include the actual `genuineci/` or `openci/` prefix. Use public links
only. The App Distribution tester URL includes the Firebase app ID. Avoid signed
download URLs and credentials in QR records.

After a successful command the worker validates up to eight SDK records, checks
that the same-repository PR still points to this revision and renders the SVGs
locally. The App updates its own comment for that workflow. The write token
stays with the worker and is revoked after use. Forks, pushes and releases skip
publication. The two OpenCI Hosting previews below keep their existing Check
summaries.

### Web previews and production

Add `openci/apps/dashboard/web/hosting.dart` and
`openci/apps/website/website_cicd.dart` to the Linux list. Use the existing
Firebase Hosting configuration and Node version in the repository. On a matching
same-repository PR, the SDK deploys to `openci-pr-<number>` for seven days.
After success the worker reads the SDK output and attaches the validated URL and
absolute expiration to the GitHub Check summary. The Details link still opens
the Dashboard. This uses Checks write and does not require permission to write
PR comments. Before checkout, the worker rechecks that the PR is still open at
the same head commit and targets the same branch.

On successful PR jobs, the Dashboard requests the preview once via
`build_preview`. Only current team members can retrieve the URL and expiry
through this RPC. The Hosting channel itself is public to anyone with the link
and follows the latest deployment for that PR. Expiration hides the link in the
Dashboard without affecting the logs.

A matching push to `develop` deploys to the live site. Live runs for the same
site are serialized. If the branch has advanced, a queued run or retry can
proceed only when GitHub confirms a complete descendant diff, the workflow file
is unchanged and the Dart planner skips this site for those changes. This keeps
an unrelated push from dropping a pending deployment.

### Published releases

On a shared host, set `GENUINECI_RELEASE_TARGETS` in `supabase/.env.build` to a
JSON array of exact `appId:teamUUID:installationId:repositoryId:path` strings.
Use lowercase team UUIDs and the full workflow path as shown below.

```dotenv
GENUINECI_RELEASE_TARGETS='["77:00000000-0000-4000-8000-000000000001:9:42:openci/release.dart"]'
```

Keep explicit Linux and macOS lists on the repository. The planner and worker
require both a matching target and a path approved for the selected platform.
Drain jobs before changing these grants. Recreate the private runtime followed
by its Orchard relay.

With `GITHUB_MIGRATION_APP` configured, only its pinned repository uses
`GENUINECI_RELEASE_WORKFLOWS`. The primary App requires scoped targets. On
single-App hosts, setting `GENUINECI_RELEASE_TARGETS` replaces the old path
list. Use `[]` to deny releases. Leaving the variable unset on a single-App host
preserves the original path list.

#### OpenCI's release paths

Add these paths to the approved lists on the repository. Set
`GENUINECI_RELEASE_WORKFLOWS` in `supabase/.env.build` to the same five paths
joined by commas. Use explicit Linux and macOS lists for delivery. Restart the
private runtime after changing the environment.

- Linux: `openci/apps/openci_cli/openci_cli_cicd.dart` and
  `openci/packages/<package>/<package>_cicd.dart` for `openci_shared`,
  `openci_integration_test` and `openci_workflow`.
- macOS: `openci/apps/dashboard/ios/testflight.dart`. The Orchard image must
  provide Xcode, Shorebird and Codemagic CLI tools. The VM builds, signs and
  uploads the IPA using the existing Dart workflow.

Before the first delivery, restrict [delivery credentials](SECRETS.md). For an
existing app, set `private.build_number_floors(team_id, first_number)` above the
previous CI's last build number before enabling release events. The team's next
job uses at least that number. Release jobs have two hours.

Only `release.published` with a non-draft release can start these workflows. As
in the previous planner, this includes published pre-releases. The worker checks
the release ID and tag against GitHub, resolves lightweight or annotated tags to
commits, and pins that SHA in the plan and SDK context. The release ID is unique
per GitHub App and repository. A manual retry uses the pinned commit. The old
[Firebase planner](../../firebase/dart_functions/README.md) retains the
Functions and SQL Connect deployment.

### Dashboard mobile builds

Install Flutter 3.50.3 on both images. The Incus image needs the Android SDK
under `/opt/android-sdk` and JDK 17 under `/usr/lib/jvm/java-17-openjdk-amd64`.
The worker limits the Gradle heap to 3 GiB. The Orchard image needs Xcode with
the iOS SDK. Save `FIREBASE_OPTIONS_DART_BASE64`, `GOOGLE_SERVICES_JSON_BASE64`
and `GOOGLE_SERVICE_INFO_PLIST_BASE64` as [team secrets](SECRETS.md) before
opening the PR. Use Base64 without line breaks for each file.

For an existing connection with explicit workflow lists, add both paths without
replacing the other approvals.

```sql
update public.github_repositories
set linux_workflows = array_append(array_remove(linux_workflows, 'openci/apps/dashboard/android/apk.dart'),
    'openci/apps/dashboard/android/apk.dart'),
    macos_workflows = array_append(array_remove(macos_workflows, 'openci/apps/dashboard/ios/archive.dart'),
    'openci/apps/dashboard/ios/archive.dart')
where host = 'github.com' and app_id = <app-id> and team_id = '<team-uuid>'
  and full_name = 'openci-org/openci' and linux_ci and not needs_authorization
  and linux_workflows is not null;
```

Open a same-repository PR changing a Dashboard source file. Check both logs for
a fresh test-signed `app-release.apk` and an unsigned `Runner.xcarchive`. The
default setup runs Gradle and Xcode. To reuse native builds across trusted PRs,
enable [Lightning with Supabase Storage](LIGHTNING.md). The workflows report
build time and file size (the Runner executable for iOS). Both outputs are
discarded with their VMs.

### Diagnose delivery problems

Delivery, planning and Checks are separate from execution. Discovery retries
with backoff and does not enqueue partial plans. Checks converge on the latest
state, so short builds can move straight to completed. A failed Check update
does not repeat a build. Inspect exhausted attempts before retrying operations.

```sql
select delivery_id, attempts, due from private.github_events where due is not null;
select job_id, attempts, due from private.github_builds where due is not null;
```

After correcting the cause, reset `attempts = 0, due = now()` on the specific
pending row with eight attempts. Keep the original delivery and job IDs.
