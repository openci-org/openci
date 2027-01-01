# Private artifacts and Flutter golden updates

## Enable on an existing host

1. Apply migrations through `20270101110000_golden_billing.sql` for Hosting
   previews and Cloud billing checks. Assign a dedicated Postgres login only
   `genuineci_artifact_api` with `INHERIT FALSE`. The worker already runs as
   `genuineci_build_worker`. Never reuse the worker login.
2. Start the Storage service and persist its data as in
   [Lightning](LIGHTNING.md). Create the **private** bucket
   `genuineci-artifacts` through the internal Storage API with a 268435456 byte
   object limit. Do not add public download policies. Keep Storage and its
   separate signing key internal.
3. In `supabase/.env.dashboard-api` set `BUILD_ARTIFACT_DB_URL` for that login
   and `BUILD_ARTIFACT_SERVICE_KEY` for the Storage service. Only the artifact
   function receives these two settings. Keep the env file private.
4. In `supabase/.env.build` set
   `BUILD_ARTIFACT_URL=https://ci.example.org/functions/v1/build-artifacts` to
   the host's own HTTPS endpoint. Permit binary requests through the proxy,
   preserve Content-Length, disable request body and authorization logging, and
   set the size limit to at least the configured artifact size.
5. Drain builds and recreate the Dashboard API, Kong and build runtime. Restart
   the Orchard TLS relay with the runtime if they share a network namespace.
   Test a small file and an isolated Flutter project before enabling users.

## Workflow output

In a trusted workflow using this SDK, call
`await ci.artifacts.upload('build/app.apk', name: 'app.apk');`. The path
resolves inside the workflow working directory. Uploads are create-only. Each
run can write 20 files of up to 256 MiB each. Only trusted non-fork GitHub
workflows receive the masked bearer, which stops working at cancellation,
revocation or lease expiry. Do not include sensitive data in artifacts.

Team members send an Auth bearer and publishable key to the endpoint. POST
`{"action":"list","runId":"<run UUID>"}` to obtain `files` with IDs, names,
sizes, SHA-256 digests and expiry. GET `?file=<file UUID>` for the bytes. The ID
alone grants no access. Verify the returned digest before processing files. The
endpoint streams data and never returns a Storage credential or signed URL.

## Golden updates

Cloud teams need a registered card before requesting an upload or starting a
render. If the CLI reports a missing card, set up billing in Dashboard and rerun
the command. Self-hosted and shadow deployments skip this check.

Select a Supabase profile and a team with the GitHub.com repository connected
and Linux CI enabled. Run `openci --update-goldens` in a Flutter package. The
CLI sends the full tracked and eligible untracked working tree, including local
edits. Review files before running. The limit is 128 MiB of source content in
20,000 files, with up to 129 MiB for the compressed request. Retries use the
same request ID for unchanged inputs.

The Linux image needs the pinned Flutter SDK and the default FVM SDK, plus GNU
dd, chmod and sha256sum. The worker delivers a standalone Dart helper over Incus
stdin. It materializes the snapshot in a fresh directory without a Git checkout,
team secrets or cache grants. It runs `flutter pub get`, then
`flutter test --no-pub --update-goldens` or the project's optional
`tool/genuineci_goldens.dart` hook (legacy `tool/openci_goldens.dart` is
supported). Return at most 64 MiB of changes to PNGs under test/**/goldens/.
Only the initiating user can download the result while still authorized. As with
other CI jobs, team members can read the build logs.

Golden uploads expire in 24 hours and regular artifacts in 14 days. Expiration
blocks access immediately. Each completed write sweeps up to 32 expired objects
through Storage before dropping their metadata. On idle hosts monitor disk usage
and arrange periodic cleanup through the same Storage API.
