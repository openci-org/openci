# Dashboard Patrol tests (Android and iOS)

Patrol MCP is configured for Codex in the repository's `.codex/config.toml` as
`patrol_dashboard`. Open this repository (or `apps/dashboard`) as the Codex
project and reload its MCP servers after fetching dependencies:

```sh
cd apps/dashboard
flutter pub get
```

The server resolves the dashboard directory from the current Git checkout, so
the same configuration works in a worktree. It uses `dart` and `flutter` from
your PATH. The startup timeout is 60 seconds and the tool timeout is 30 minutes
to allow the initial native build.

The login test uses the regular Dashboard Firebase client configuration in
`lib/firebase_options.dart` and the platform file (`android/app/google-services.json`
or `ios/Runner/GoogleService-Info.plist`). Use a dedicated email/password account
in that Firebase project with its own E2E team.
For local Patrol CLI or MCP runs, set `DASHBOARD_PATROL_EMAIL` and
`DASHBOARD_PATROL_PASSWORD` in the ignored `apps/dashboard/.patrol.env`.
The app uses the Cloud connection to Firebase Auth and Data Connect.

## Run through MCP

1. Boot a fresh Android emulator or an iOS simulator running iOS 26 or later.
2. Call `devices` and select that device's ID.
3. Call `run` with your device ID in place of `DEVICE_ID`.

   ```json
   {
     "testFile": "patrol_test/smoke_test.dart",
     "device": "DEVICE_ID",
     "timeoutMinutes": 20
   }
   ```

4. Inspect the result with `screenshot`, `native-tree`, or `status` as needed.
5. Call `quit` to close the develop session.

The MCP `run` timeout defaults to five minutes. Use the longer timeout above for
the first build.

## Run without MCP

From `apps/dashboard`, pass the ID of a running Android emulator (shown here) or
iOS simulator to the CLI resolved alongside `patrol_mcp`.
For Android, place the Firebase client file at `android/app/google-services.json`
and add `$ANDROID_HOME/platform-tools` to `PATH` so Patrol can run `adb`.

```sh
dart run patrol_cli:main doctor
dart run patrol_cli:main test --target patrol_test/smoke_test.dart --device emulator-5554
```

## OpenCI workflows

`Dashboard Android Patrol` runs `smoke_test.dart` on Linux Large for pull
requests that change the Android project, Patrol tests, workflow, or dependencies.
It uses `GOOGLE_SERVICES_JSON_BASE64` for the Android build. The job builds both
APKs, stops Gradle, then runs the test on a fresh API 35 emulator. The smoke test
runs without a login.

The `Dashboard iOS Patrol` workflow in `openci/dashboard/ios/patrol.dart`
runs on pull requests targeting any branch and on pushes to `develop`, using
the same path filters for changes to Dashboard or its dependencies.
It supplies the Firebase client configuration and both login secrets from the
team that runs this repository's CI. Use `openci register secret` for each
credential. The workflow passes both `Secret` references to
`ci.patrol.test(env: [...])`. The test reads them with `String.fromEnvironment`.

The workflow uses the API to create a fresh iPhone 17 Pro simulator with the newest
compatible installed iOS runtime (iOS 26 or later), waits up to ten minutes for its
first boot, then runs `app_startup_test.dart` with `patrol test`. Test failures fail
the CI job. The simulator is shut down and deleted in `finally`, including after
a test failure. `ci.patrol.test()` throws on failure so that cleanup can finish
before the workflow fails.
Patrol CLI comes from the project's resolved dependencies.

To run the complete iOS workflow locally, export `DASHBOARD_PATROL_EMAIL`,
`DASHBOARD_PATROL_PASSWORD`, `FIREBASE_OPTIONS_DART_BASE64` and
`GOOGLE_SERVICE_INFO_PLIST_BASE64`, then run this from the repository root with
Flutter 3.47.8's Dart on `PATH`:

```sh
dart run openci/dashboard/ios/patrol.dart
```

## Test coverage

`app_startup_test.dart` calls the real Dashboard `main()` entrypoint, including
preferences, localization, Firebase Auth initialization, and routing. It checks
that the signed-out app renders the login form with an enabled Google sign-in button,
then goes to the device's home screen and returns to the same login screen. It enters
the test credentials, taps the email login button, and waits for `DashboardRoot`.
That screen becomes visible after Firebase sign-in and Data Connect team selection.

Run it on a fresh emulator or simulator, or one where Dashboard is
signed out with the Cloud connection selected. The test does not clear saved
preferences or sign out an existing session. A reused authenticated or
self-hosted session can therefore prevent the expected login screen from
appearing.

`smoke_test.dart` remains a self-contained Patrol setup check: it taps a Flutter
button, opens the device's home screen, returns to the app, and checks that state
survived.
To exercise Dashboard sign-in, select `patrol_test/app_startup_test.dart`.

The `RunnerUITests` target uses the app's existing Swift Package Manager
integration. Physical iOS devices additionally require signing configuration;
the initial verification uses a simulator.

Generated `test_bundle.dart` / `patrol_test_bundle.dart` files and local
`.patrol.env` files are ignored.

References: [Patrol setup](https://patrol.leancode.co/documentation#ios-setup)
and [Patrol MCP](https://pub.dev/packages/patrol_mcp).
