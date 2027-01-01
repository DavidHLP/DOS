#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Build a customized unattended Omarchy/Arch bare-metal DOS installer ISO via mkarchiso.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CACHE_DIR="${DOS_ISO_OUT_DIR:-$SCRIPT_DIR/.cache}"
DOS_HOME="${DOS_HOME:-$HOME/.config/dos}"

[ -n "${DOS_CONFIG:-}" ] && [ -r "$DOS_CONFIG" ] && source "$DOS_CONFIG"

DOS_USER="${DOS_USER:-$(whoami)}"
DOS_HOSTNAME="${DOS_HOSTNAME:-dos}"
DOS_ROLE="${DOS_ROLE:-dev}"
DOS_TIMEZONE="${DOS_TIMEZONE:-Asia/Shanghai}"
DOS_ERASE_DISK="${DOS_ERASE_DISK:-no}"
DOS_DISABLE_NVIDIA="${DOS_DISABLE_NVIDIA:-0}"
DOS_POWER_PROFILE="${DOS_POWER_PROFILE:-power-saver}"
SSH_KEYS_FILE="${SSH_KEYS_FILE:-}"
GITHUB_USER="${GITHUB_USER:-}"
TS_AUTHKEY_FILE="${TS_AUTHKEY_FILE:-}"
WIFI_SSID="${WIFI_SSID:-}"
WIFI_PASS_FILE="${WIFI_PASS_FILE:-}"
DRY_RUN="${DRY_RUN:-0}"

if ! command -v mkarchiso >/dev/null 2>&1 && [ "$DRY_RUN" != "1" ]; then
  echo "mkarchiso is required (install via: sudo pacman -S archiso)" >&2
  exit 1
fi

VER=$(sed -n '1p' "$REPO_ROOT/VERSION")
COMMIT=$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo "local")
FULL_COMMIT=$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo "local")
BUILD_ID="${DOS_BUILD_ID:-$(date -u +"%Y%m%d-%H%M%S")}"
SAFE_HOST="${DOS_HOSTNAME//[^A-Za-z0-9_.-]/_}"
ISO_NAME="dos-${VER}-${SAFE_HOST}-${BUILD_ID}-${COMMIT}.iso"

mkdir -p "$CACHE_DIR" "$DOS_HOME"
chmod 700 "$DOS_HOME"

# Generate dedicated SSH host key for the target box so the control machine trusts it pre-boot
HOST_KEY="$DOS_HOME/${DOS_HOSTNAME}_ed25519_key"
if [ ! -f "$HOST_KEY" ] && [ "$DRY_RUN" != "1" ]; then
  ssh-keygen -q -t ed25519 -N "" -C "dos-${DOS_HOSTNAME}" -f "$HOST_KEY"
  chmod 600 "$HOST_KEY"
fi

# Collect authorized_keys
AUTH_KEYS_TMP=$(mktemp)
trap 'rm -f "$AUTH_KEYS_TMP"' EXIT
if [ -n "$SSH_KEYS_FILE" ] && [ -r "$SSH_KEYS_FILE" ]; then
  cat "$SSH_KEYS_FILE" > "$AUTH_KEYS_TMP"
elif [ -n "$GITHUB_USER" ]; then
  curl -fsSL "https://github.com/${GITHUB_USER}.keys" > "$AUTH_KEYS_TMP"
elif [ "$DRY_RUN" = "1" ]; then
  echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDRYRUNKEY dos-dry-run" > "$AUTH_KEYS_TMP"
else
  echo "Set SSH_KEYS_FILE or GITHUB_USER before building." >&2
  exit 1
fi

if [ "$DRY_RUN" = "1" ]; then
  printf "[stick/build] dry-run OK: iso=%s user=%s host=%s role=%s erase=%s disable_nvidia=%s build_id=%s\n" \
    "$CACHE_DIR/$ISO_NAME" "$DOS_USER" "$DOS_HOSTNAME" "$DOS_ROLE" "$DOS_ERASE_DISK" "$DOS_DISABLE_NVIDIA" "$BUILD_ID"
  exit 0
fi

WORK=$(mktemp -d "$CACHE_DIR/work.XXXXXX")
trap 'rm -f "$AUTH_KEYS_TMP"; sudo rm -rf "$WORK" 2>/dev/null || true' EXIT
PROFILE="$WORK/profile"
cp -a /usr/share/archiso/configs/releng "$PROFILE"

# Ensure live ISO includes tools needed for bare-metal Btrfs + Limine + Wi-Fi + JSON disk inspection
cat >> "$PROFILE/packages.x86_64" <<'PKGS'
btrfs-progs
dosfstools
gptfdisk
parted
limine
snapper
jq
curl
python
networkmanager
PKGS

AIROOT="$PROFILE/airootfs"
mkdir -p "$AIROOT/opt/dos/payload" "$AIROOT/etc/systemd/system/multi-user.target.wants"
cp -a "$SCRIPT_DIR/root" "$AIROOT/opt/dos/root"
cp -a "$REPO_ROOT/profiles" "$AIROOT/opt/dos/profiles"
cp -a "$REPO_ROOT/bin/dos-doctor" "$AIROOT/opt/dos/root/usr/local/bin/dos-doctor"
cp -a "$REPO_ROOT/VERSION" "$AIROOT/opt/dos/root/etc/dos/version"
printf "%s\n" "$FULL_COMMIT" > "$AIROOT/opt/dos/root/etc/dos/commit"
printf "%s\n" "$BUILD_ID" > "$AIROOT/opt/dos/root/etc/dos/build-id"

install -m 0755 "$SCRIPT_DIR/install-baremetal.sh" "$AIROOT/opt/dos/install-baremetal.sh"
install -m 0600 "$HOST_KEY" "$AIROOT/opt/dos/payload/ssh_host_ed25519_key"
install -m 0644 "${HOST_KEY}.pub" "$AIROOT/opt/dos/payload/ssh_host_ed25519_key.pub"
install -m 0644 "$AUTH_KEYS_TMP" "$AIROOT/opt/dos/payload/authorized_keys"

{
  printf 'DOS_USER=%q\n' "$DOS_USER"
  printf 'DOS_HOSTNAME=%q\n' "$DOS_HOSTNAME"
  printf 'DOS_ROLE=%q\n' "$DOS_ROLE"
  printf 'DOS_TIMEZONE=%q\n' "$DOS_TIMEZONE"
  printf 'DOS_ERASE_DISK=%q\n' "$DOS_ERASE_DISK"
  printf 'DOS_DISABLE_NVIDIA=%q\n' "$DOS_DISABLE_NVIDIA"
  printf 'DOS_POWER_PROFILE=%q\n' "$DOS_POWER_PROFILE"
  printf 'DOS_BUILD_ID=%q\n' "$BUILD_ID"
  printf 'WIFI_SSID=%q\n' "$WIFI_SSID"
} > "$AIROOT/opt/dos/payload/settings.env"

if [ -n "$TS_AUTHKEY_FILE" ] && [ -r "$TS_AUTHKEY_FILE" ]; then
  install -m 0600 "$TS_AUTHKEY_FILE" "$AIROOT/opt/dos/payload/tailscale.authkey"
fi
if [ -n "$WIFI_PASS_FILE" ] && [ -r "$WIFI_PASS_FILE" ]; then
  install -m 0600 "$WIFI_PASS_FILE" "$AIROOT/opt/dos/payload/wifi.pass"
fi

# CRITICAL (P0): archiso resets airootfs permissions to 0644 unless explicitly declared in profiledef.sh!
cat >> "$PROFILE/profiledef.sh" <<'PERMS'

# DOS explicit file_permissions for mkarchiso
file_permissions["/opt/dos/install-baremetal.sh"]="0:0:755"
file_permissions["/opt/dos/payload/ssh_host_ed25519_key"]="0:0:600"
file_permissions["/opt/dos/payload/authorized_keys"]="0:0:600"
file_permissions["/opt/dos/root/etc/sudoers.d/90-dos"]="0:0:440"
file_permissions["/opt/dos/root/usr/local/bin/dos"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/bin/dos-space"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/bin/dos-chromium"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/bin/dos-update-agents"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/bin/dos-doctor"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/lib/dos/desktop_mcp.py"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/lib/dos/clock.py"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/lib/dos/release"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/sbin/dos-firstboot"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/sbin/dos-kernel-check"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/sbin/net-watchdog"]="0:0:755"
file_permissions["/opt/dos/root/usr/local/sbin/dos-janitor"]="0:0:755"
PERMS

if [ -f "$AIROOT/opt/dos/payload/tailscale.authkey" ]; then
  echo 'file_permissions["/opt/dos/payload/tailscale.authkey"]="0:0:600"' >> "$PROFILE/profiledef.sh"
fi
if [ -f "$AIROOT/opt/dos/payload/wifi.pass" ]; then
  echo 'file_permissions["/opt/dos/payload/wifi.pass"]="0:0:600"' >> "$PROFILE/profiledef.sh"
fi

cat > "$AIROOT/etc/systemd/system/dos-installer.service" <<'UNIT'
[Unit]
Description=DOS Unattended Bare-Metal Installer
After=network-online.target NetworkManager.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/bash /opt/dos/install-baremetal.sh
StandardInput=tty
StandardOutput=journal+console
StandardError=journal+console
TTYPath=/dev/tty1

[Install]
WantedBy=multi-user.target
UNIT
ln -sf /etc/systemd/system/dos-installer.service \
  "$AIROOT/etc/systemd/system/multi-user.target.wants/dos-installer.service"
ln -sf /usr/lib/systemd/system/NetworkManager.service \
  "$AIROOT/etc/systemd/system/multi-user.target.wants/NetworkManager.service"

OUT_DIR="$WORK/out"
mkdir -p "$OUT_DIR"
sudo mkarchiso -v -w "$WORK/iso-work" -o "$OUT_DIR" "$PROFILE"
BUILT=$(find "$OUT_DIR" -maxdepth 1 -name '*.iso' | head -n 1)
mv "$BUILT" "$CACHE_DIR/$ISO_NAME"
printf "%s\n" "$CACHE_DIR/$ISO_NAME" > "$CACHE_DIR/latest-${SAFE_HOST}.path"

echo "Built ISO: $CACHE_DIR/$ISO_NAME"
echo "Host public key: ${HOST_KEY}.pub"
