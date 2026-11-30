#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-adb}
case "$mode" in
  adb|patrol) ;;
  *) echo "Usage: $0 [adb|patrol]" >&2; exit 2 ;;
esac
export ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

run=$(mktemp -d)
export ANDROID_AVD_HOME="$run/avds"
mkdir -p "$ANDROID_AVD_HOME"
pids=()
cleanup() {
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
}
trap cleanup EXIT

date -u
uname -m
systemd-detect-virt || true
nproc
free -h
ls -l /dev/kvm
emulator -accel-check
emulator -version | sed -n '1,4p'
flutter --version

image='system-images;android-35;google_apis;x86_64'
if [[ ! -f "$ANDROID_HOME/system-images/android-35/google_apis/x86_64/system.img" ]]; then
  sdkmanager "$image"
fi
flutter pub get
flutter analyze --no-pub
if [[ "$mode" == patrol ]]; then
  dart run patrol_cli:main build android --debug --emit-test-manifest --target patrol_test/pairing_test.dart
  apk=build/app/outputs/apk/debug/app-debug.apk
  test_apk=build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
  sha256sum "$test_apk"
else
  flutter build apk --debug --target-platform android-x64 --no-pub
  apk=build/app/outputs/flutter-apk/app-debug.apk
fi
(cd android && ./gradlew --stop)
sha256sum "$apk"

adb start-server
for port in 5554 5556; do
  if adb devices | awk -v serial="emulator-$port" '$1 == serial {found=1} END {exit !found}'; then
    echo "ADB port $port already belongs to another device" >&2
    exit 1
  fi
done
for port in 5554 5556; do
  name="Pairing$port"
  echo no | avdmanager create avd -n "$name" -k "$image" -d pixel_2 >/dev/null
  emulator -avd "$name" -port "$port" -no-window -no-audio -no-boot-anim -no-snapshot \
    -gpu swiftshader_indirect -memory 1536 -cores 2 -no-metrics \
    -packet-streamer-endpoint default >"$run/$name.log" 2>&1 &
  pids+=("$!")
done
boot_deadline=$((SECONDS + 300))
for index in 0 1; do
  port=$((5554 + 2 * index))
  until [[ "$(timeout 4 adb -s "emulator-$port" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)" == 1 ]]; do
    if ! kill -0 "${pids[$index]}" 2>/dev/null || ((SECONDS > boot_deadline)); then
      tail -60 "$run"/Pairing*.log
      exit 1
    fi
    sleep 2
  done
  echo "Booted emulator-$port, Android API $(adb -s "emulator-$port" shell getprop ro.build.version.sdk)"
done
adb devices -l
if command -v netsim >/dev/null; then netsim devices || true; fi
if [[ "$mode" == patrol ]]; then
  python3 tool/run_patrol.py "$apk" "$test_apk"
else
  python3 tool/verify_pairing.py "$apk"
fi
