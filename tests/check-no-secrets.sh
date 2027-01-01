#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

FAIL=0

# Ensure gitignored local files are never tracked
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if git ls-files --error-unmatch fleet.env >/dev/null 2>&1; then
    echo "FAIL: fleet.env is tracked by git!" >&2
    FAIL=1
  fi
fi

# Scan tracked (or non-ignored) repo files for obvious secret/PII patterns
TARGETS=$(git ls-files 2>/dev/null || find . -maxdepth 4 -type f ! -path './.git/*' ! -name 'fleet.env')
PATTERN='(gho_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{35}|BEGIN [A-Z ]*PRIVATE KEY|100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.[0-9]+\.[0-9]+|frp-gap\.com)'

while IFS= read -r f; do
  [ -n "$f" ] && [ -f "$f" ] || continue
  [ "$f" = "tests/check-no-secrets.sh" ] && continue
  if grep -nE "$PATTERN" "$f"; then
    echo "FAIL: potential secret or private address in $f" >&2
    FAIL=1
  fi
done <<< "$TARGETS"

if [ "$FAIL" -ne 0 ]; then
  exit 1
fi
echo "OK: no secrets or private addresses detected."
