#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Unattended bare-metal Arch/Omarchy installer executed inside the DOS live ISO.
# Dedicated-only: unencrypted Btrfs subvolumes (@, @home, @tmp, @log, @pkg, @t3) + Limine + Snapper.
set -euo pipefail

PAYLOAD="/opt/dos/payload"
ROOT_OVERLAY="/opt/dos/root"
PROFILES="/opt/dos/profiles"

# shellcheck disable=SC1091
source "$PAYLOAD/settings.env"

log() { printf "\n[DOS-INSTALL] %s\n" "$*"; }

# 1. Discover internal disks (exclude USB, SD/MMC, loop, zram, optical)
mapfile -t DISKS < <(
  lsblk -dpno NAME,TYPE,TRAN,RM,SIZE -b | awk '$2=="disk" && $3!="usb" && $4=="0" && $5>=32212254720 {print $1}'
)

if [ "${#DISKS[@]}" -eq 0 ]; then
  log "ERROR: No internal disk >= 30 GiB found."
  exit 1
fi
if [ "${#DISKS[@]}" -gt 1 ]; then
  log "ERROR: Multiple internal disks detected (${DISKS[*]}). Disconnect other disks before unattended ERASE."
  exit 1
fi
DISK="${DISKS[0]}"

# Refuse to wipe a non-empty disk unless DOS_ERASE_DISK=yes
if blkid "$DISK"* >/dev/null 2>&1 && [ "${DOS_ERASE_DISK:-no}" != "yes" ]; then
  log "ERROR: $DISK contains existing partitions/filesystems and DOS_ERASE_DISK != yes. Refusing to erase."
  exit 1
fi

log "Installing DOS (${DOS_ROLE}) onto $DISK (hostname=${DOS_HOSTNAME}, user=${DOS_USER})..."

# 2. Partition GPT: 2 GiB EFI + remaining space unencrypted Btrfs
wipefs -af "$DISK"
sgdisk --zap-all "$DISK"
sgdisk -n 1:0:+2G -t 1:ef00 -c 1:EFI "$DISK"
sgdisk -n 2:0:0   -t 2:8300 -c 2:DOS_ROOT "$DISK"
partprobe "$DISK"
sleep 2

if [[ "$DISK" == *nvme* ]] || [[ "$DISK" == *mmcblk* ]]; then
  P1="${DISK}p1"; P2="${DISK}p2"
else
  P1="${DISK}1"; P2="${DISK}2"
fi

mkfs.fat -F32 -n DOSBOOT "$P1"
mkfs.btrfs -f -L DOSROOT "$P2"

# 3. Create Btrfs subvolumes (@, @home, @tmp, @log, @pkg, @t3)
mount "$P2" /mnt
for sv in @ @home @tmp @log @pkg @t3; do
  btrfs subvolume create "/mnt/$sv"
done
chmod 1777 /mnt/@tmp
umount /mnt

BOPTS="rw,noatime,compress=zstd:1,ssd,space_cache=v2"
mount -o "${BOPTS},subvol=@" "$P2" /mnt
mkdir -p /mnt/{boot,home,tmp,var/log,var/cache/pacman/pkg,var/lib/t3}
mount -o "${BOPTS},subvol=@home" "$P2" /mnt/home
mount -o "${BOPTS},subvol=@tmp"  "$P2" /mnt/tmp
mount -o "${BOPTS},subvol=@log"  "$P2" /mnt/var/log
mount -o "${BOPTS},subvol=@pkg"  "$P2" /mnt/var/cache/pacman/pkg
mount -o "${BOPTS},subvol=@t3"   "$P2" /mnt/var/lib/t3
mount "$P1" /mnt/boot
chmod 1777 /mnt/tmp

# 4. Base Arch/Omarchy package installation
log "Running pacstrap..."
pacstrap -K /mnt \
  base base-devel linux linux-headers linux-firmware \
  btrfs-progs limine snapper zram-generator \
  networkmanager openssh tailscale nftables chrony \
  sudo bash git github-cli ripgrep fd fzf jq sqlite ffmpeg imagemagick \
  python uv nodejs npm pnpm tmux htop \
  tigervnc openbox xdotool chromium curl wget unzip

# 5. Generate fstab
genfstab -U /mnt >> /mnt/etc/fstab

# 6. Copy full DOS rootfs overlay
log "Applying DOS rootfs overlay..."
cp -a "$ROOT_OVERLAY/." /mnt/
chmod 0440 /mnt/etc/sudoers.d/90-dos
chmod 0755 /mnt/usr/local/bin/* /mnt/usr/local/sbin/* /mnt/usr/local/lib/dos/release /mnt/usr/local/lib/dos/clock.py /mnt/usr/local/lib/dos/desktop_mcp.py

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

# 7. Configure chroot (locale, timezone, user, Limine bootloader, Snapper, services)
ROOT_UUID=$(blkid -s UUID -o value "$P2")
EXTRA_CMDLINE=""
[ "${DOS_DISABLE_NVIDIA:-0}" = "1" ] && EXTRA_CMDLINE=" module_blacklist=nouveau,nvidia,nvidia_drm,nvidia_modeset,nvidia_uvm,i2c_nvidia_gpu"

arch-chroot /mnt /bin/bash -euo pipefail <<CHROOT
ln -sf "/usr/share/zoneinfo/${DOS_TIMEZONE}" /etc/localtime
hwclock --systohc || true
echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
locale-gen
echo "LANG=en_US.UTF-8" > /etc/locale.conf
echo "${DOS_HOSTNAME}" > /etc/hostname

useradd -m -G wheel,video,render -s /usr/bin/bash "${DOS_USER}"
passwd -l "${DOS_USER}"
mkdir -p "/home/${DOS_USER}/.ssh" "/home/${DOS_USER}/.t3"
chmod 700 "/home/${DOS_USER}/.ssh"
chown -R "${DOS_USER}:${DOS_USER}" "/home/${DOS_USER}" "/var/lib/t3"
ln -sfn /var/lib/t3 "/home/${DOS_USER}/.t3/userdata"

# Install Limine UEFI bootloader
mkdir -p /boot/EFI/BOOT
cp /usr/share/limine/BOOTX64.EFI /boot/EFI/BOOT/BOOTX64.EFI
cat > /boot/limine.conf <<LIMINE
timeout: 3
/DOS (Omarchy/Arch)
  protocol: linux
  path: boot():/vmlinuz-linux
  cmdline: root=UUID=${ROOT_UUID} rootflags=subvol=@ rw rootfstype=btrfs quiet${EXTRA_CMDLINE}
  module_path: boot():/initramfs-linux.img
LIMINE

systemctl enable NetworkManager.service sshd.service tailscaled.service chronyd.service dos-firstboot.service
CHROOT

install -m 0600 "$PAYLOAD/authorized_keys" "/mnt/home/${DOS_USER}/.ssh/authorized_keys"
arch-chroot /mnt chown "${DOS_USER}:${DOS_USER}" "/home/${DOS_USER}/.ssh/authorized_keys"

log "Bare-metal installation complete. Syncing and rebooting in 5 seconds..."
sync
umount -R /mnt
sleep 5
reboot
