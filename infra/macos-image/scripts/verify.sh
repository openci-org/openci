#!/bin/bash
set -euo pipefail

python=/usr/bin/python3
config=/usr/local/share/openci-image/toolchain.json
value() { "$python" -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$config" "$1"; }
[[ $(id -un) == admin && $(uname -m) == arm64 && $(sysctl -n hw.model) == VirtualMac* ]]
[[ $(xcrun --sdk iphonesimulator --show-sdk-version) == "$(value iphoneos_sdk)" ]]
[[ $(xcrun --sdk macosx --show-sdk-version) == "$(value macos_sdk)" ]]
xcrun simctl list runtimes --json | "$python" -c '
import json, sys
identifier = "com.apple.CoreSimulator.SimRuntime.iOS-" + sys.argv[1].replace(".", "-")
assert any(r["identifier"] == identifier and r["version"] == sys.argv[1] and
           r["buildversion"] == sys.argv[2] and r["isAvailable"]
           for r in json.load(sys.stdin)["runtimes"]), (identifier, sys.argv[2])' \
  "$(value ios_runtime_version)" "$(value ios_runtime_build)"
pod --version
fastlane --version

# Only test for credentials; never print their contents into build logs.
for credential in \
  "$HOME/.aws/credentials" "$HOME/.config/gcloud/application_default_credentials.json" \
  "$HOME/.config/gcloud/credentials.db" \
  "$HOME/.config/gh/hosts.yml" "$HOME/.netrc" "$HOME/.git-credentials" \
  "$HOME/.docker/config.json" "$HOME/.pub-cache/credentials.json" \
  "$HOME/Library/Application Support/shorebird/credentials.json" \
  "$HOME/.config/shorebird/credentials.json" "$HOME/.config/dart/pub-credentials.json" \
  "$HOME/Library/Application Support/dart/pub-credentials.json" \
  "$HOME/actions-runner/.credentials"; do
  if [[ -s "$credential" ]]; then
    printf 'Refusing to bake credentials: %s\n' "$credential" >&2
    exit 1
  fi
done
if git config --global --get-regexp 'credential\..*password|http\..*extraheader' >/dev/null 2>&1; then
  echo 'Refusing to bake Git authentication configuration' >&2
  exit 1
fi
identities=$(security find-identity -p codesigning)
if grep -Eq '^[[:space:]]+[0-9]+\)' <<< "$identities"; then
  echo 'Refusing to bake signing identities' >&2
  exit 1
fi
echo OPENCI_IMAGE_TOOLCHAIN_VERIFIED
