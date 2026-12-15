#!/usr/bin/env bash
# The stable current.html must be the edition CURRENT names, and published
# editions are never removed. Run in CI (.github/workflows/sku-guideline.yml).
set -euo pipefail
cd "$(dirname "$0")/../docs/sku-guideline"
v="$(tr -d '[:space:]' < CURRENT)"
[[ -f "versions/v${v}.html" ]] || { echo "CURRENT=${v} but versions/v${v}.html is missing" >&2; exit 1; }
if ! diff -q <(sed "s#href='versions/#href='#g" current.html) "versions/v${v}.html" >/dev/null; then
  echo "current.html differs from versions/v${v}.html" >&2; exit 1
fi
for old in 1.1 1.2; do
  [[ -f "versions/v${old}.html" ]] || { echo "published edition v${old} was removed" >&2; exit 1; }
done
echo "sku guideline: current = v${v}; editions ok"
