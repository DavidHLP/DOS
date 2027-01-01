#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Automated QEMU/KVM bare-metal ISO installation acceptance test harness.
# Requirements: qemu-system-x86_64, OVMF, mkarchiso, 8 GiB free RAM, 45 GiB disk.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
VM_DIR="$SCRIPT_DIR/.cache/vm-test"
ISO_DIR="$VM_DIR/isos"
SSH_PORT="${DOS_VM_SSH_PORT:-22222}"
INSTALL_TIMEOUT="${DOS_VM_INSTALL_TIMEOUT:-1200}"

for dep in qemu-system-x86_64 qemu-img ssh-keygen timeout; do
  if ! command -v "$dep" >/dev/null 2>&1; then
    echo "Missing dependency: $dep" >&2
    exit 1
  fi
done

OVMF_CODE=""
for p in /usr/share/edk2/x64/OVMF_CODE.4m.fd /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd; do
  [ -r "$p" ] && { OVMF_CODE="$p"; break; }
done
[ -n "$OVMF_CODE" ] || { echo "OVMF UEFI firmware not found" >&2; exit 1; }

mkdir -p "$VM_DIR" "$ISO_DIR"
TEST_KEY="$VM_DIR/test_id_ed25519"
[ -f "$TEST_KEY" ] || ssh-keygen -q -t ed25519 -N "" -f "$TEST_KEY"

echo "=== [1/4] Building isolated test DOS ISO into $ISO_DIR ==="
DOS_ISO_OUT_DIR="$ISO_DIR" \
DOS_HOME="$VM_DIR/dos-home" \
DOS_USER="dosvm" \
DOS_HOSTNAME="dos-vm" \
DOS_ROLE="dev" \
DOS_ERASE_DISK="yes" \
SSH_KEYS_FILE="${TEST_KEY}.pub" \
  "$REPO_ROOT/stick/build.sh"

ISO=$(cat "$ISO_DIR/latest-dos-vm.path")
[ -f "$ISO" ] || { echo "Expected ISO not found: $ISO" >&2; exit 1; }
DISK="$VM_DIR/dos-vm.qcow2"
rm -f "$DISK"
qemu-img create -f qcow2 "$DISK" 40G

echo "=== [2/4] Booting bare-metal installer in QEMU/KVM (timeout=${INSTALL_TIMEOUT}s) ==="
timeout "$INSTALL_TIMEOUT" qemu-system-x86_64 \
  -enable-kvm -cpu host -smp 4 -m 8192 \
  -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
  -drive file="$DISK",format=qcow2,if=virtio \
  -cdrom "$ISO" -boot d \
  -netdev user,id=n0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22 \
  -device virtio-net-pci,netdev=n0 \
  -display none -serial file:"$VM_DIR/install-serial.log" \
  -no-reboot

echo "=== [3/4] Booting installed DOS disk and waiting for SSH + firstboot ==="
qemu-system-x86_64 \
  -enable-kvm -cpu host -smp 4 -m 8192 \
  -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" \
  -drive file="$DISK",format=qcow2,if=virtio \
  -netdev user,id=n0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22 \
  -device virtio-net-pci,netdev=n0 \
  -display none -serial file:"$VM_DIR/boot-serial.log" \
  -pidfile "$VM_DIR/qemu.pid" -daemonize

trap 'kill "$(cat "$VM_DIR/qemu.pid" 2>/dev/null)" 2>/dev/null || true' EXIT

SSH_OPTS=(-i "$TEST_KEY" -p "$SSH_PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o BatchMode=yes)
READY=0
for _ in $(seq 1 120); do
  if ssh "${SSH_OPTS[@]}" dosvm@127.0.0.1 'test -f /var/lib/dos/done' 2>/dev/null; then
    READY=1
    break
  fi
  sleep 5
done
[ "$READY" -eq 1 ] || { echo "Timed out waiting for VM firstboot" >&2; exit 1; }

echo "=== [4/4] Running acceptance checks inside installed DOS VM ==="
ssh "${SSH_OPTS[@]}" dosvm@127.0.0.1 '
set -euo pipefail
dos info
dos telemetry
dos space ping
sudo -n true
test "$(sysctl -n kernel.panic)" = "10"
findmnt -no FSTYPE /tmp | grep -qx btrfs
test -f /boot/dos-installed-build-id
dos doctor --smoke
'
echo "PASS: DOS bare-metal VM install acceptance test succeeded."
