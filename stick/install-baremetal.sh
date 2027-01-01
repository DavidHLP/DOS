#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Unattended bare-metal Arch/Omarchy-aligned installer executed inside the DOS live ISO.
# Dedicated-only: unencrypted Btrfs subvolumes (@, @home, @tmp, @log, @pkg, @t3) + Limine + Snapper.
set -euo pipefail

PAYLOAD="/opt/dos/payload"
ROOT_OVERLAY="/opt/dos/root"
PROFILES="/opt/dos/profiles"

# shellcheck disable=SC1091
source "$PAYLOAD/settings.env"

log() { printf "\n[DOS-INSTALL] %s\n" "$*"; }

# 1. Select target disk safely via `lsblk --json` (handles empty TRAN on virtio/NVMe, excludes USB/SD/live medium)
select_target_disk() {
  python3 - "$@" <<'PY'
import json, subprocess, sys

raw = subprocess.check_output(
    ["lsblk", "--json", "--bytes", "-o", "NAME,PATH,TYPE,TRAN,RM,RO,SIZE,MOUNTPOINTS,FSTYPE"],
    text=True,
)
data = json.loads(raw)
MIN_BYTES = 30 * 1024 * 1024 * 1024  # 30 GiB

def has_live_mount(dev: dict) -> bool:
    for mp in dev.get("mountpoints") or []:
        if mp and (mp.startswith("/run/archiso") or mp == "/"):
            return True
    for ch in dev.get("children") or []:
        if has_live_mount(ch):
            return True
    return False

def has_existing_data(dev: dict) -> bool:
    if dev.get("fstype"):
        return True
    if dev.get("children"):
        return True
    return False

candidates = []
for dev in data.get("blockdevices", []):
    if dev.get("type") != "disk":
        continue
    if dev.get("rm") in (True, 1, "1") or dev.get("ro") in (True, 1, "1"):
        continue
    tran = (dev.get("tran") or "").lower()
    if tran in ("usb", "mmc", "sd"):
        continue
    size = int(dev.get("size") or 0)
    if size < MIN_BYTES:
        continue
    if has_live_mount(dev):
        continue
    candidates.append((dev["path"], has_existing_data(dev)))

if len(candidates) == 0:
    print("ERROR: No eligible internal disk >= 30 GiB found.", file=sys.stderr)
    sys.exit(1)
if len(candidates) > 1:
    paths = ", ".join(p for p, _ in candidates)
    print(f"ERROR: Multiple internal disks detected ({paths}). Disconnect extra disks before unattended install.", file=sys.stderr)
    sys.exit(1)

path, occupied = candidates[0]
print(f"{path} {1 if occupied else 0}")
PY
}

# 2. Prevent USB boot-loop re-install: inspect target disk for existing DOS install marker (fail-closed!)
check_already_installed() {
  local disk="$1"
  local build_id="${DOS_BUILD_ID:-}"
  local tmp_mnt
  tmp_mnt=$(mktemp -d /run/dos-probe.XXXXXX)
  local part
  while IFS= read -r part; do
    [ -n "$part" ] || continue
    if ! mount -o ro "$part" "$tmp_mnt" 2>/dev/null; then
      rmdir "$tmp_mnt" 2>/dev/null || true
      log "ERROR: Failed to inspect existing vfat partition $part on $disk; refusing to proceed blindly."
      return 1
    fi
    if [ -e "$tmp_mnt/dos-installed-build-id" ]; then
      local existing
      if ! existing=$(tr -d '\r\n' < "$tmp_mnt/dos-installed-build-id"); then
        umount "$tmp_mnt" 2>/dev/null || true
        rmdir "$tmp_mnt" 2>/dev/null || true
        log "ERROR: Unreadable /boot/dos-installed-build-id on $part; refusing to erase."
        return 1
      fi
      umount "$tmp_mnt" 2>/dev/null || true
      rmdir "$tmp_mnt" 2>/dev/null || true
      if [ -n "$existing" ] && [ "$existing" = "$build_id" ]; then
        log "STOP: Target $disk already completed DOS install for build $build_id. Remove USB drive and reboot!"
        return 2
      fi
    else
      umount "$tmp_mnt" 2>/dev/null || true
    fi
  done < <(lsblk -lnpo PATH,FSTYPE "$disk" | awk '$2=="vfat" {print $1}')
  rmdir "$tmp_mnt" 2>/dev/null || true
  return 0
}

# 3. Pre-erase network, Wi-Fi, clock sync BEFORE TLS checks, and pacman mirror verification
preflight_network_and_clock() {
  if [ -n "${WIFI_SSID:-}" ] && [ -r "$PAYLOAD/wifi.pass" ]; then
    log "Configuring Wi-Fi ($WIFI_SSID) in live installer..."
    local wpass
    wpass=$(tr -d '\r\n' < "$PAYLOAD/wifi.pass")
    nmcli device wifi rescan 2>/dev/null || true
    sleep 3
    nmcli device wifi connect "$WIFI_SSID" password "$wpass" || {
      log "ERROR: Failed to connect to Wi-Fi '$WIFI_SSID' before install."
      exit 1
    }
  fi

  log "Waiting for basic network route & syncing clock BEFORE TLS checks..."
  local link_up=0
  for _ in $(seq 1 20); do
    if ip route show default 2>/dev/null | grep -q '^default'; then
      link_up=1
      break
    fi
    sleep 2
  done
  if [ "$link_up" -ne 1 ]; then
    log "ERROR: No default network route in live installer. Refusing to erase disk."
    exit 1
  fi

  # Sync skewed hardware clock FIRST (clock.py handles expired-cert fallback when BIOS clock is years off)
  if [ -x "$ROOT_OVERLAY/usr/local/lib/dos/clock.py" ]; then
    python3 "$ROOT_OVERLAY/usr/local/lib/dos/clock.py" || true
  fi

  log "Verifying HTTPS internet connectivity & package mirrors before disk erase..."
  local online=0
  for _ in $(seq 1 15); do
    if curl -fsS --max-time 5 -o /dev/null https://geo.mirror.pkgbuild.com || \
       curl -fsS --max-time 5 -o /dev/null https://pkgs.tailscale.com; then
      online=1
      break
    fi
    sleep 3
  done
  if [ "$online" -ne 1 ]; then
    log "ERROR: Live installer has no HTTPS internet access. Refusing to erase disk."
    exit 1
  fi

  pacman -Sy --noconfirm >/dev/null || {
    log "ERROR: pacman mirror sync failed before disk erase. Aborting safely."
    exit 1
  }
}

read -r DISK OCCUPIED < <(select_target_disk)
log "Selected internal disk: $DISK (occupied=$OCCUPIED)"

# Verify block device exists and is readable BEFORE trusting blkid exit code 2 (blkid returns 2 for missing/unreadable devs too!)
if [ ! -b "$DISK" ] || ! dd if="$DISK" of=/dev/null bs=512 count=1 status=none 2>/dev/null; then
  log "ERROR: Target block device $DISK is missing or unreadable. Aborting safely."
  exit 1
fi

set +e
blkid -p "$DISK" >/dev/null 2>&1
BLKID_RC=$?
set -e
if [ "$BLKID_RC" -ne 0 ] && [ "$BLKID_RC" -ne 2 ]; then
  log "ERROR: blkid probe error on $DISK (rc=$BLKID_RC). Aborting safely."
  exit 1
fi
if [ "$BLKID_RC" -eq 0 ]; then
  OCCUPIED=1
fi

# Prevent boot-loop re-erase (fail-closed on mount/read errors, safe exit 0 if already installed)
set +e
check_already_installed "$DISK"
ALREADY_RC=$?
set -e
if [ "$ALREADY_RC" -eq 2 ]; then
  log "Halting installer safely to avoid re-erasing installed DOS system. Remove USB and power-cycle."
  exit 0
elif [ "$ALREADY_RC" -ne 0 ]; then
  exit 1
fi

if [ "$OCCUPIED" -eq 1 ] && [ "${DOS_ERASE_DISK:-no}" != "yes" ]; then
  log "ERROR: $DISK contains existing partitions/filesystems and DOS_ERASE_DISK != yes. Refusing to erase."
  exit 1
fi

# Must verify network + clock + mirrors BEFORE touching disk partitions!
preflight_network_and_clock

log "Installing DOS (${DOS_ROLE}) onto $DISK (hostname=${DOS_HOSTNAME}, user=${DOS_USER})..."

# 4. Partition GPT: 2 GiB EFI + 40 GiB dedicated /var/lib/t3 (when disk >= 120 GiB) + remaining Btrfs
DISK_BYTES=$(lsblk -dbno SIZE "$DISK")
wipefs -af "$DISK"
sgdisk --zap-all "$DISK"
sgdisk -n 1:0:+2G -t 1:ef00 -c 1:EFI "$DISK"

SEPARATE_T3=0
if [ "$DISK_BYTES" -ge 128849018880 ]; then
  SEPARATE_T3=1
  sgdisk -n 2:0:+32G -t 2:8300 -c 2:DOS_T3 "$DISK"
  sgdisk -n 3:0:0    -t 3:8300 -c 3:DOS_ROOT "$DISK"
else
  sgdisk -n 2:0:0    -t 2:8300 -c 2:DOS_ROOT "$DISK"
fi
partprobe "$DISK"
sleep 2

if [[ "$DISK" == *nvme* ]] || [[ "$DISK" == *mmcblk* ]]; then
  PFX="${DISK}p"
else
  PFX="${DISK}"
fi

P_BOOT="${PFX}1"
if [ "$SEPARATE_T3" -eq 1 ]; then
  P_T3="${PFX}2"
  P_ROOT="${PFX}3"
else
  P_T3=""
  P_ROOT="${PFX}2"
fi

mkfs.fat -F32 -n DOSBOOT "$P_BOOT"
mkfs.btrfs -f -L DOSROOT "$P_ROOT"
[ "$SEPARATE_T3" -eq 1 ] && mkfs.ext4 -F -L DOST3 "$P_T3"

# 5. Create Btrfs subvolumes (@, @home, @tmp, @log, @pkg, @snapshots, and @t3 fallback)
mount "$P_ROOT" /mnt
for sv in @ @home @tmp @log @pkg @snapshots; do
  btrfs subvolume create "/mnt/$sv"
done
[ "$SEPARATE_T3" -eq 0 ] && btrfs subvolume create /mnt/@t3
chmod 1777 /mnt/@tmp
chmod 750 /mnt/@snapshots
umount /mnt

BOPTS="rw,noatime,compress=zstd:1,ssd,space_cache=v2"
mount -o "${BOPTS},subvol=@" "$P_ROOT" /mnt
mkdir -p /mnt/{boot,home,tmp,var/log,var/cache/pacman/pkg,var/lib/t3,.snapshots}
mount -o "${BOPTS},subvol=@home"      "$P_ROOT" /mnt/home
mount -o "${BOPTS},subvol=@tmp"       "$P_ROOT" /mnt/tmp
mount -o "${BOPTS},subvol=@log"       "$P_ROOT" /mnt/var/log
mount -o "${BOPTS},subvol=@pkg"       "$P_ROOT" /mnt/var/cache/pacman/pkg
mount -o "${BOPTS},subvol=@snapshots" "$P_ROOT" /mnt/.snapshots
if [ "$SEPARATE_T3" -eq 1 ]; then
  mount -o rw,noatime "$P_T3" /mnt/var/lib/t3
else
  mount -o "${BOPTS},subvol=@t3" "$P_ROOT" /mnt/var/lib/t3
fi
mount "$P_BOOT" /mnt/boot
chmod 1777 /mnt/tmp
chmod 750 /mnt/.snapshots

# 6. Base Arch/Omarchy-aligned package installation (includes avahi/nss-mdns for reliable .local LAN discovery)
log "Running pacstrap..."
pacstrap -K /mnt \
  base base-devel linux linux-headers linux-firmware \
  btrfs-progs limine snapper zram-generator \
  networkmanager avahi nss-mdns openssh tailscale nftables chrony \
  sudo bash git github-cli ripgrep fd fzf jq sqlite ffmpeg imagemagick \
  python uv nodejs npm pnpm tmux htop \
  tigervnc openbox xdotool chromium curl wget unzip

# 7. Generate fstab
genfstab -U /mnt >> /mnt/etc/fstab

# 8. Copy full DOS rootfs overlay
log "Applying DOS rootfs overlay..."
cp -a "$ROOT_OVERLAY/." /mnt/
chmod 0440 /mnt/etc/sudoers.d/90-dos
chmod 0755 /mnt/usr/local/bin/* /mnt/usr/local/sbin/* /mnt/usr/local/lib/dos/release /mnt/usr/local/lib/dos/clock.py /mnt/usr/local/lib/dos/desktop_mcp.py

# Persist Wi-Fi connection profile to target system when configured
if [ -n "${WIFI_SSID:-}" ] && [ -r "$PAYLOAD/wifi.pass" ]; then
  mkdir -p /mnt/etc/NetworkManager/system-connections
  wpass=$(tr -d '\r\n' < "$PAYLOAD/wifi.pass")
  cat > "/mnt/etc/NetworkManager/system-connections/dos-wifi.nmconnection" <<WIFI
[connection]
id=dos-wifi
type=wifi
autoconnect=true

[wifi]
mode=infrastructure
ssid=${WIFI_SSID}

[wifi-security]
key-mgmt=wpa-psk
psk=${wpass}

[ipv4]
method=auto

[ipv6]
method=auto
WIFI
  chmod 0600 "/mnt/etc/NetworkManager/system-connections/dos-wifi.nmconnection"
fi

# Role-specific t3code cgroup limits
mkdir -p /mnt/etc/skel/.config/systemd/user/t3code.service.d
if [ "$DOS_ROLE" = "service" ]; then
  cp -a "$PROFILES/role-service/t3code-limits.conf" /mnt/etc/skel/.config/systemd/user/t3code.service.d/10-limits.conf
else
  cp -a "$PROFILES/role-dev/t3code-limits.conf" /mnt/etc/skel/.config/systemd/user/t3code.service.d/10-limits.conf
fi

# Optional NVIDIA D3cold disable profile for thermal-constrained laptops
if [ "${DOS_DISABLE_NVIDIA:-0}" = "1" ]; then
  NV="$PROFILES/role-dev/nvidia-d3cold"
  install -m 0644 "$NV/99-disable-nvidia.conf" /mnt/etc/modprobe.d/99-disable-nvidia.conf
  mkdir -p /mnt/etc/mkinitcpio.conf.d
  install -m 0644 "$NV/zz-disable-nvidia.conf" /mnt/etc/mkinitcpio.conf.d/zz-disable-nvidia.conf
  install -m 0644 "$NV/80-disable-nvidia-dgpu.rules" /mnt/etc/udev/rules.d/80-disable-nvidia-dgpu.rules
fi

# Pre-seed SSH host key, secrets, and settings
install -m 0600 "$PAYLOAD/ssh_host_ed25519_key" /mnt/etc/ssh/ssh_host_ed25519_key
install -m 0644 "$PAYLOAD/ssh_host_ed25519_key.pub" /mnt/etc/ssh/ssh_host_ed25519_key.pub
install -m 0644 "$PAYLOAD/settings.env" /mnt/etc/dos/settings
if [ -r "$PAYLOAD/tailscale.authkey" ]; then
  mkdir -p /mnt/etc/dos/secrets
  chmod 700 /mnt/etc/dos/secrets
  install -m 0600 "$PAYLOAD/tailscale.authkey" /mnt/etc/dos/secrets/tailscale.authkey
fi

# Configure zram swap (min(RAM, 16G))
cat > /mnt/etc/systemd/zram-generator.conf <<'ZRAM'
[zram0]
zram-size = min(ram, 16384)
compression-algorithm = zstd
ZRAM

# 9. Configure chroot (locale, timezone, user, Snapper, Limine, mDNS, services)
ROOT_UUID=$(blkid -s UUID -o value "$P_ROOT")
EXTRA_CMDLINE=""
[ "${DOS_DISABLE_NVIDIA:-0}" = "1" ] && EXTRA_CMDLINE=" module_blacklist=nouveau,nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm,i2c_nvidia_gpu"

arch-chroot /mnt /bin/bash -euo pipefail <<CHROOT
ln -sf "/usr/share/zoneinfo/${DOS_TIMEZONE}" /etc/localtime
hwclock --systohc || true
echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
locale-gen
echo "LANG=en_US.UTF-8" > /etc/locale.conf
echo "${DOS_HOSTNAME}" > /etc/hostname

# Enable mDNS resolution in nsswitch.conf for reliable <hostname>.local discovery
sed -i 's/^hosts:.*/hosts: mymachines mdns_minimal [NOTFOUND=return] resolve [!UNAVAIL=return] files myhostname dns/' /etc/nsswitch.conf

useradd -m -G wheel,video,render -s /usr/bin/bash "${DOS_USER}"
passwd -l "${DOS_USER}"
mkdir -p "/home/${DOS_USER}/.ssh" "/home/${DOS_USER}/.t3"
chmod 700 "/home/${DOS_USER}/.ssh"
chown -R "${DOS_USER}:${DOS_USER}" "/home/${DOS_USER}" "/var/lib/t3"
ln -sfn /var/lib/t3 "/home/${DOS_USER}/.t3/userdata"

# Initialize Snapper root configuration for Btrfs rollback (retention limit 3)
mkdir -p /etc/snapper/configs
cat > /etc/snapper/configs/root <<SNAP
SUBVOLUME="/"
FSTYPE="btrfs"
ALLOW_GROUPS=""
SYNC_ACL="no"
BACKGROUND_COMPARISON="yes"
NUMBER_CLEANUP="yes"
NUMBER_MIN_AGE="0"
NUMBER_LIMIT="3"
NUMBER_LIMIT_IMPORTANT="3"
TIMELINE_CREATE="no"
SNAP
sed -i 's/^SNAPPER_CONFIGS=.*/SNAPPER_CONFIGS="root"/' /etc/conf.d/snapper 2>/dev/null || echo 'SNAPPER_CONFIGS="root"' > /etc/conf.d/snapper

# Rebuild initramfs cleanly with any drop-in hooks (e.g. zz-disable-nvidia.conf)
mkinitcpio -P

# Install Limine UEFI bootloader
mkdir -p /boot/EFI/BOOT
cp /usr/share/limine/BOOTX64.EFI /boot/EFI/BOOT/BOOTX64.EFI
cat > /boot/limine.conf <<LIMINE
timeout: 3
/DOS (Omarchy-Aligned Arch)
  protocol: linux
  path: boot():/vmlinuz-linux
  cmdline: root=UUID=${ROOT_UUID} rootflags=subvol=@ rw rootfstype=btrfs quiet${EXTRA_CMDLINE}
  module_path: boot():/initramfs-linux.img
LIMINE

systemctl enable NetworkManager.service avahi-daemon.service sshd.service tailscaled.service chronyd.service snapper-cleanup.timer dos-firstboot.service
CHROOT

install -m 0600 "$PAYLOAD/authorized_keys" "/mnt/home/${DOS_USER}/.ssh/authorized_keys"
arch-chroot /mnt chown "${DOS_USER}:${DOS_USER}" "/home/${DOS_USER}/.ssh/authorized_keys"

# Write anti-boot-loop marker to EFI partition so leaving USB inserted will NEVER re-erase this disk
printf "%s\n" "${DOS_BUILD_ID:-installed}" > /mnt/boot/dos-installed-build-id

log "Bare-metal installation complete. Remove USB drive after shutdown/reboot!"
sync
umount -R /mnt
sleep 5
reboot
