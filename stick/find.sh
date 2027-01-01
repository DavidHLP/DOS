#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Discover a newly installed DOS host on Tailscale or LAN by matching its pre-generated SSH host key.
set -euo pipefail

DOS_HOME="${DOS_HOME:-$HOME/.config/dos}"
HOST_NAME="${1:-dos}"
PUB_KEY="$DOS_HOME/${HOST_NAME}_ed25519_key.pub"

if [ ! -r "$PUB_KEY" ]; then
  echo "Host public key not found: $PUB_KEY" >&2
  exit 1
fi
EXPECTED_KEY=$(awk '{print $1 " " $2}' "$PUB_KEY")

CANDIDATES=()
CANDIDATES+=("${HOST_NAME}.local")
if command -v tailscale >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  while IFS= read -r ip; do
    [ -n "$ip" ] && CANDIDATES+=("$ip")
  done < <(tailscale status --json 2>/dev/null | jq -r '.Peer[]? | .TailscaleIPs[0]? // empty')
fi

for addr in "${CANDIDATES[@]}"; do
  scanned=$(ssh-keyscan -T 2 -t ed25519 "$addr" 2>/dev/null | awk '{print $2 " " $3}' | head -n 1 || true)
  if [ "$scanned" = "$EXPECTED_KEY" ]; then
    echo "$addr"
    exit 0
  fi
done

echo "DOS host '$HOST_NAME' not found yet." >&2
exit 1
