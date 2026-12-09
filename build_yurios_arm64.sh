#!/usr/bin/env bash
set -euo pipefail

# YuriOS ARM64 (aarch64) Image Builder for Arch Linux x86_64
# Supports fast incremental rebuilds if rootfs in yurios-arm64.img is already unpacked.
# Place any *.png file next to this script to use it as the Plymouth boot splash.
# Pass --clean to force a full scratch rebuild.

IMG_NAME="yurios-arm64.img"
QCOW_NAME="yurios-arm64.qcow2"
IMG_SIZE_MB=6144
WORK_DIR="$(pwd)/yurios_build_arm64"
ROOTFS_DIR="$WORK_DIR/rootfs"
TARBALL="$WORK_DIR/ArchLinuxARM-aarch64-latest.tar.gz"
ALARM_URL="http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"
CLEAN_BUILD=0

if [[ "${1:-}" == "--clean" ]]; then
  CLEAN_BUILD=1
fi

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0 [--clean]"
  exit 1
fi

for cmd in parted mkfs.fat mkfs.ext4 losetup bsdtar curl qemu-img arch-chroot; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing dependency: $cmd"
    echo "Install on Arch: sudo pacman -S --needed arch-install-scripts qemu-user-static qemu-user-static-binfmt dosfstools e2fsprogs parted libarchive curl qemu-img"
    exit 1
  fi
done

if [[ ! -f /usr/bin/qemu-aarch64-static ]]; then
  echo "Missing /usr/bin/qemu-aarch64-static. Install: sudo pacman -S --needed qemu-user-static qemu-user-static-binfmt"
  exit 1
fi

SPLASH_IMG="$(ls -1 *.png *.jpg *.jpeg *.webp assets/*.png assets/*.jpg assets/*.jpeg assets/*.webp 2>/dev/null | head -n1 || true)"
if [[ -n "$SPLASH_IMG" ]]; then
  echo "[*] Found splash image for Plymouth: $SPLASH_IMG"
else
  echo "[!] No *.png/*.jpg/*.jpeg/*.webp found in $(pwd) — Plymouth will use fallback text/default."
fi

mkdir -p "$WORK_DIR" "$ROOTFS_DIR"

REUSE_IMAGE=0
if [[ $CLEAN_BUILD -eq 0 && -f "$IMG_NAME" ]]; then
  REUSE_IMAGE=1
  echo "[1/7] Found existing $IMG_NAME — checking unpacked rootfs (use --clean for fresh build)..."
else
  if [[ -f "$TARBALL" ]] && ! gzip -t "$TARBALL" 2>/dev/null; then
    echo "[!] Cached $TARBALL is corrupted/truncated — removing and re-downloading..."
    rm -f "$TARBALL"
  fi
  if [[ ! -f "$TARBALL" ]]; then
    echo "[1/7] Downloading Arch Linux ARM aarch64 rootfs..."
    rm -f "$TARBALL.part"
    curl -L --fail --retry 3 "$ALARM_URL" -o "$TARBALL.part"
    gzip -t "$TARBALL.part"
    mv "$TARBALL.part" "$TARBALL"
  else
    echo "[1/7] Using cached $TARBALL"
  fi
  echo "[2/7] Creating ${IMG_SIZE_MB}MB GPT disk image ($IMG_NAME)..."
  rm -f "$IMG_NAME" "$QCOW_NAME"
  truncate -s "${IMG_SIZE_MB}M" "$IMG_NAME"
  parted -s "$IMG_NAME" mklabel gpt
  parted -s "$IMG_NAME" mkpart ESP fat32 1MiB 513MiB
  parted -s "$IMG_NAME" set 1 esp on
  parted -s "$IMG_NAME" mkpart root ext4 513MiB 100%
fi

LOOP_DEV=$(losetup --find --show --partscan "$IMG_NAME")
cleanup() {
  umount -R "$ROOTFS_DIR" 2>/dev/null || true
  losetup -d "$LOOP_DEV" 2>/dev/null || true
}
trap cleanup EXIT

if [[ $REUSE_IMAGE -eq 0 ]]; then
  mkfs.fat -F32 "${LOOP_DEV}p1"
  mkfs.ext4 -F -L YURIOS_ROOT "${LOOP_DEV}p2"
fi

mount "${LOOP_DEV}p2" "$ROOTFS_DIR"
mkdir -p "$ROOTFS_DIR/boot"
mount "${LOOP_DEV}p1" "$ROOTFS_DIR/boot"

if [[ -f "$ROOTFS_DIR/etc/pacman.conf" && -d "$ROOTFS_DIR/usr/bin" ]]; then
  echo "[3/7] Rootfs already unpacked — skipping tarball extraction!"
else
  if [[ -f "$TARBALL" ]] && ! gzip -t "$TARBALL" 2>/dev/null; then
    rm -f "$TARBALL"
  fi
  if [[ ! -f "$TARBALL" ]]; then
    echo "[3/7] Downloading Arch Linux ARM aarch64 rootfs..."
    rm -f "$TARBALL.part"
    curl -L --fail --retry 3 "$ALARM_URL" -o "$TARBALL.part"
    gzip -t "$TARBALL.part"
    mv "$TARBALL.part" "$TARBALL"
  fi
  echo "[3/7] Extracting Arch Linux ARM rootfs..."
  bsdtar -xpf "$TARBALL" -C "$ROOTFS_DIR"
  sync
fi

echo "[4/7] Preparing chroot + qemu-aarch64-static..."
cp /usr/bin/qemu-aarch64-static "$ROOTFS_DIR/usr/bin/"
printf "nameserver 1.1.1.1\nnameserver 8.8.8.8\n" > "$ROOTFS_DIR/etc/resolv.conf"

rm -f "$ROOTFS_DIR/root/yurios_splash_src" "$ROOTFS_DIR/root/yurios_splash.png"
if [[ -n "$SPLASH_IMG" ]]; then
  cp "$SPLASH_IMG" "$ROOTFS_DIR/root/yurios_splash_src"
fi

ROOT_UUID=$(blkid -s UUID -o value "${LOOP_DEV}p2")
BOOT_UUID=$(blkid -s UUID -o value "${LOOP_DEV}p1")

cat > "$ROOTFS_DIR/etc/fstab" <<FSTAB_EOF
UUID=$ROOT_UUID  /      ext4  defaults,noatime  0 1
UUID=$BOOT_UUID  /boot  vfat  defaults,umask=0077  0 2
FSTAB_EOF

echo "[5/7] Configuring YuriOS system, packages & YuriUI inside ARM64 chroot..."
cat > "$ROOTFS_DIR/root/setup_yurios.sh" <<'CHROOT_EOF'
#!/usr/bin/env bash
set -euo pipefail

chmod 1777 /tmp /var/tmp
sed -i 's/^#DisableSandbox/DisableSandbox/' /etc/pacman.conf
grep -q '^DisableSandbox' /etc/pacman.conf || sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf

if [[ ! -d /etc/pacman.d/gnupg/private-keys-v1.d ]]; then
  pacman-key --init
  pacman-key --populate archlinuxarm
fi
pacman -Syu --noconfirm

pacman -S --noconfirm --needed \
  sudo git nano curl wget networkmanager pipewire pipewire-pulse \
  xorg-server xorg-xinit xorg-xsetroot openbox mesa ttf-dejavu \
  python python-pip python-pyqt6 qt6-svg qt6-multimedia python-pillow \
  grub efibootmgr plymouth

pacman -S --noconfirm --needed python-pyqt6-webengine python-pyqt6-multimedia adwaita-cursors || true

echo "yurios" > /etc/hostname
cat > /etc/yurios-release <<'YREL'
NAME="YuriOS"
ID=yurios
ARCH=aarch64
YREL
cat > /etc/os-release <<'OSREL'
NAME="YuriOS"
PRETTY_NAME="YuriOS 1.0 (ARM64)"
ID=yurios
ID_LIKE=arch
BUILD_ID=rolling
HOME_URL="https://github.com/Igor12joke/YuriUI-Repo"
OSREL

if ! id -u yuri >/dev/null 2>&1; then
  useradd -m -G wheel,video,audio,input -s /bin/bash yuri
fi
echo "yuri:yuri" | chpasswd
echo "root:yuri" | chpasswd
echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/99-yuri-nopasswd
chmod 440 /etc/sudoers.d/99-yuri-nopasswd

echo "[*] Updating /opt/yuriui from GitHub..."
git config --global --add safe.directory /opt/yuriui || true
if [[ -d /opt/yuriui/.git ]]; then
  git -c safe.directory=/opt/yuriui -C /opt/yuriui fetch origin --prune
  git -c safe.directory=/opt/yuriui -C /opt/yuriui reset --hard origin/master
  git -c safe.directory=/opt/yuriui -C /opt/yuriui clean -fd
else
  rm -rf /opt/yuriui
  git clone https://github.com/Igor12joke/YuriUI-Repo.git /opt/yuriui
fi
echo "[*] YuriUI version in image: $(grep -m1 'YURIUI_VERSION' /opt/yuriui/main.py || echo unknown)"
chown -R yuri:yuri /opt/yuriui

mkdir -p /home/yuri/.config/openbox
cat > /home/yuri/.config/openbox/rc.xml <<'OBXML'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_config xmlns="http://openbox.org/3.4/rc">
  <applications>
    <application class="*">
      <decor>no</decor>
      <maximized>true</maximized>
    </application>
  </applications>
</openbox_config>
OBXML

cat > /home/yuri/.xinitrc <<'XINIT'
#!/bin/sh
export QT_QPA_PLATFORM=xcb
export QTWEBENGINE_DISABLE_SANDBOX=1
export YURIOS=1
xsetroot -cursor_name left_ptr &
openbox &
sleep 0.4
cd /opt/yuriui
while true; do
  python3 /opt/yuriui/main.py --yurios || true
  sleep 1
done
XINIT
chmod +x /home/yuri/.xinitrc

cat > /home/yuri/.bash_profile <<'BPROF'
if [[ -z "${DISPLAY:-}" ]] && [[ "$(tty)" == "/dev/tty1" ]]; then
  exec startx
fi
BPROF
chown -R yuri:yuri /home/yuri

mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf <<'AUTOLOG'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin yuri --noclear %I $TERM
AUTOLOG

systemctl enable NetworkManager

# Configure Plymouth custom splash if an image (*.png/*.jpg/*.jpeg/*.webp) was provided
if [[ -f /root/yurios_splash_src ]]; then
  mkdir -p /usr/share/plymouth/themes/yurios
  python3 -c 'from PIL import Image; Image.open("/root/yurios_splash_src").convert("RGBA").save("/usr/share/plymouth/themes/yurios/splash.png")'
  rm -f /root/yurios_splash_src
  cat > /usr/share/plymouth/themes/yurios/yurios.plymouth <<'PLYM'
[Plymouth Theme]
Name=YuriOS
Description=YuriOS Boot Splash
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/yurios
ScriptFile=/usr/share/plymouth/themes/yurios/yurios.script
PLYM

  cat > /usr/share/plymouth/themes/yurios/yurios.script <<'PLYSCR'
Window.SetBackgroundTopColor(0.02, 0.03, 0.05);
Window.SetBackgroundBottomColor(0.02, 0.03, 0.05);

logo.image = Image("splash.png");
logo.sprite = Sprite(logo.image);

fun refresh_callback() {
    screen_w = Window.GetWidth();
    screen_h = Window.GetHeight();
    img_w = logo.image.GetWidth();
    img_h = logo.image.GetHeight();
    if (img_w > 0 && img_h > 0) {
        scale_w = (screen_w * 0.72) / img_w;
        scale_h = (screen_h * 0.72) / img_h;
        scale = Math.Min(scale_w, scale_h);
        if (scale > 1.0) scale = 1.0;
        scaled = logo.image.Scale(img_w * scale, img_h * scale);
        logo.sprite.SetImage(scaled);
        logo.sprite.SetX((screen_w - scaled.GetWidth()) / 2);
        logo.sprite.SetY((screen_h - scaled.GetHeight()) / 2);
    }
}
refresh_callback();
Plymouth.SetRefreshFunction(refresh_callback);
PLYSCR

  plymouth-set-default-theme yurios
else
  plymouth-set-default-theme spinner || true
fi

cat > /etc/mkinitcpio.conf <<'MKCFG'
MODULES=(virtio virtio_pci virtio_blk virtio_scsi virtio_gpu ext4)
BINARIES=()
FILES=()
HOOKS=(base udev plymouth modconf block filesystems fsck)
COMPRESSION="gzip"
MKCFG

mkinitcpio -p linux-aarch64
ls -lh /boot/Image /boot/initramfs-linux.img

source /root/yurios_uuids.env
test -s /boot/Image || { echo "ERROR: /boot/Image missing!"; exit 1; }
test -s /boot/initramfs-linux.img || { echo "ERROR: /boot/initramfs-linux.img missing!"; exit 1; }

grub-install --target=arm64-efi --efi-directory=/boot --bootloader-id=YURIOS --removable --no-nvram
mkdir -p /boot/grub
cat > /boot/grub/grub.cfg <<GRUB_EOF
set timeout=0
set timeout_style=hidden
set default=0

menuentry "YuriOS 1.0 ARM64 (YuriUI)" {
    insmod gzio
    insmod part_gpt
    insmod fat
    insmod ext2
    search --no-floppy --fs-uuid --set=root $BOOT_UUID
    linux /Image root=UUID=$ROOT_UUID rw rootwait quiet splash loglevel=3 vt.global_cursor_default=0
    initrd /initramfs-linux.img
}
GRUB_EOF
rm -f /root/yurios_uuids.env
rm -rf /var/cache/pacman/pkg/* /var/log/journal/* /tmp/* /root/.cache
CHROOT_EOF
chmod +x "$ROOTFS_DIR/root/setup_yurios.sh"

cat > "$ROOTFS_DIR/root/yurios_uuids.env" <<UUID_EOF
ROOT_UUID="$ROOT_UUID"
BOOT_UUID="$BOOT_UUID"
UUID_EOF
arch-chroot "$ROOTFS_DIR" /usr/bin/qemu-aarch64-static /bin/bash /root/setup_yurios.sh

echo "[6/7] Cleaning up chroot..."
rm -f "$ROOTFS_DIR/root/setup_yurios.sh"
rm -f "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"
sync
fstrim -v "$ROOTFS_DIR" 2>/dev/null || true
umount -R "$ROOTFS_DIR"
losetup -d "$LOOP_DEV"
trap - EXIT

echo "[7/7] Converting to QCOW2 ($QCOW_NAME)..."
rm -f "$QCOW_NAME"
qemu-img convert -f raw -O qcow2 "$IMG_NAME" "$QCOW_NAME"
chown "${SUDO_USER:-$USER}:${SUDO_USER:-$USER}" "$IMG_NAME" "$QCOW_NAME" 2>/dev/null || true

echo "Done! Test in QEMU with: ./run_yurios_qemu.sh"
