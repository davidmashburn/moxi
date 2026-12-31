#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

bash scripts/web_package_check.sh

# Browser-backed checks use an isolated profile and a synthetic origin.
if [[ -n ${MOXI_PLAYWRIGHT_MODULE:-} ]] || node -e 'require.resolve("playwright")' 2>/dev/null; then
  node tests/web_documents.mjs
else
  echo "Web document checks skipped: set MOXI_PLAYWRIGHT_MODULE or install Playwright"
fi
