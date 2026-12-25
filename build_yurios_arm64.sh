#!/usr/bin/env bash
set -euo pipefail

# YuriOS ARM64 Minimal Debian Image Builder (.img + .qcow2)
# Modes: --phone (default), --handheld, --tablet, --pc
# Flags: --clean (fresh scratch build), --sync-ui (fast /opt/yuriui + mode sync only)

IMG_NAME="yurios-debian-arm64.img"
QCOW_NAME="yurios-debian-arm64.qcow2"
IMG_SIZE_MB=6144
DEBIAN_SUITE="${DEBIAN_SUITE:-bookworm}"
DEBIAN_MIRROR="${DEBIAN_MIRROR:-http://deb.debian.org/debian}"
WORK_DIR="$(pwd)/yurios_build_debian_arm64"
ROOTFS_DIR="$WORK_DIR/rootfs"
CACHE_DIR="$WORK_DIR/cache"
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

for cmd in parted mkfs.fat mkfs.ext4 losetup qemu-img git chroot; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing dependency: $cmd"
    exit 1
  fi
done

if ! command -v mmdebstrap >/dev/null 2>&1 && ! command -v debootstrap >/dev/null 2>&1; then
  echo "Missing mmdebstrap or debootstrap on host."
  exit 1
fi

if [[ $SYNC_UI_ONLY -eq 1 && ! -f "$IMG_NAME" ]]; then
  echo "Cannot use --sync-ui: $IMG_NAME does not exist yet."
  exit 1
fi

mkdir -p "$WORK_DIR" "$ROOTFS_DIR" "$CACHE_DIR"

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
openbox &
sleep 0.4
cd /opt/yuriui
while true; do
  python3 /opt/yuriui/main.py --yurios $flag || true
  sleep 1
done
XINIT
  chmod +x "$target"
}

if [[ $SYNC_UI_ONLY -eq 1 ]]; then
  echo "$UI_MODE" > "$ROOTFS_DIR/etc/yurios-mode"
  write_xinitrc "$ROOTFS_DIR/home/yuri/.xinitrc" "$UI_MODE" "$YURI_FLAG"
  if [[ -d "$ROOTFS_DIR/opt/yuriui/.git" ]]; then
    git -C "$ROOTFS_DIR/opt/yuriui" fetch origin --prune || true
    git -C "$ROOTFS_DIR/opt/yuriui" reset --hard origin/master || true
  else
    rm -rf "$ROOTFS_DIR/opt/yuriui"
    git clone https://github.com/Igor12joke/YuriUI-Repo.git "$ROOTFS_DIR/opt/yuriui"
  fi
  chown -R 1000:1000 "$ROOTFS_DIR/opt/yuriui" "$ROOTFS_DIR/home/yuri/.xinitrc" 2>/dev/null || true
  sync
  umount -R "$ROOTFS_DIR"
  losetup -d "$LOOP_DEV"
  trap - EXIT
  rm -f "$QCOW_NAME"
  qemu-img convert -f raw -O qcow2 "$IMG_NAME" "$QCOW_NAME"
  echo "Synced Debian arm64 UI ($UI_MODE)."
  exit 0
fi

PKGS="systemd,systemd-sysv,dbus-broker,networkmanager,wpa-supplicant,rfkill,bluez,xserver-xorg-core,xserver-xorg-input-libinput,xinit,x11-xserver-utils,unclutter,openbox,mesa-utils,python3-pyqt6,python3-pyqt6.qtwebengine,python3-pil,sudo,git,ca-certificates,kmod,udev"

if [[ ! -f "$ROOTFS_DIR/etc/debian_version" ]]; then
  if command -v mmdebstrap >/dev/null 2>&1; then
    mmdebstrap --arch=arm64 --variant=minbase --include="$PKGS" "$DEBIAN_SUITE" "$ROOTFS_DIR" "$DEBIAN_MIRROR"
  else
    debootstrap --arch=arm64 --variant=minbase --include="$PKGS" "$DEBIAN_SUITE" "$ROOTFS_DIR" "$DEBIAN_MIRROR"
  fi
fi

echo "$UI_MODE" > "$ROOTFS_DIR/etc/yurios-mode"
echo "yurios" > "$ROOTFS_DIR/etc/hostname"
cat > "$ROOTFS_DIR/etc/yurios-release" <<YREL
NAME="YuriOS"
ID=yurios
ARCH=arm64
BASE=debian
MODE=$UI_MODE
YREL

ROOT_UUID=$(blkid -s UUID -o value "${LOOP_DEV}p2")
BOOT_UUID=$(blkid -s UUID -o value "${LOOP_DEV}p1")
cat > "$ROOTFS_DIR/etc/fstab" <<FSTAB_EOF
UUID=$ROOT_UUID  /      ext4  defaults,noatime  0 1
UUID=$BOOT_UUID  /boot  vfat  defaults,umask=0077  0 2
FSTAB_EOF

# Configfs USB CDC ACM gadget (acm.gs0) + agetty
cat > "$ROOTFS_DIR/usr/local/bin/yuriui-adbd.sh" <<'GADGET'
#!/usr/bin/env bash
set -euo pipefail
LOG="/run/yuriui-adbd.log"
mkdir -p /sys/kernel/config/usb_gadget/g1
cd /sys/kernel/config/usb_gadget/g1
echo 0x1d6b > idVendor
echo 0x0104 > idProduct
mkdir -p strings/0x409
echo "yurios001" > strings/0x409/serialnumber
echo "YuriOS" > strings/0x409/manufacturer
echo "YuriOS ACM Serial" > strings/0x409/product
mkdir -p configs/c.1/strings/0x409
echo "CDC ACM" > configs/c.1/strings/0x409/configuration
mkdir -p functions/acm.gs0
ln -sf functions/acm.gs0 configs/c.1/
UDC=$(ls /sys/class/udc | head -n1 || true)
if [[ -n "$UDC" ]]; then
  echo "$UDC" > UDC
  echo "$(date -Iseconds) bound acm.gs0 to $UDC" >> "$LOG"
fi
GADGET
chmod +x "$ROOTFS_DIR/usr/local/bin/yuriui-adbd.sh"

cat > "$ROOTFS_DIR/etc/systemd/system/yuriui-acm.service" <<'SVC'
[Unit]
Description=YuriOS USB CDC ACM Gadget
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/yuriui-adbd.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
SVC

# Autologin on tty1 and ttyGS0
for tty_unit in getty@tty1 getty@ttyGS0; do
  mkdir -p "$ROOTFS_DIR/etc/systemd/system/${tty_unit}.service.d"
  cat > "$ROOTFS_DIR/etc/systemd/system/${tty_unit}.service.d/autologin.conf" <<'AUTOLOG'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin yuri --noclear %I $TERM
AUTOLOG
done

mkdir -p "$ROOTFS_DIR/home/yuri"
write_xinitrc "$ROOTFS_DIR/home/yuri/.xinitrc" "$UI_MODE" "$YURI_FLAG"
cat > "$ROOTFS_DIR/home/yuri/.bash_profile" <<'BPROF'
if [[ -z "${DISPLAY:-}" ]] && [[ "$(tty)" == "/dev/tty1" ]]; then
  exec startx
fi
BPROF

if [[ -d "$ROOTFS_DIR/opt/yuriui/.git" ]]; then
  git -C "$ROOTFS_DIR/opt/yuriui" fetch origin --prune || true
  git -C "$ROOTFS_DIR/opt/yuriui" reset --hard origin/master || true
else
  rm -rf "$ROOTFS_DIR/opt/yuriui"
  git clone https://github.com/Igor12joke/YuriUI-Repo.git "$ROOTFS_DIR/opt/yuriui"
fi

chroot "$ROOTFS_DIR" /bin/bash -c '
  set -e
  if ! id -u yuri >/dev/null 2>&1; then
    useradd -m -G sudo,video,audio,input -s /bin/bash yuri
  fi
  echo "yuri:yuri" | chpasswd
  echo "root:yuri" | chpasswd
  echo "%sudo ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/99-yuri-nopasswd
  chmod 440 /etc/sudoers.d/99-yuri-nopasswd
  systemctl enable dbus-broker.service NetworkManager.service yuriui-acm.service getty@tty1.service getty@ttyGS0.service || true
  systemctl enable bluetooth.service 2>/dev/null || true
  chown -R yuri:yuri /opt/yuriui /home/yuri
'

sync
umount -R "$ROOTFS_DIR"
losetup -d "$LOOP_DEV"
trap - EXIT

rm -f "$QCOW_NAME"
qemu-img convert -f raw -O qcow2 "$IMG_NAME" "$QCOW_NAME"
echo "Done: $IMG_NAME and $QCOW_NAME (Debian $DEBIAN_SUITE arm64, mode=$UI_MODE)."