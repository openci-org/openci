#!/usr/bin/env bash
set -euo pipefail

export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/android-sdk}}"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

run_dir=$(mktemp -d)
export ANDROID_AVD_HOME="$run_dir/avd"
emulator_pid=
cleanup() {
  if [[ -n "$emulator_pid" ]]; then
    kill "$emulator_pid" 2>/dev/null || true
    wait "$emulator_pid" 2>/dev/null || true
  fi
  rm -rf "$run_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Finish the Gradle build before starting the emulator on the 8 GiB worker.
dart run patrol_cli:main build android --debug --emit-test-manifest \
  --target patrol_test/smoke_test.dart
(cd android && ./gradlew --stop)

image='system-images;android-35;google_apis;x86_64'
if [[ ! -f "$ANDROID_HOME/system-images/android-35/google_apis/x86_64/system.img" ]]; then
  sdkmanager "$image"
fi
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd -n dashboard -k "$image" -d pixel_2

device=emulator-5554
if adb devices | awk -v device="$device" '$1 == device { found = 1 } END { exit !found }'; then
  echo "$device is already in use" >&2
  exit 1
fi
emulator -avd dashboard -port 5554 -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader_indirect -memory 1536 -cores 2 -no-metrics > "$run_dir/emulator.log" 2>&1 &
emulator_pid=$!
deadline=$((SECONDS + 300))
until [[ "$(timeout 5 adb -s "$device" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; do
  if ! kill -0 "$emulator_pid" 2>/dev/null || (( SECONDS >= deadline )); then
    echo "Android emulator failed to boot" >&2
    tail -50 "$run_dir/emulator.log" >&2
    exit 1
  fi
  sleep 2
done

dart run patrol_cli:main test-without-building --debug --device "$device"
