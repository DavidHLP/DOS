#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

echo "=== [1/5] Shell & Python syntax checks ==="
bash -n bin/agent-display bin/dos-doctor bin/dos-apply \
  profiles/role-dev/nvidia-d3cold/zz-disable-nvidia.conf \
  tests/check-no-secrets.sh tests/run-tests.sh
python3 -B -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' profiles/net-cn/ssh-route
echo "OK: syntax checks passed."

echo "=== [2/5] Secret & PII leak guard ==="
./tests/check-no-secrets.sh

echo "=== [3/5] dos-apply --dry-run matrix ==="
./bin/dos-apply --role base --dry-run >/dev/null
./bin/dos-apply --role service --skip-system --dry-run >/dev/null
./bin/dos-apply --role dev --disable-nvidia --install-ssh-route --clear-mise-cache --dry-run >/dev/null
./bin/dos-apply --role vps --dry-run >/dev/null
echo "OK: all dos-apply --dry-run roles passed."

echo "=== [4/5] dos-doctor --share redaction check ==="
DOC_OUT=$(./bin/dos-doctor --share || true)
printf "%s\n" "$DOC_OUT" | grep -q "<redacted-host>"
echo "OK: dos-doctor --share redacted host label."

echo "=== [5/5] agent-display CLI usage check ==="
./bin/agent-display list >/dev/null
if ./bin/agent-display invalid-cmd >/dev/null 2>&1; then
  echo "FAIL: agent-display accepted invalid command" >&2
  exit 1
fi
echo "OK: agent-display CLI checks passed."

echo ""
echo "All DOS tests passed."
