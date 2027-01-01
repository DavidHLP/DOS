#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

echo "=== [1/7] Per-file Shell & Python syntax checks ==="
SHELL_FILES=(
  bin/agent-display bin/dos-doctor bin/dos-apply
  stick/build.sh stick/install-baremetal.sh stick/flash.sh stick/find.sh stick/wait.sh stick/secret.sh stick/desktop.sh stick/github.sh
  stick/root/usr/local/bin/dos stick/root/usr/local/bin/dos-chromium stick/root/usr/local/bin/dos-update-agents
  stick/root/usr/local/lib/dos/agent-shell.sh stick/root/usr/local/lib/dos/release
  stick/root/usr/local/sbin/dos-firstboot stick/root/usr/local/sbin/dos-kernel-check stick/root/usr/local/sbin/net-watchdog stick/root/usr/local/sbin/dos-janitor
  stick/root/etc/profile.d/90-dos-agent.sh
  profiles/role-dev/nvidia-d3cold/zz-disable-nvidia.conf
  tests/check-no-secrets.sh tests/run-tests.sh tests/vm-install.sh
)
for sf in "${SHELL_FILES[@]}"; do
  bash -n "$sf"
done

python3 -B -W error::ResourceWarning -c '
import ast, sys
for p in sys.argv[1:]:
    with open(p, encoding="utf-8") as fh:
        ast.parse(fh.read(), filename=p)
' \
  profiles/net-cn/ssh-route \
  stick/root/usr/local/bin/dos-space \
  stick/root/usr/local/lib/dos/desktop_mcp.py \
  stick/root/usr/local/lib/dos/clock.py
echo "OK: all ${#SHELL_FILES[@]} shell scripts + 4 Python modules passed syntax checks."

echo "=== [2/7] Secret & PII leak guard ==="
./tests/check-no-secrets.sh

echo "=== [3/7] Real sudoers & nftables syntax checks ==="
if command -v visudo >/dev/null 2>&1; then
  visudo -cf stick/root/etc/sudoers.d/90-dos
fi
if command -v nft >/dev/null 2>&1; then
  if unshare -Urn nft list tables >/dev/null 2>&1; then
    unshare -Urn nft -c -f stick/root/etc/dos/firewall.nft
    echo "OK: firewall.nft validated via unshare nft -c -f."
  elif nft list tables >/dev/null 2>&1; then
    nft -c -f stick/root/etc/dos/firewall.nft
    echo "OK: firewall.nft validated via nft -c -f."
  else
    echo "SKIP: nft -c -f requires CAP_NET_ADMIN or userns."
  fi
fi

echo "=== [4/7] Python unittest suite ==="
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p 'test_*.py' -v

echo "=== [5/7] dos-apply & stick/build.sh dry-run matrix ==="
./bin/dos-apply --role base --dry-run >/dev/null
./bin/dos-apply --role service --skip-system --dry-run >/dev/null
./bin/dos-apply --role dev --dedicated --disable-nvidia --install-ssh-route --clear-mise-cache --dry-run >/dev/null
./bin/dos-apply --role vps --dry-run >/dev/null
REMOTE_DRY=$(./bin/dos-apply --host dummy-host --role dev --install-ssh-route --dry-run)
printf "%s\n" "$REMOTE_DRY" | grep -q -- "--install-ssh-route"
DRY_RUN=1 ./stick/build.sh >/dev/null
echo "OK: all dry-run matrices passed."

echo "=== [6/7] dos-doctor --share redaction check ==="
DOC_OUT=$(./bin/dos-doctor --share || true)
printf "%s\n" "$DOC_OUT" | grep -q "<redacted-host>"
echo "OK: dos-doctor --share redacted host label."

echo "=== [7/7] agent-display CLI check ==="
./bin/agent-display list >/dev/null
if ./bin/agent-display invalid-cmd >/dev/null 2>&1; then
  echo "FAIL: agent-display accepted invalid command" >&2
  exit 1
fi
echo "OK: agent-display CLI checks passed."

echo ""
echo "All DOS tests passed."
