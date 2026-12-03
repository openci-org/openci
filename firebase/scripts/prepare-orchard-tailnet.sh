#!/usr/bin/env bash
set -euo pipefail
root=${1:?Functions source directory}
project=${2:?Firebase project ID or --install}
if [[ $project != --install ]]; then
  envfile="$root/.env.$project"
  if [[ -z ${ORCHARD_TAILNET_CONFIG:-} ]] && ! grep -qs '^ORCHARD_TAILNET_CONFIG=.' "$envfile"; then
    exit 0
  fi
fi
dir="$root/lib/functions/orchard-bin"
mkdir -p "$dir"
verify() {
  (cd "$1" && shasum -a 256 -c - >/dev/null 2>&1 <<'HASHES'
6ff883f468ded6221ba16a34c09cbf8ba4488bf889bf6575e040684677e1a02c  tailscale
38f0ffb0f156ca3ebad33c420bea626933e877be54c38c66cfa155dfa84540af  tailscaled
HASHES
  )
}
if [[ -x $dir/tailscale && -x $dir/tailscaled ]] && verify "$dir"; then exit 0; fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/openci-tailnet.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
version=1.104.7
curl --fail --silent --show-error --retry 2 --proto '=https' \
  "https://pkgs.tailscale.com/stable/tailscale_${version}_amd64.tgz" -o "$tmp/archive"
printf '%s  %s\n' 'e56693ff74a64f2591b7e819c280635a100aae1ddfb0ef058fcd052b7cd8d16c' "$tmp/archive" | shasum -a 256 -c - >/dev/null
tar -xzf "$tmp/archive" -C "$tmp" --strip-components=1 \
  "tailscale_${version}_amd64/tailscale" "tailscale_${version}_amd64/tailscaled"
verify "$tmp"
install -m 0755 "$tmp/tailscale" "$tmp/tailscaled" "$dir/"
