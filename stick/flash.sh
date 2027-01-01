#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Flash a DOS ISO onto a removable USB drive and verify SHA-256 byte-for-byte.
set -euo pipefail

ISO="${1:-}"
DEV="${2:-}"

if [ -z "$ISO" ] || [ ! -f "$ISO" ]; then
  echo "Usage: stick/flash.sh <path/to/dos.iso> [target-usb-device]" >&2
  exit 2
fi

echo "Removable USB block devices:"
lsblk -dpno NAME,SIZE,MODEL,TRAN,RM | awk '$4=="usb" || $5=="1"'

if [ -z "$DEV" ]; then
  printf "Enter target USB device (e.g. /dev/sdX): "
  read -r DEV
fi

[ -b "$DEV" ] || { echo "Not a block device: $DEV" >&2; exit 1; }
TRAN=$(lsblk -dno TRAN "$DEV" 2>/dev/null || true)
RM=$(lsblk -dno RM "$DEV" 2>/dev/null || true)
if [ "$TRAN" != "usb" ] && [ "$RM" != "1" ]; then
  echo "Refusing to flash non-removable device: $DEV (TRAN=$TRAN, RM=$RM)" >&2
  exit 1
fi

printf "THIS WILL ERASE %s. Type FLASH to continue: " "$DEV"
read -r CONFIRM
[ "$CONFIRM" = "FLASH" ] || { echo "Aborted."; exit 1; }

BYTES=$(stat -c%s "$ISO")
EXPECTED_SHA=$(sha256sum "$ISO" | awk '{print $1}')

sudo dd if="$ISO" of="$DEV" bs=4M status=progress conv=fsync
sync

echo "Verifying $BYTES bytes on $DEV..."
ACTUAL_SHA=$(sudo head -c "$BYTES" "$DEV" | sha256sum | awk '{print $1}')
if [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
  echo "ERROR: SHA-256 mismatch! expected=$EXPECTED_SHA actual=$ACTUAL_SHA" >&2
  exit 1
fi
echo "OK: Verified byte-for-byte ($ACTUAL_SHA)."
