#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Safely capture build-time secrets into $DOS_HOME/secrets/ (0600, never in repo).
set -euo pipefail

DOS_HOME="${DOS_HOME:-$HOME/.config/dos}"
SECRETS_DIR="$DOS_HOME/secrets"
mkdir -p "$SECRETS_DIR"
chmod 700 "$DOS_HOME" "$SECRETS_DIR"

NAME="${1:-}"
if [ -z "$NAME" ]; then
  echo "Usage: stick/secret.sh <wifi-pass|tailscale-authkey|frp-token>" >&2
  exit 2
fi

case "$NAME" in
  wifi-pass|tailscale-authkey|frp-token) ;;
  *) echo "Unsupported secret name: $NAME" >&2; exit 2 ;;
esac

OUT="$SECRETS_DIR/$NAME"
printf "Enter secret for %s (input hidden): " "$NAME"
IFS= read -r -s VAL
printf "\n"
[ -n "$VAL" ] || { echo "Aborted: empty secret." >&2; exit 1; }
umask 077
printf "%s\n" "$VAL" > "$OUT"
chmod 600 "$OUT"
echo "Saved to $OUT (mode 0600)."
