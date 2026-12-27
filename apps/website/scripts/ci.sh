#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
npm_package=$(node -p 'require("../../package.json").packageManager')
exec npm exec --yes --package="$npm_package" --call \
  'npm ci --workspace openci-website --workspace landing-page --include-workspace-root &&
   npm run build:hosting'
