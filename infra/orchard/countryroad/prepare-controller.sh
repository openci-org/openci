#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(hostname -s) == countryroad && $(id -un) == countryroad ]]
[[ $(loginctl show-user "$(id -u)" -p Linger --value) == yes ]]
src=$(cd "$(dirname "$0")" && pwd)
root="$HOME/.local/share/openci-orchard-controller"
unit="$HOME/.config/systemd/user/openci-orchard-controller.service"
[[ -x /usr/local/bin/orchard && -f "$src/controller.service" && ! -L "$root" && ! -L "$unit" ]]

if [[ ! -e "$root" ]]; then
  mkdir -p "$HOME/.local/share"
  tmp=$(mktemp -d "$HOME/.local/share/.openci-controller.XXXXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
  mkdir "$tmp/home" "$tmp/db"
  openssl req -x509 -nodes -newkey rsa:3072 -sha256 -days 825 \
    -subj '/CN=countryroad.tail4beb18.ts.net' \
    -addext 'subjectAltName=DNS:countryroad.tail4beb18.ts.net,IP:100.69.233.85,IP:127.0.0.1' \
    -keyout "$tmp/controller.key" -out "$tmp/controller.crt" 2>/dev/null
  { printf 'ORCHARD_BOOTSTRAP_ADMIN_TOKEN='; openssl rand -hex 32; } > "$tmp/controller.env"
  printf '%s\n' 'ORCHARD_LISTEN=127.0.0.1:16444' > "$tmp/listen.env"
  touch "$tmp/.countryroad-controller"
  mv -T --no-clobber -- "$tmp" "$root"
  [[ ! -e $tmp ]]
  trap - EXIT
fi
[[ -f "$root/.countryroad-controller" && -s "$root/controller.env" && -s "$root/controller.key" ]]
openssl x509 -checkend 86400 -noout -in "$root/controller.crt" >/dev/null
mkdir -p "$(dirname "$unit")"
if [[ -e $unit ]]; then
  cmp -s "$src/controller.service" "$unit"
else
  install -m 0644 "$src/controller.service" "$unit"
fi
systemctl --user daemon-reload
systemctl --user enable --now openci-orchard-controller.service
systemctl --user is-active openci-orchard-controller.service
openssl x509 -in "$root/controller.crt" -noout -enddate -fingerprint -sha256
