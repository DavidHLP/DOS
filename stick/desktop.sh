#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Register DOS desktop_mcp.py into Claude Code and Codex and activate dos-spaced on a remote host.
set -euo pipefail

DOS_HOME="${DOS_HOME:-$HOME/.config/dos}"
HOST="${1:-}"
if [ -z "$HOST" ]; then
  echo "Usage: stick/desktop.sh <ssh-host-or-dos-name>" >&2
  exit 2
fi
TARGET="$HOST"
if [ -r "$DOS_HOME/${HOST}.target" ] && ! ssh -G "$HOST" 2>/dev/null | grep -q "^hostname "; then
  TARGET=$(tr -d '\r\n' < "$DOS_HOME/${HOST}.target")
elif [ -r "$DOS_HOME/${HOST}.target" ] && [ "$(ssh -G "$HOST" 2>/dev/null | awk '/^hostname /{print $2}')" = "$HOST" ]; then
  TARGET=$(tr -d '\r\n' < "$DOS_HOME/${HOST}.target")
fi

ssh -o ConnectTimeout=8 -o BatchMode=yes "$TARGET" 'bash -euo pipefail' <<'REMOTE'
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

# 3. Register desktop MCP + BASH_ENV in Codex (~/.codex/config.toml)
mkdir -p ~/.codex
python3 - <<'PY'
from pathlib import Path
cfg = Path.home() / ".codex" / "config.toml"
text = cfg.read_text(encoding="utf-8") if cfg.exists() else ""
additions = []
if "[mcp_servers.desktop]" not in text:
    additions.append(
        '[mcp_servers.desktop]\n'
        'command = "/usr/bin/python3"\n'
        'args = ["/usr/local/lib/dos/desktop_mcp.py"]\n'
        'env = { DOS_AGENT = "codex" }\n'
    )
if "[shell_environment_policy]" not in text:
    additions.append(
        '[shell_environment_policy]\n'
        'set = { BASH_ENV = "/usr/local/lib/dos/agent-shell.sh", DOS_AGENT = "codex" }\n'
    )
if additions:
    cfg.write_text((text.rstrip() + "\n\n" + "\n".join(additions)).lstrip(), encoding="utf-8")
PY

echo "DOS desktop MCP and dos-spaced are active."
REMOTE
