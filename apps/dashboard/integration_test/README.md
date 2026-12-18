# Dashboard Android E2E

The [Dashboard workflow](../../../openci/dashboard/dashboard_e2e.dart) runs
startup and email sign-in against a single debug APK.

To measure base APK reuse, run `e2e: dashboard` on a new pull request. Wait for
`APK cache | miss`, `saved=true`, and both tests to pass. Retry the same job
at the same commit and check for `APK cache | hit, skipped Gradle`.

Compare `APK ready` and `tests` in the two logs. `APK ready` already includes
cache transfers. Add `tests` to get the time from build start through the test
run. Report the full CI job duration separately to include runner setup.
