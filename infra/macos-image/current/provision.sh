#!/bin/bash
set -euo pipefail

[[ $(id -un) == admin && $HOME == /Users/admin && $(sysctl -n hw.model) == VirtualMac* ]]
config=/usr/local/share/openci-image/current.json
url=$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["patrol_fork_url"])' "$config")
revision=$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["patrol_fork_ref"])' "$config")
repo=/usr/local/share/openci-image/patrol
git init -q "$repo"
git -C "$repo" fetch -q --depth=1 "$url" "$revision"
git -C "$repo" checkout -q --detach FETCH_HEAD
[[ $(git -C "$repo" rev-parse HEAD) == "$revision" ]]

# Global activation has no workspace overrides. Bind the CLI's two sibling
# dependencies to this same checkout before pub builds its offline snapshot.
sed -i '' -E 's@^  (adb|patrol_log): .+$@  \1: {path: ../\1}@' "$repo/packages/patrol_cli/pubspec.yaml"
stamp=$(git -C "$repo" show -s --format=%cI HEAD)
GIT_AUTHOR_DATE="$stamp" GIT_COMMITTER_DATE="$stamp" git -C "$repo" \
  -c user.name=OpenCI -c user.email=image@localhost -c commit.gpgsign=false \
  commit -qm 'Resolve Patrol CLI siblings from the same fork revision' -- packages/patrol_cli/pubspec.yaml
dart pub global activate --source git --git-path packages/patrol_cli "$repo"
# Keep Patrol available to the executor's non-login shell and custom scripts.
sudo -n mkdir -p /usr/local/bin
sudo -n ln -sfn "$HOME/.pub-cache/bin/patrol" /usr/local/bin/patrol
cp "$HOME/.pub-cache/global_packages/patrol_cli/pubspec.lock" \
  /usr/local/share/openci-image/patrol-cli-pubspec.lock
