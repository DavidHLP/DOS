#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Provision a dedicated per-box GitHub SSH key and git identity on a remote DOS host.
set -euo pipefail

DOS_HOME="${DOS_HOME:-$HOME/.config/dos}"
HOST="${1:-}"
GIT_NAME="${2:-$(git config --global --get user.name || true)}"
GIT_EMAIL="${3:-$(git config --global --get user.email || true)}"

if [ -z "$HOST" ]; then
  echo "Usage: stick/github.sh <ssh-host-or-dos-name> [git-name] [git-email]" >&2
  exit 2
fi
TARGET="$HOST"
if [ -r "$DOS_HOME/${HOST}.target" ] && [ "$(ssh -G "$HOST" 2>/dev/null | awk '/^hostname /{print $2}')" = "$HOST" ]; then
  TARGET=$(tr -d '\r\n' < "$DOS_HOME/${HOST}.target")
fi
command -v gh >/dev/null 2>&1 || { echo "gh CLI is required on the control workstation." >&2; exit 1; }

PUB=$(ssh -o ConnectTimeout=8 -o BatchMode=yes "$TARGET" '
set -euo pipefail
mkdir -p ~/.ssh && chmod 700 ~/.ssh
KEY="$HOME/.ssh/id_ed25519_github_dos"
if [ ! -f "$KEY" ]; then
  ssh-keygen -q -t ed25519 -N "" -C "dos-$(hostname)" -f "$KEY"
fi
if ! grep -q "Host github.com" ~/.ssh/config 2>/dev/null; then
  cat >> ~/.ssh/config <<EOF

Host github.com
  HostName ssh.github.com
  Port 443
  User git
  IdentityFile ~/.ssh/id_ed25519_github_dos
  IdentitiesOnly yes
EOF
  chmod 600 ~/.ssh/config
fi
cat "${KEY}.pub"
')

KEY_TITLE="dos-${HOST}-$(date +%Y%m%d)"
printf "%s\n" "$PUB" | gh ssh-key add - --title "$KEY_TITLE"

if [ -n "$GIT_NAME" ] && [ -n "$GIT_EMAIL" ]; then
  ssh -o ConnectTimeout=8 -o BatchMode=yes "$TARGET" \
    "git config --global user.name $(printf %q "$GIT_NAME") && git config --global user.email $(printf %q "$GIT_EMAIL")"
fi

echo "GitHub SSH key registered as '$KEY_TITLE' for $HOST."
