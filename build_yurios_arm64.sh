#!/usr/bin/env bash
set -euo pipefail

# YuriOS ARM64 (aarch64) Image Builder (.img + .qcow2)
# Modes: --phone (default), --handheld, --tablet, --pc
# Flags: --clean (fresh scratch build), --sync-ui (fast /opt/yuriui + mode sync only)

IMG_NAME="yurios-arm64.img"
QCOW_NAME="yurios-arm64.qcow2"
IMG_SIZE_MB=6144
WORK_DIR="$(pwd)/yurios_build_arm64"
ROOTFS_DIR="$WORK_DIR/rootfs"
TARBALL="$WORK_DIR/ArchLinuxARM-aarch64-latest.tar.gz"
ALARM_URL="http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"
CLEAN_BUILD=0
SYNC_UI_ONLY=0
UI_MODE="phone"

for arg in "$@"; do
  case "$arg" in
    --clean) CLEAN_BUILD=1 ;;
    --sync-ui) SYNC_UI_ONLY=1 ;;
    --phone|--mobile) UI_MODE="phone" ;;
    --handheld|--xmb) UI_MODE="handheld" ;;
    --tablet) UI_MODE="tablet" ;;
    --pc|--desktop) UI_MODE="pc" ;;
    -h|--help)
      echo "Usage: sudo $0 [--phone|--handheld|--tablet|--pc] [--sync-ui] [--clean]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg"
      echo "Usage: sudo $0 [--phone|--handheld|--tablet|--pc] [--sync-ui] [--clean]"
      exit 1
      ;;
  esac
done

case "$UI_MODE" in
  phone)    YURI_FLAG="" ;;
  handheld) YURI_FLAG="--xmb" ;;
  tablet)   YURI_FLAG="--tablet" ;;
  pc)       YURI_FLAG="--pc" ;;
esac

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0 [--phone|--handheld|--tablet|--pc] [--sync-ui] [--clean]"
  exit 1
fi

for cmd in parted mkfs.fat mkfs.ext4 losetup bsdtar curl qemu-img arch-chroot git; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing dependency: $cmd"
    echo "Install on Arch: sudo pacman -S --needed arch-install-scripts qemu-user-static qemu-user-static-binfmt dosfstools e2fsprogs parted libarchive curl qemu-img git"
    exit 1
  fi
done

if [[ ! -f /usr/bin/qemu-aarch64-static ]]; then
  echo "Missing /usr/bin/qemu-aarch64-static. Install: sudo pacman -S --needed qemu-user-static qemu-user-static-binfmt"
  exit 1
fi

if [[ $SYNC_UI_ONLY -eq 1 && ! -f "$IMG_NAME" ]]; then
  echo "Cannot use --sync-ui: $IMG_NAME does not exist yet. Run a normal build first."
  exit 1
fi

SPLASH_IMG="$(ls -1 *.png *.jpg *.jpeg *.webp assets/*.png assets/*.jpg assets/*.jpeg assets/*.webp 2>/dev/null | head -n1 || true)"
mkdir -p "$WORK_DIR" "$ROOTFS_DIR"

REUSE_IMAGE=0
if [[ $CLEAN_BUILD -eq 0 && -f "$IMG_NAME" ]]; then
  REUSE_IMAGE=1
  echo "[1/7] Found existing $IMG_NAME (mode=$UI_MODE, sync_ui=$SYNC_UI_ONLY)"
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

# Fast --sync-ui path: update /opt/yuriui + mode + .xinitrc only
if [[ $SYNC_UI_ONLY -eq 1 ]]; then
  if [[ ! -d "$ROOTFS_DIR/etc" ]]; then
    echo "Rootfs in $IMG_NAME is empty; run without --sync-ui."
    exit 1
  fi
  echo "[*] Fast sync: updating /opt/yuriui & setting mode='$UI_MODE' ($YURI_FLAG)..."
  cp /usr/bin/qemu-aarch64-static "$ROOTFS_DIR/usr/bin/"
  printf "nameserver 1.1.1.1\nnameserver 8.8.8.8\n" > "$ROOTFS_DIR/etc/resolv.conf"
  echo "$UI_MODE" > "$ROOTFS_DIR/etc/yurios-mode"
  echo "$UI_MODE" > "$(pwd)/.yurios_last_mode"

  cat > "$ROOTFS_DIR/home/yuri/.xinitrc" <<XINIT
#!/bin/sh
export QT_QPA_PLATFORM=xcb
export QTWEBENGINE_DISABLE_SANDBOX=1
export YURIOS=1
export YURIOS_MODE="$UI_MODE"
xsetroot -cursor_name left_ptr &
openbox &
sleep 0.4
cd /opt/yuriui
while true; do
  python3 /opt/yuriui/main.py --yurios $YURI_FLAG || true
  sleep 1
done
XINIT
  chmod +x "$ROOTFS_DIR/home/yuri/.xinitrc"

  arch-chroot "$ROOTFS_DIR" /usr/bin/qemu-aarch64-static /bin/bash -c '
    set -e
    git config --global --add safe.directory /opt/yuriui || true
    if [[ -d /opt/yuriui/.git ]]; then
      git -c safe.directory=/opt/yuriui -C /opt/yuriui fetch origin --prune
      git -c safe.directory=/opt/yuriui -C /opt/yuriui reset --hard origin/master
      git -c safe.directory=/opt/yuriui -C /opt/yuriui clean -fd
    else
      rm -rf /opt/yuriui
      git clone https://github.com/Igor12joke/YuriUI-Repo.git /opt/yuriui
    fi
    chown -R yuri:yuri /opt/yuriui /home/yuri/.xinitrc
    grep -m1 "YURIUI_VERSION" /opt/yuriui/main.py || true
  '
  rm -f "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"
  sync
  umount -R "$ROOTFS_DIR"
  losetup -d "$LOOP_DEV"
  trap - EXIT
  echo "[*] Updating QCOW2 ($QCOW_NAME)..."
  rm -f "$QCOW_NAME"
  qemu-img convert -f raw -O qcow2 "$IMG_NAME" "$QCOW_NAME"
  chown "${SUDO_USER:-$USER}:${SUDO_USER:-$USER}" "$IMG_NAME" "$QCOW_NAME" "$(pwd)/.yurios_last_mode" 2>/dev/null || true
  echo "Fast sync complete! Mode: $UI_MODE. Run: ./run_yurios_qemu.sh"
  exit 0
fi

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
echo "$UI_MODE" > "$ROOTFS_DIR/etc/yurios-mode"
echo "$UI_MODE" > "$(pwd)/.yurios_last_mode"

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

echo "[5/7] Configuring YuriOS system, packages & YuriUI ($UI_MODE) inside ARM64 chroot..."
cat > "$ROOTFS_DIR/root/setup_yurios.sh" <<'CHROOT_EOF'
#!/usr/bin/env bash
set -euo pipefail

UI_MODE="$(cat /etc/yurios-mode 2>/dev/null || echo phone)"
case "$UI_MODE" in
  phone)    YURI_FLAG="" ;;
  handheld) YURI_FLAG="--xmb" ;;
  tablet)   YURI_FLAG="--tablet" ;;
  pc)       YURI_FLAG="--pc" ;;
  *)        YURI_FLAG="" ;;
esac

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
cat > /etc/yurios-release <<YREL
NAME="YuriOS"
ID=yurios
ARCH=aarch64
MODE=$UI_MODE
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

cat > /home/yuri/.xinitrc <<XINIT
#!/bin/sh
export QT_QPA_PLATFORM=xcb
export QTWEBENGINE_DISABLE_SANDBOX=1
export YURIOS=1
export YURIOS_MODE="$UI_MODE"
xsetroot -cursor_name left_ptr &
openbox &
sleep 0.4
cd /opt/yuriui
while true; do
  python3 /opt/yuriui/main.py --yurios $YURI_FLAG || true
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
chown "${SUDO_USER:-$USER}:${SUDO_USER:-$USER}" "$IMG_NAME" "$QCOW_NAME" "$(pwd)/.yurios_last_mode" 2>/dev/null || true

echo "Done! Mode: $UI_MODE. Test in QEMU with: ./run_yurios_qemu.sh"
