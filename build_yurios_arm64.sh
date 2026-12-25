#!/usr/bin/env bash
set -euo pipefail

# YuriOS ARM64 (aarch64) Image Builder — Arch Linux ARM (ALARM)
# Modes: --phone (default), --handheld, --tablet, --pc
# Flags: --clean (fresh scratch build), --sync-ui (fast /opt/yuriui + mode sync only)

IMG_NAME="yurios-arm64.img"
QCOW_NAME="yurios-arm64.qcow2"
IMG_SIZE_MB="${IMG_SIZE_MB:-6144}"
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
    exit 1
  fi
done

if [[ ! -f /usr/bin/qemu-aarch64-static ]]; then
  echo "Missing /usr/bin/qemu-aarch64-static."
  exit 1
fi

if [[ $SYNC_UI_ONLY -eq 1 && ! -f "$IMG_NAME" ]]; then
  echo "Cannot use --sync-ui: $IMG_NAME does not exist yet."
  exit 1
fi

SPLASH_IMG="$(ls -1 *.png *.jpg *.jpeg *.webp assets/*.png assets/*.jpg assets/*.jpeg assets/*.webp 2>/dev/null | head -n1 || true)"
mkdir -p "$WORK_DIR" "$ROOTFS_DIR"

REUSE_IMAGE=0
if [[ $CLEAN_BUILD -eq 0 && -f "$IMG_NAME" ]]; then
  REUSE_IMAGE=1
else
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

write_xinitrc() {
  local target="$1"
  local mode="$2"
  local flag="$3"
  cat > "$target" <<XINIT
#!/bin/sh
export QT_QPA_PLATFORM=xcb
export QT_XCB_GL_INTEGRATION=xcb_egl
export MESA_LOADER_DRIVER_OVERRIDE=msm
export GALLIUM_DRIVER=freedreno
export QTWEBENGINE_DISABLE_SANDBOX=1
export YURIOS=1
export YURIOS_MODE="$mode"
if [ -n "\$DISPLAY" ] && [ -z "\$WAYLAND_DISPLAY" ]; then
  if command -v unclutter >/dev/null 2>&1 && [ "$mode" != "pc" ]; then
    unclutter -idle 0 -root >/dev/null 2>&1 &
  elif command -v xsetroot >/dev/null 2>&1; then
    xsetroot -cursor_name left_ptr >/dev/null 2>&1 &
  fi
fi
if command -v openbox-session >/dev/null 2>&1; then
  openbox-session >> /tmp/yuriui-x11.log 2>&1 &
else
  openbox --sm-disable >> /tmp/yuriui-x11.log 2>&1 &
fi
sleep 0.5
cd /opt/yuriui
while true; do
  python3 /opt/yuriui/main.py --yurios $flag >> /tmp/yuriui-x11.log 2>&1 || true
  sleep 1
done
XINIT
  chmod +x "$target"
}

if [[ $SYNC_UI_ONLY -eq 1 ]]; then
  echo "$UI_MODE" > "$ROOTFS_DIR/etc/yurios-mode"
  write_xinitrc "$ROOTFS_DIR/home/yuri/.xinitrc" "$UI_MODE" "$YURI_FLAG"
  cp /usr/bin/qemu-aarch64-static "$ROOTFS_DIR/usr/bin/"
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
    chown -R yuri:yuri /opt/yuriui /home/yuri/.xinitrc 2>/dev/null || true
  '
  rm -f "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"
  sync
  umount -R "$ROOTFS_DIR"
  losetup -d "$LOOP_DEV"
  trap - EXIT
  rm -f "$QCOW_NAME"
  qemu-img convert -f raw -O qcow2 "$IMG_NAME" "$QCOW_NAME"
  chown "${SUDO_USER:-$USER}:${SUDO_USER:-$USER}" "$IMG_NAME" "$QCOW_NAME" 2>/dev/null || true
  exit 0
fi

if [[ ! -f "$ROOTFS_DIR/etc/pacman.conf" ]]; then
  if [[ -f "$TARBALL" ]] && ! gzip -t "$TARBALL" 2>/dev/null; then
    rm -f "$TARBALL"
  fi
  if [[ ! -f "$TARBALL" ]]; then
    curl -L --fail --retry 3 "$ALARM_URL" -o "$TARBALL.part"
    gzip -t "$TARBALL.part"
    mv "$TARBALL.part" "$TARBALL"
  fi
  bsdtar -xpf "$TARBALL" -C "$ROOTFS_DIR"
  sync
fi

cp /usr/bin/qemu-aarch64-static "$ROOTFS_DIR/usr/bin/"
printf "nameserver 1.1.1.1\nnameserver 8.8.8.8\n" > "$ROOTFS_DIR/etc/resolv.conf"
echo "$UI_MODE" > "$ROOTFS_DIR/etc/yurios-mode"
[[ -n "$SPLASH_IMG" ]] && cp "$SPLASH_IMG" "$ROOTFS_DIR/root/yurios_splash_src"

ROOT_UUID=$(blkid -s UUID -o value "${LOOP_DEV}p2")
BOOT_UUID=$(blkid -s UUID -o value "${LOOP_DEV}p1")
cat > "$ROOTFS_DIR/etc/fstab" <<FSTAB_EOF
UUID=$ROOT_UUID  /      ext4  defaults,noatime  0 1
UUID=$BOOT_UUID  /boot  vfat  defaults,umask=0077,nofail,x-systemd.device-timeout=5s  0 2
FSTAB_EOF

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
  sudo git nano curl wget networkmanager bluez bluez-utils rfkill wpa_supplicant polkit wireless-regdb \
  pipewire pipewire-pulse wireplumber \
  xorg-server xorg-xinit xorg-xsetroot unclutter openbox mesa ttf-dejavu \
  python python-pip python-pyqt6 qt6-svg qt6-multimedia python-pillow \
  grub efibootmgr plymouth

pacman -S --noconfirm --needed python-pyqt6-webengine python-pyqt6-multimedia adwaita-cursors || true

echo "yurios" > /etc/hostname
cat > /etc/yurios-release <<YREL
NAME="YuriOS"
ID=yurios
ARCH=aarch64
BASE=alarm
MODE=$UI_MODE
YREL

if ! id -u yuri >/dev/null 2>&1; then
  useradd -m -G wheel,video,audio,input -s /bin/bash yuri
fi
echo "yuri:yuri" | chpasswd
echo "root:yuri" | chpasswd
echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/99-yuri-nopasswd
chmod 440 /etc/sudoers.d/99-yuri-nopasswd

git config --global --add safe.directory /opt/yuriui || true
if [[ -d /opt/yuriui/.git ]]; then
  git -c safe.directory=/opt/yuriui -C /opt/yuriui fetch origin --prune
  git -c safe.directory=/opt/yuriui -C /opt/yuriui reset --hard origin/master
  git -c safe.directory=/opt/yuriui -C /opt/yuriui clean -fd
else
  rm -rf /opt/yuriui
  git clone https://github.com/Igor12joke/YuriUI-Repo.git /opt/yuriui
fi
chown -R yuri:yuri /opt/yuriui

mkdir -p /etc/systemd/journald.conf.d /var/log/journal
cat > /etc/systemd/journald.conf.d/99-persistent.conf <<'JCONF'
[Journal]
Storage=persistent
JCONF

for tty_unit in getty@tty1 getty@ttyGS0; do
  mkdir -p "/etc/systemd/system/${tty_unit}.service.d"
  cat > "/etc/systemd/system/${tty_unit}.service.d/autologin.conf" <<'AUTOLOG'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin yuri --noclear %I $TERM
AUTOLOG
done

cat > /etc/systemd/system/yuriui.service <<'YSVC'
[Unit]
Description=YuriOS Graphical Session (Xorg + Openbox + YuriUI)
After=systemd-user-sessions.service dbus-broker.service
Wants=dbus-broker.service

[Service]
Type=simple
User=yuri
Environment=HOME=/home/yuri
Environment=XDG_RUNTIME_DIR=/run/user/1000
Environment=QT_QPA_PLATFORM=xcb
Environment=QT_XCB_GL_INTEGRATION=xcb_egl
Environment=MESA_LOADER_DRIVER_OVERRIDE=msm
Environment=GALLIUM_DRIVER=freedreno
Environment=QTWEBENGINE_DISABLE_SANDBOX=1
Environment=YURIOS=1
WorkingDirectory=/opt/yuriui
ExecStartPre=/bin/mkdir -p /run/user/1000
ExecStartPre=/bin/chown yuri:yuri /run/user/1000
ExecStart=/usr/bin/startx /home/yuri/.xinitrc -- :0 vt1 -nolisten tcp
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
YSVC

systemctl enable NetworkManager bluetooth yuriui.service || true
rm -rf /var/cache/pacman/pkg/* /tmp/*
CHROOT_EOF
chmod +x "$ROOTFS_DIR/root/setup_yurios.sh"
arch-chroot "$ROOTFS_DIR" /usr/bin/qemu-aarch64-static /bin/bash /root/setup_yurios.sh

rm -f "$ROOTFS_DIR/root/setup_yurios.sh" "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"
sync
umount -R "$ROOTFS_DIR"
losetup -d "$LOOP_DEV"
trap - EXIT

rm -f "$QCOW_NAME"
qemu-img convert -f raw -O qcow2 "$IMG_NAME" "$QCOW_NAME"
chown "${SUDO_USER:-$USER}:${SUDO_USER:-$USER}" "$IMG_NAME" "$QCOW_NAME" 2>/dev/null || true
chmod 664 "$QCOW_NAME" 2>/dev/null || true
echo "Done: $IMG_NAME and $QCOW_NAME (Arch Linux ARM, mode=$UI_MODE)."
