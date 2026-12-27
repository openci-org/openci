# Orchard VM build execution

New Linux and macOS reservations use a short Cloud Task and an HTTPS callback.
The cloud owns the verified checkout plan, billing, GitHub Checks and VM lifecycle.

```text
dispatchBuildJob -> startBuildGuest -> admit, number run, create VM, boot runner, return
VM runner -> checkout -> POST workflow -> run workflow in VM
VM runner -> POST logs -> buildGuestEvent -> SQL Connect
VM runner -> POST finish -> record exit, delete VM, close billing, complete Check
recoverBuildExecutions -> reclaim stale, expired or finishing attempts
```

## Execution and retries

The dispatcher names the startup task after the dispatch ID. A single execution
claim owns each VM. The launcher uses Orchard's interactive stdin once to start
the packaged Python 3 runner in a detached process after the readiness probe.
The VM spec contains no bearer tokens. Checkout and workflow run in that process's
child shells. The launcher returns after bootstrap confirmation. A lost launch
acknowledgment never reruns a command.

The VM receives random attempt-specific credentials through an anonymous file.
Only their SHA-256 digests are stored in SQL Connect. The log token authorizes append-only
log batches. The control token authorizes heartbeats, workflow handoff and exit reporting.
Same-repository PR workflows also receive a comment token in `OPENCI_PR_COMMENT_TOKEN`.
Callbacks are bound to the active dispatch, job, step and server deadline.
The VM revokes its repository-scoped GitHub token after checkout, before asking
for the workflow script. An abrupt VM loss before revocation leaves the token
subject to GitHub's installation-token expiry. The API derives the script and
eligible secret references from the server-verified checkout and persisted job.
Each VM image needs `/usr/bin/python3`, Bash and outbound HTTPS to the callback and GitHub.

The run and admission IDs derive from the dispatch ID. In Cloud, the executor
calls the private `ciCardEligibility` Function before VM creation. A confirmed
billing card admits the team to its Japan calendar month postpaid period. A
missing card leaves the GitHub check queued with a link to the team's billing
page. The dispatcher resumes the same job once the card is confirmed.
Admissions, run binding, usage revisions and log IDs are re-read after ambiguous
responses. The run count increments once.

While the VM boots, the launcher renews the execution and billing leases. The
guest then sends a heartbeat every 15 seconds, including while its command is
silent. Cancellation stops the guest; the sweep handles missing heartbeats and
expired deadlines. The runner masks known secrets across reads on each output
stream and sends bounded batches every two seconds or when the buffer fills.
An ambiguous acknowledgment retries the same log IDs. The API persists them
with the existing run sequence and verifies payload equality on replay.
A terminal callback records the result before cleanup, so recovery can finish
after a lost response or a controller outage.

GitHub App authentication uses Octokit. Checkout receives a repository-scoped
contents-read token, revoked after checkout. A separate checks-write token stays
in the control plane. Repository ownership must match the active FSC GitHub connection.
Before billing admission or VM creation, PR jobs are rechecked against GitHub:
the base repository must match the connected repository, the head SHA must
match the saved job, and the repository IDs must agree with the saved fork
flag. Unknown/deleted heads, API failures, and
superseded PR commits fail the attempt without fetching team secrets or handing
a checkout token to the VM. Rerun the latest PR commit after a new push. A separate
repository-scoped token with `pull_requests: read` and `contents: read` stays in
the control plane and is revoked after resolving the checkout commit, including cancellation.
The GitHub App must have both read permissions.
The executor pins REST API version `2022-11-28`: version `2026-03-10`
[removes `merge_commit_sha` from PR responses](https://docs.github.com/en/rest/about-the-rest-api/breaking-changes#version-2026-03-10).

For an open PR, the executor checks GitHub's test merge commit against the current
`refs/heads/<base branch>` fetched from the verified repository, rather than
`pr.base.sha`, which can retain an older PR snapshot. Its second parent must be the
job's saved head. Its first parent can be the live base tip or the test merge
advertised by an open PR for that base branch in the same repository. The latter
must also have two parents, with the live base tip as its second parent. The
execution pins the resolved merge SHA for checkout and records it on the dispatch.
The executor reports each job once on the PR head under its workflow name.
The check summary records the tested base and links to GitHub's test merge
when available. The result stays visible when the target branch advances.
When multiple PRs share a head, each PR reports on its own verified test
merge so its result can be used as a required check for that PR.
Push builds check out and report on their saved commit SHA.

If the candidate is stale or unavailable (including HTTP 404), or GitHub has not
finished calculating mergeability, the executor immediately rereads the PR,
current base ref and any available candidate without polling or sleeping. All
source, state and saved-head checks apply again. A now-current GitHub merge is
used normally. Otherwise, the head ref must still equal the saved head before
a local merge. Fork jobs use `refs/pull/<number>/head` from the base repository.
Same-repository jobs use the head branch.
The obsolete candidate's ancestry is not required: the local merge validates
the pinned source commits directly. Known conflicts, closed PRs, changed heads,
invalid source refs, other API failures and cancellation stop checkout. The
entire verification has a 30-second limit, including API time, and interrupts
in-flight reads; the overall execution deadline also applies. This limit bounds
network calls, rather than waiting for GitHub to generate a merge commit.

The fallback fetches the full ancestry of the pinned base and head into the
disposable VM and uses `git merge-tree --write-tree` and `git commit-tree` to
create a two-parent test merge. VM images need Git 2.38 or later. Conflicts stop
checkout before workflow execution or team-secret reads. The generated commit
exists only in that VM. Full-history fetch and merge count toward the ordinary
billed checkout step, including attempts that find conflicts. Source verification
happens before billing admission.

For fork PRs, the checkout restores the working tree under `openci/` from
`forkWorkflowSha`, the target revision used during planning. Retries keep this
revision. The rest of the merge, including dependencies, is untrusted.
Fork workflows get no team secrets, shared cache, comment token, QR previews
or golden uploads. The executor reports GitHub Checks and skips result comments.
Deploy the schema and the `dispatch` and `webhooks` connectors first, then the
executor and guest callbacks, and finally the Dart planner.

If GitHub's test merge is still missing or stale at completion, OpenCI rechecks
the pinned base and head. When the open PR has a unique head and no open parent
PR, the workflow check on the head reports the local run's result immediately.
The summary identifies the local merge and both source SHAs. A shared head or
an open parent PR still requires GitHub to identify the test merge before a
successful result can pass. If GitHub composed the child on the parent's test
merge, the check requests a rerun to test that exact commit. Pending result
publications can retry for 30 minutes from the original completion event.

The run records the base that it tested. A push to the target branch alone
leaves the PR run in place, including when the push happens during CI. Updating
the PR branch triggers validation of the new revision. The completion reporter
checks the live target before posting a result comment.

Operator logs record `pull_request_checkout_stale_merge` or
`pull_request_checkout_not_ready`, with attempt count, elapsed time, the latest
validated head/base/candidate SHAs and the last PR response's GitHub request ID
when available. `pull_request_checkout_local_merge_selected` records the same
diagnostics when the fallback is chosen; `pull_request_checkout_local_merge_completed`
also records the generated checkout SHA. The checkout log identifies the fallback,
pinned base/head and final SHA. Keep these for GitHub Support investigations. Only the fixed
failure message is published on the PR and the dashboard; response bodies,
credentials and unvalidated identifiers are excluded.

The workflow receives `OPENCI_CONTEXT`, schema version 1 JSON containing the
resolved checkout/event metadata plus repository, job, and run identity. PR base
and head metadata come from the same validation that selected the merge commit.
For a local merge, `checkoutSha` is the generated commit actually checked out;
internal fallback diagnostics are excluded from the workflow context.
The Dart SDK reads this snapshot lazily through `OpenCI.context`. The protocol
contains no credentials or raw webhook payload.

Published releases keep the `push` checkout format for older SDKs. The executor
adds the stored `tagName` only for a release. The Dart SDK checks that the ref
matches `refs/tags/<tagName>` and returns `ReleaseContext`. Ordinary tag pushes
stay `PushContext`. Deploy the updated executor before using `ReleaseContext`
in a workflow, since older executors report releases as tag pushes.

`npm run test:workflow-context --workspace firebase` executes the generated shell
exports and decodes them in the Dart SDK. Run `flutter pub get` at the repository
root first; the test requires Dart on PATH. The Functions CI runs this check after
the Node test suites.

Merge conflicts, closed or updated PRs, and unavailable test merge commits produce
fixed messages explaining how to retry. The executor persists the message on the
dispatch before cleanup. For same-repository PRs, the completion reporter also
posts checkout conflicts on the PR. The dashboard shows and copies the job's `failureSummary` even when checkout
failed before a run or log step existed. Raw API exceptions are never published.
Cancellation and later attempts clear the job summary, and an obsolete dispatch
cannot overwrite a newer attempt's summary. Deploy the additive schema and
updated `dispatch` connector before deploying the executor that writes the message.

For non-fork jobs, only the team's pinned Secret Manager versions are injected by
default. The executor's Google credentials, Orchard credentials and GitHub App
key never enter the VM.

The opt-in [production Functions CD](FUNCTIONS_CD.md) additionally
receives a dedicated deployment SA and runtime configuration from pinned
infrastructure secrets. The executor verifies the saved release tag, its commit's
`develop` ancestry, and the team, repository and workflow identity before secret
access. It filters these credentials out of ordinary team-secret injection for
every other run.

On same-repository PRs, `openCI.pullRequest.postQrCode` requests a QR code for a workflow-supplied URL.
After the workflow succeeds, the callback validates the URLs, language, size, and
optional app version/build values and checks the current PR head. SDK 0.2.7 retains
Firebase App Distribution's `displayVersion` and `buildVersion` for each exact tester
URL and writes optional `metadata.json` alongside each completed QR request.
The bounded runner output frames URL records and metadata separately. Legacy URL
files remain supported, and older executors simply ignore the metadata file.
Comments display the registered workflow name and any known app version/build
number; the CI sequence stays in the ownership marker for update ordering only.
Missing app fields are omitted rather than replaced with the CI run number.
It renders the URLs locally, stores the images
on `openci/pr-qr` in the source repository, and updates its existing comment
for that PR and workflow file. A SQL Connect lease serializes comment creation
and edits. A newer run in the same team takes precedence over an earlier run.
The repository-scoped Contents and Pull requests write token stays in the control plane
and is revoked after publication. Deploy the additive `pull_request_qr_comment_leases`
table and `dispatch` connector before the executor.
Keep existing `genuineci/pr-qr` branches so that images in older PR comments remain available.

`reportPullRequestBuildResult` listens for committed `CompleteBuildExecution` events.
On an open same-repository PR, a failed or timed-out workflow gets a conversation comment with
its diagnostics and build log. A successful rerun folds the previous errors into
the same comment. Each workflow and matrix label has its own comment.
The reporter reads the failed step's masked log tail and links up to ten source
locations at the PR head. Ambiguous or generated paths are displayed as text.
GitHub delivery retries independently of the build result and queue.

Deploy the updated `dispatch` connector before the reporting Function. Its
installation token requests Pull requests write and Contents read on the source
repository. Set `OPENCI_DASHBOARD_ORIGIN` for a custom dashboard. Self-hosted
installations without a configured dashboard link to the GitHub Check.

Both hosted and self-hosted runs get `OPENCI_RUN_NUMBER` from the team's next
run number. The executor saves the assigned number on the run in the same
transaction that advances the team counter. Repeated requests for that run
return its stored number. GitHub Checks continue to use the per-job attempt count.

Deploy the additive `teams.run_number_reconciled` column before the `dispatch`
connector. On the first allocation for each team, the connector uses the greater
of its saved next number and one above its highest previously assigned run number.

The planner reads the `flutterVersion` argument to `OpenCI.init` and persists
the release string on each job. Workflow SDK 0.12.0 accepts a preset such as
`FlutterVersion.v3_47_8` or `.v3_47_8`. The planner also reads release strings
and `FlutterVersion.v3_47_8.value` from workflows using older SDKs.
Before dependency resolution, the executor validates the release,
runs `fvm install VERSION --skip-pub-get` and `fvm global VERSION` from the VM's
home directory, then starts `flutter pub get` and the workflow in the checkout.
This reuses the image cache without consulting checkout `.fvmrc` files. SDK
installation/selection failures stop execution. Existing jobs and workflows with
no version continue to use the image default. Selection changes only the job VM.

Deploy the nullable `build_jobs.flutter_version` column and the `webhooks` and
`dispatch` connectors before the executor and Dart planner.

Deploy the updated Dart planner before switching workflow files to the 0.12.0
enum syntax, including the workflow that deploys Functions.

## Recovery

`recoverBuildExecutions` is a Gen2 scheduled Function (1 CPU, 256 MiB, one instance,
300-second timeout). It handles finishing runs, 90-second stale heartbeats and
expired build deadlines. Cleanup leases serialize the executor and the sweep;
failed items rotate through a bounded queue and retry after lease expiry.

For a legacy Cloud Run reservation, recovery also confirms the saved execution has terminated. For a guest reservation, recovery fences callbacks before deleting the VM. It never releases
capacity on a heartbeat timeout alone. Orchard DELETE must be followed by GET
404; billing must be closed before `CompleteBuildExecution` clears `activeJobId`.
Lost billing observations expire at the last observed time and set
`measurementIncomplete`, instead of charging through the outage. An unstarted
admission must expire before it can be closed. Interrupted steps become terminal.
Queued GitHub Checks are created by the mutation consumer and their IDs copied
into reservations. Execution and recovery update the same check. An unnumbered
billing-blocked attempt leaves its check queued. Jobs already reporting on a
test merge can finish their existing checks across deployment.
If another PR opens on the same head, an existing head check becomes
`action_required`. When two PRs also share the test merge SHA, the shared
merge requires action. Only same-repository PRs receive result comments.
The sweep also compares actual Orchard VM names with closed attempts, deleting
VMs whose creation was committed after the original request disconnected and
cleanup had already observed 404. Active attempts and unrelated VMs are excluded.

Controller, billing or GitHub outages leave the reservation in `finishing` for
another sweep. Inspect sanitized `execution_cleanup_pending` logs and old open
dispatches when diagnosing cleanup delays. Explicit retries use the
[`RetryBuildJob` API](JOB_RETRY.md); dependency/matrix scheduling remains separate.

## Configuration and deployment

Deploy the additive SQL Connect schema and the `dispatch` and `logs` connectors first.
Deploy `startBuildGuest`, `buildGuestEvent` and `recoverBuildExecutions` with
the same Orchard, GitHub, billing and Functions CD settings used by the
existing executor. The two new Functions use `OPENCI_EXECUTOR_SERVICE_ACCOUNT`.
The dispatcher needs enqueue access to the new queue and invoker access to its
private target. The guest endpoint accepts public HTTPS with its own per-attempt
authentication. Copy the executor's runtime-only settings into the Functions
environment before switching dispatch. Apply the scoped queue/service grants
in `infra/orchard/runtime_iam.tf` after those resources exist.

Deploy `dispatchBuildJob` last. New reservations are marked `orchard-guest`.
Existing reservations retain their previous backend. Keep the Job, its original
name and recovery permissions until all legacy reservations are closed. It can
then be retired. Validate one Linux and one macOS build with private checkout,
live logs, cancellation, VM deletion, a closed billing record and the final
GitHub Check in staging.

| Environment                                       | Value                                                                                      |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| `GOOGLE_CLOUD_PROJECT` / `GCLOUD_PROJECT`         | FSC project                                                                                |
| `BUILD_EXECUTOR_JOB`                              | Legacy Job path for recovery while draining                                                |
| `BUILD_EXECUTOR_TIMEOUT_SECONDS`                  | Default 3600; 60–86400                                                                     |
| `ORCHARD_API_URL`, `ORCHARD_SERVICE_ACCOUNT_NAME` | Controller and service account                                                             |
| `ORCHARD_SERVICE_ACCOUNT_TOKEN`                   | Secret binding                                                                             |
| `ORCHARD_CA_CERT`                                 | Optional PEM CA                                                                            |
| `ORCHARD_USE_WORKER_MEMORY`                       | Optional `true` to use each worker's default VM memory; defaults to `false`                |
| `GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY`         | App ID and secret binding                                                                  |
| `GITHUB_API_BASE_URL`, `GITHUB_BASE_URL`          | Defaults `https://api.github.com`, `https://github.com`; no trailing slash                 |
| `BILLING_STRIPE_LIVEMODE`                         | Required `true` or `false`, matching the billing backend                                   |
| `BILLING_DASHBOARD_ORIGIN`                        | Optional Cloud billing link origin, defaults to `https://dashboard.openci.org`             |
| `SECRET_MANAGER_PROJECT`                          | Project ID or number exactly matching stored secret version paths; defaults to FSC project |

Linux workflows use `base-linux` on Vetu/amd64 with the vCPU count and memory
from the job's reservation. Checkout and workflow execution share
`/home/admin/openci-build`. The image supplies FVM, Java 17 and the Android SDK.
After checkout, the executor loads team secrets for non-fork workflows and
masks their values in logs, as it does on macOS.
All connected teams can select Linux Medium or Linux Large. Cloud runs and retries use the same
card verification and postpaid admission as macOS.

For macOS, `ORCHARD_USE_WORKER_MEMORY=true` lets Orchard choose the VM's
memory from the selected worker's `--default-memory`. For example, two slots on
an 8 GiB Mac can use 4096 MiB each, and two slots on a 24 GiB Mac can use 12288
MiB each. The dispatch memory remains the minimum admission reservation; existing
VM capacity accounting includes Orchard's actual `assignedMemory`.

Before enabling this mode, drain existing VMs and configure every eligible worker
so its default memory is at least the dispatch reservation and its slot count
times default memory does not exceed its physical memory. The executor checks
these conditions and rejects larger existing/manual VMs that would invalidate
the partition. Keep this fleet dedicated to these partitions. Assigning all
physical memory to guests leaves host memory pressure and swapping to be checked
under representative concurrent workloads. With the flag unset, explicit dispatch
memory continues to be used.

The guest Functions use the existing executor identity for privileged FSC operations,
card eligibility, GitHub and permitted Secret Manager versions. Recovery retains
its own identity, controller connectivity, scheduler invocation and billing access.
The VM's callback credentials give it access to its own attempt only.

Run the commands in [README.md](README.md#local-checks). The executor suite uses
real SQL Connect with fake Orchard/GitHub/Cloud Run boundaries; separate Node
tests exercise the actual Orchard HTTP/WebSocket client over loopback.

## Optional workflow file cache

Use a dedicated private R2 Standard bucket with a seven-day object expiration
rule. Grant an R2 key object read/write access to this bucket only. Store
`accountId`, `bucket`, `accessKeyId`, `secretAccessKey` and `tokenKey` as one
JSON object in the `OPENCI_CACHE_R2_CREDENTIALS` Secret Manager secret.
Generate an independent random 32-byte `tokenKey` encoded as lowercase hex.
Rotating it invalidates the workflow tokens and changes the cache namespace.

Set `OPENCI_CACHE_ENABLED=true` at deployment and runtime to bind the secret
to `buildGuestEvent`. Redeploy `startBuildGuest` to package the updated runner.
Leave the flag unset for deployments without a cache. The default requires
no secret, additional service or database migration.

After a verified same-repository PR checkout, the runner injects
`OPENCI_CACHE_URL` and `OPENCI_CACHE_TOKEN` into the workflow. Linux pushes
to the repository's default branch can only cache debug base APKs. The
executor reads `default_branch` from the GitHub repository it verifies for checkout.
Missing branch metadata, other pushes, releases, forks and golden updates
do not grant push access. Only the active workflow can obtain new URLs while
its GitHub connection remains active.

Cache entries are isolated by project, team, GitHub instance, installation,
repository ID and the secret versions loaded for the run. Regular file keys
also include the PR number and are unavailable on pushes. Linux jobs share
Android base APKs and macOS jobs share iOS archive bases across same-repository
PRs with the same target branch and workflow file. The executor selects the
platform from the job. Keys for the other platform remain scoped to the PR.

| Key                                          | Same-repository PRs | Default branch pushes |
| -------------------------------------------- | ------------------- | --------------------- |
| `^apksim-android-x64-debug-v1-[a-f0-9]{64}$` | Read and write      | Read and write        |
| `^release-apk-v1-[a-f0-9]{64}$`              | Read and write      | Denied                |
| `^ios-archive-v1-[a-f0-9]{64}$`              | Read and write      | Denied                |

The dispatch token binds the permitted locations to the issuing job and run.

An unmerged PR can populate a reserved key. Enable APK reuse only when all
same-repository PR authors can be trusted to supply native code and assets
to other PRs and, for debug APKs, to default branch runs. Keep production
signing keys out of PRs. The first matching build populates the shared cache.
Existing PR-local APKs are never promoted.

Redeploy `buildGuestEvent` to share new release bases from workflows already
using `isLightning: true` with `openci_workflow` 0.27.4 and a compatible runner.
To share debug bases with default branch pushes, deploy `startBuildGuest`
and `buildGuestEvent` and use `openci_workflow` 0.27.3 or later.

POST JSON to `OPENCI_CACHE_URL` with a Bearer `OPENCI_CACHE_TOKEN`. Supply
`operation` (`save` or `restore`) and `key` (1–256 ASCII characters matching
`[A-Za-z0-9][A-Za-z0-9_.:-]*`). A save also requires `size` in bytes (1 to
256 MiB) and `sha256` as 64 lowercase hex digits.

The response contains `method`, `url` and `headers` for one object. Use these
directly with R2, without forwarding the Bearer token or following redirects.
Treat the URL as a credential. An issued URL remains usable until its expiry,
at most 120 seconds and bounded by the build deadline.

- PUT signs the content length, digest metadata and `If-None-Match: *`. HTTP
  412 means an entry already exists. Keep the first successful write.
- GET returns 404 on a miss. Stream into a temporary file, enforce the size
  limit and verify `Content-Length` and `x-amz-meta-sha256` before replacing
  the destination. The digest is supplied by the writer. Treat malformed or
  unavailable entries as misses and rebuild normally.

## CLI golden updates

Apply the private golden transfer bucket and signing grants in
`infra/orchard/goldens.tf`, then deploy the SQL Connect schema and
`dispatch` connector. Deploy the executor image with its bundled
`golden_guest.py` before exposing the `goldenUpdates` callable. Set
`GITHUB_APP_ID` to the app that owns the repository connections. A team member
can submit a connected repository when the team's billing status confirms a
registered card. The original pilot repository keeps its existing eligibility
through `OPENCI_LINUX_PILOT_REPOSITORY_ID`.

Golden jobs use the normal Linux Medium reservation, billing, logs and VM
cleanup. The guest runner obtains signed transfers through its control callback and reconstructs the working tree before
running the Flutter tests. It returns only changed golden PNGs and omits team
secrets and GitHub Check publication. Transfers use short-lived, object-scoped
URLs. The bucket expires inputs and results after one day.
