#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Wait for a newly flashed DOS node to finish first-boot provisioning and print `ready: <addr>`.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOS_HOME="${DOS_HOME:-$HOME/.config/dos}"
HOST_NAME="${1:-dos}"
DOS_USER="${DOS_USER:-$(whoami)}"
TIMEOUT="${DOS_WAIT_TIMEOUT:-900}"

START=$(date +%s)
ADDR=""
echo "Waiting for DOS host '$HOST_NAME' to appear..."
while [ $(($(date +%s) - START)) -lt "$TIMEOUT" ]; do
  if ADDR=$("$SCRIPT_DIR/find.sh" "$HOST_NAME" 2>/dev/null); then
    echo "Discovered $HOST_NAME at $ADDR"
    break
  fi
  sleep 5
done
[ -n "$ADDR" ] || { echo "Timed out waiting for $HOST_NAME" >&2; exit 1; }

echo "Waiting for dos-firstboot completion on ${DOS_USER}@${ADDR}..."
while [ $(($(date +%s) - START)) -lt "$TIMEOUT" ]; do
  if ssh -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new "${DOS_USER}@${ADDR}" \
       'test -f /var/lib/dos/done' 2>/dev/null; then
    mkdir -p "$DOS_HOME"
    umask 077
    printf "%s@%s\n" "$DOS_USER" "$ADDR" > "$DOS_HOME/${HOST_NAME}.target"
    echo "ready: ${ADDR} (saved target to $DOS_HOME/${HOST_NAME}.target)"
    exit 0
  fi
  sleep 5
done

echo "Timed out waiting for /var/lib/dos/done on $ADDR" >&2
exit 1
