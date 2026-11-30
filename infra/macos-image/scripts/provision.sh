#!/bin/bash
set -euo pipefail

config=/usr/local/share/openci-image/toolchain.json
value() { /usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$config" "$1"; }
[[ $(id -un) == admin && $HOME == /Users/admin && $(sysctl -n hw.model) == VirtualMac* ]]
[[ $(sw_vers -buildVersion) == "$(value macos_build)" ]]
[[ $(xcodebuild -version) == "$(printf 'Xcode %s\nBuild version %s' "$(value xcode_version)" "$(value xcode_build)")" ]]
sudo -n true
# Existing Patrol/Node inventory reads current.json.
ln -sfn toolchain.json /usr/local/share/openci-image/current.json

# Bootstrap FVM with Cirrus's Flutter and reuse its populated Android SDK.
"$HOME/flutter/bin/dart" pub global activate fvm "$(value fvm_version)"
if [[ ! -d "$HOME/Library/Android/sdk" ]]; then
  test -d "$HOME/android-sdk"
  mkdir -p "$HOME/Library/Android"
  ln -s "$HOME/android-sdk" "$HOME/Library/Android/sdk"
fi

sudo -n mkdir -p /usr/local/bin
rbenv rehash
for tool in ruby gem bundle pod fastlane; do
  test -x "$HOME/.rbenv/shims/$tool"
  sudo -n ln -sfn "$HOME/.rbenv/shims/$tool" "/usr/local/bin/$tool"
done

# Keep both Node installations available through mise. The non-login shell
# also needs a default node, npm and npx before a workflow selects a version.
node_versions=$(/usr/bin/python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))["node_versions"]))' "$config")
while IFS= read -r version; do
  mise install "node@$version"
  default_node=$(mise where "node@$version")
done <<< "$node_versions"
for tool in node npm npx; do
  sudo -n ln -sfn "$default_node/bin/$tool" "/usr/local/bin/$tool"
done

# Cirrus sets its Android paths in .zprofile. Select the OpenCI tools last.
cat >> "$HOME/.zprofile" <<'PROFILE'

export ANDROID_HOME="$HOME/Library/Android/sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export JAVA_HOME="/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home"
export PATH="$HOME/fvm/default/bin:$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
PROFILE

java_home=/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home
android_home="$HOME/Library/Android/sdk"
sudo -n ln -sfn "$java_home/bin/java" /usr/local/bin/java
sudo -n ln -sfn "$java_home/bin/javac" /usr/local/bin/javac
sudo -n ln -sfn "$android_home/cmdline-tools/latest/bin/sdkmanager" /usr/local/bin/sdkmanager
sudo -n ln -sfn "$android_home/platform-tools/adb" /usr/local/bin/adb
