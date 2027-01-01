#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Register DOS desktop_mcp.py into Claude Code and Codex and activate dos-spaced on a remote host.
set -euo pipefail

HOST="${1:-}"
if [ -z "$HOST" ]; then
  echo "Usage: stick/desktop.sh <ssh-host>" >&2
  exit 2
fi

ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" 'bash -euo pipefail' <<'REMOTE'
# 1. Start and verify dos-spaced
systemctl --user daemon-reload
systemctl --user enable --now dos-spaced.service
sleep 1
/usr/local/bin/dos-space ping

# 2. Register desktop MCP in Claude Code (if installed)
if command -v claude >/dev/null 2>&1; then
  claude mcp remove --scope user desktop >/dev/null 2>&1 || true
  claude mcp add --scope user desktop -- /usr/bin/python3 /usr/local/lib/dos/desktop_mcp.py
fi

# 3. Register desktop MCP in Codex (~/.codex/config.toml)
mkdir -p ~/.codex
python3 - <<'PY'
from pathlib import Path
cfg = Path.home() / ".codex" / "config.toml"
text = cfg.read_text(encoding="utf-8") if cfg.exists() else ""
block = (
    '\n[mcp_servers.desktop]\n'
    'command = "/usr/bin/python3"\n'
    'args = ["/usr/local/lib/dos/desktop_mcp.py"]\n'
)
if "[mcp_servers.desktop]" not in text:
    cfg.write_text(text.rstrip() + "\n" + block, encoding="utf-8")
PY

echo "DOS desktop MCP and dos-spaced are active."
REMOTE
