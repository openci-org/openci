# Reviewed Firebase import

These Dart commands consume one reviewed UTF-8 JSON object on stdin. Run them in
`supabase/` on an isolated operator host. The source stays untouched.
`export.dart` converts an existing Auth and Data Connect export in memory and
emits inventory counts only. It does not connect to Firebase or make a backup.
`import.dart` uses the same converter, so the inventory output is never its
input.

## Prepare the source

Take a consistent source snapshot after draining queued and running work. Use
the Firebase Auth users array and the matching camelCase fields from
[Data Connect](../../../firebase/dataconnect/schema). Keep the original order
for retries. Include all members, reviewed repositories and secret references.
For example, this synthetic bundle has no secret values.

```json
{
  "project": "synthetic",
  "auth": {
    "users": [
      {
        "localId": "user-a",
        "email": "alice@example.test",
        "emailVerified": true,
        "disabled": false
      }
    ]
  },
  "dataConnect": {
    "teams": [{ "id": "team-a", "name": "Example", "runNumber": "8" }],
    "teamMembers": [{ "teamId": "team-a", "userId": "user-a" }],
    "gitHubConnections": [
      {
        "id": "connection-a",
        "teamId": "team-a",
        "githubApiBaseUrl": "https://api.github.com",
        "githubAppId": "1",
        "installationId": "2",
        "repositoryId": "3",
        "repositoryName": "app",
        "accountId": "4",
        "accountLogin": "example",
        "status": "active"
      }
    ],
    "secretReferences": [],
    "buildJobs": [],
    "buildRuns": []
  },
  "review": {
    "repositories": { "connection-a": { "defaultBranch": "main" } }
  }
}
```

- Auth accepts `uid` or `localId`. Remove password hashes, provider tokens and
  custom claims upstream. The converter discards them. Disabled, ambiguous
  or missing addresses quarantine the associated accounts and teams. Email
  comparisons ignore case and surrounding spaces. Verify ownership separately
  before mapping an existing confirmed Supabase user through
  `review.supabaseUserIds[uid]` (target UUID). Account creation uses Auth admin
  with a confirmed email, no password, and an operator-only reservation in
  `app_metadata` for interrupted imports. Users sign in via email OTP.
- Unverified users and their teams are quarantined by default. To require
  first-login verification for specific unverified users, include their exact
  Firebase UIDs in `review.pendingOtpUids`, for example `["user-b"]`. Review
  ownership carefully since the holder of that mailbox can claim the team's
  membership. Ensure email confirmation is enabled and OTP works before import.
  The importer creates unconfirmed accounts without passwords, sessions or
  emails, including users with no team. It restores any memberships immediately.
  These UIDs cannot reuse an existing account or specify `supabaseUserIds`.
  A retry requires the matching private reservation and Auth metadata.
- Confirm the GitHub App and installation IDs, supplying reviewed `appId` and
  `installationId` overrides alongside `defaultBranch` when moving to a new App.
  Suspended/removed connections are ignored. Resolve installation-wide rows to
  individually reviewed repositories first. No OAuth tokens or sessions move.
  Every imported repository starts with CI disabled and needs reauthorization.
- For each `secretReferences` row provide `teamId`, `name` and the pinned
  `secretVersionPath` from Secret Manager. Under `review.secretScopes`, map each
  full version path to `{"scope":"team"}` for an ordinary team secret. The
  converter and importer require a distinct numeric version path in the source
  project for each entry. Check the managed secret ID
  `openci-<team prefix>-<UUIDv4>` against the first 16 lowercase hexadecimal
  characters of SHA-256 over the original UTF-8 team ID. Review any legacy
  exceptions separately before accessing the secrets. For
  deployment credentials use e.g.
  `{"scope":"release","repository":"example/app","workflows":["genuineci/release.dart"]}`.
  Hosting credentials require `"scope":"hosting"` and the production `branch`
  too. Verify the team and repository for each reference. Apply requires a
  top-level `secrets` object keyed by those same version paths. Supply values
  directly in the input stream from an authorized process. Never use a
  command-line argument, terminal output, shell tracing or a plaintext file. The
  importer uses the existing Vault write and delivery-policy tables.
- For optional history include terminal `buildJobs` with their original
  `buildRuns`, following [the fixture](../../test/migration/export_test.dart).
  Each job becomes one latest attempt and one aggregate step. Skipped jobs have
  no run. The next number is at least the source team's `runNumber` and greater
  than every supplied attempt. Ambiguous historical numbers stay empty. If
  omitting history, supply a reconciled next team number that accounts for older
  per-job counters. A missing number or one used by multiple attempts within a
  team leaves the displayed number blank while preserving the terminal job.
  Retain the original export for previous attempts, artifacts,
  detailed step timing and historical billing records.
- Omit `buildLogs` unless independently scrubbed and reviewed. Set
  `review.logsRedacted` to true only after that review. Logs are sorted by
  sequence. Expired logs and runs without an expiration are skipped. Retention
  is capped at 14 days after completion and the source expiry. A plaintext check
  against supplied values is only a secondary safeguard.

## Plan and apply

1. Run `dart run tool/migration/export.dart` with the reviewed bundle on stdin.
   Compare counts to the source, especially missing, disabled, duplicate and
   unverified accounts. Resolve missing relationships and incomplete policies.
2. Use an isolated snapshot of the destination with migrations applied. Inject
   `MIGRATION_DB_URL` for the local database owner via a protected environment.
   Both DB and Auth endpoints must be loopback addresses. For a local CLI
   database add `?sslmode=disable`. Run `dart run tool/migration/import.dart`
   with the same reviewed bundle on stdin. This read-only pass checks mappings
   and collisions. It does not provision users, validate Vault values or
   exercise database write rules.
3. Back up the target database and Storage, retaining Vault keys securely.
   Quiesce account and team writes, block delivery to the new App and confirm
   the destination has no active builds. Disable database parameter logging,
   including `log_parameter_max_length` and `log_parameter_max_length_on_error`
   (both zero), plus request-body capture. Supply `MIGRATION_AUTH_URL` (e.g.
   `http://127.0.0.1:54321/auth/v1`), `MIGRATION_AUTH_SERVICE_KEY` (Auth admin)
   and, for Kong, `MIGRATION_API_KEY` (publishable key). Run
   `dart run tool/migration/import.dart --apply` with the reviewed bundle and
   ephemeral secret values. Run only one importer at a time.
4. Exit 0 indicates success. Exit 2 indicates quarantined zero-based source
   rows. Exit 1 indicates a stopped import. A team commits atomically,
   separately from Auth and other teams. Replaying identical input skips
   committed teams and resumes pending reservations. A changed team snapshot,
   deleted target or conflicting repository requires review. Replays never
   replace existing memberships or credentials.
5. Compare membership counts and secret names, test OTP and team isolation,
   verify number floors and rendered historical logs. Reauthorize the App in
   Dashboard. Validate the new App and workflow policies before switching
   delivery for each repository. Historical records do not enqueue builds.

## Recovery

Before cutover, keep the legacy service authoritative. On any discrepancy stop
the importer and keep new webhook delivery blocked. Correct quarantined rows and
retry the same snapshot. For full rollback restore the isolated target's
pre-import database, Storage and matching key material together, then validate
OTP and decryption. Avoid deleting existing Auth users or clearing the private
mapping tables manually. After new builds have started, drain them and reconcile
run numbers, deployments and changed memberships before routing any events back
to the old service. Keep an encrypted audit copy of the source metadata, review
decisions and count reports according to retention policy.

Run `dart test test/migration` against an already running local Supabase CLI
stack. Tests use random synthetic identities and clean up their own rows.
