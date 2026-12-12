#!/usr/bin/env bash
set -euo pipefail

# YuriOS x86_64 Live ISO Builder (Archiso)
# Supported modes ONLY: --pc (default) or --tablet
# Flags: --clean (wipe archiso work directory before building)

UI_MODE="pc"
CLEAN_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --pc|--desktop) UI_MODE="pc" ;;
    --tablet) UI_MODE="tablet" ;;
    --clean) CLEAN_BUILD=1 ;;
    -h|--help)
      echo "Usage: sudo $0 [--pc|--tablet] [--clean]"
      exit 0
      ;;
    *)
      echo "Unsupported option for x86_64 ISO: $arg"
      echo "x86_64 builds support ONLY: --pc or --tablet"
      exit 1
      ;;
  esac
done

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0 [--pc|--tablet] [--clean]"
  exit 1
fi

for cmd in mkarchiso git curl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing dependency: $cmd"
    echo "Install on Arch: sudo pacman -S --needed archiso git curl"
    exit 1
  fi
done

PROFILE_BASE="/usr/share/archiso/configs/releng"
if [[ ! -d "$PROFILE_BASE" ]]; then
  echo "Archiso releng profile not found at $PROFILE_BASE. Install: sudo pacman -S --needed archiso"
  exit 1
fi

WORK_ROOT="$(pwd)/yurios_build_x86_64"
PROFILE_DIR="$WORK_ROOT/profile"
WORK_DIR="$WORK_ROOT/work"
OUT_DIR="$(pwd)"

if [[ $CLEAN_BUILD -eq 1 ]]; then
  rm -rf "$WORK_ROOT"
fi

rm -rf "$PROFILE_DIR"
mkdir -p "$WORK_ROOT"
cp -a "$PROFILE_BASE" "$PROFILE_DIR"

YURI_FLAG="--pc"
[[ "$UI_MODE" == "tablet" ]] && YURI_FLAG="--tablet"

echo "[1/4] Configuring x86_64 archiso profile (mode=$UI_MODE)..."
cat > "$PROFILE_DIR/profiledef.sh" <<PROF
#!/usr/bin/env bash
iso_name="yurios-x86_64-${UI_MODE}"
iso_label="YURIOS_${UI_MODE^^}"
iso_publisher="YuriOS <https://github.com/Igor12joke/YuriUI-Repo>"
iso_application="YuriOS Live (${UI_MODE})"
iso_version="\$(date +%Y.%m.%d)"
install_dir="yurios"
buildmodes=('iso')
bootmodes=('bios.syslinux.mbr' 'bios.syslinux.eltorito' 'uefi-ia32.grub.esp' 'uefi-x64.grub.esp' 'uefi-ia32.grub.eltorito' 'uefi-x64.grub.eltorito')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '12' '-b' '1M')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/etc/gshadow"]="0:0:400"
  ["/etc/sudoers.d/99-yuri-nopasswd"]="0:0:440"
  ["/home/yuri/.xinitrc"]="1000:1000:755"
)
PROF

cat >> "$PROFILE_DIR/packages.x86_64" <<'PKGS'
sudo
git
nano
curl
wget
networkmanager
pipewire
pipewire-pulse
xorg-server
xorg-xinit
xorg-xsetroot
openbox
mesa
ttf-dejavu
python
python-pip
python-pyqt6
qt6-svg
qt6-multimedia
python-pyqt6-webengine
python-pyqt6-multimedia
python-pillow
adwaita-cursors
plymouth
PKGS

echo "[2/4] Cloning latest YuriUI into airootfs/opt/yuriui..."
AIROOT="$PROFILE_DIR/airootfs"
mkdir -p "$AIROOT/opt" "$AIROOT/etc/systemd/system/getty@tty1.service.d" "$AIROOT/etc/sudoers.d" "$AIROOT/home/yuri/.config/openbox"
rm -rf "$AIROOT/opt/yuriui"
git clone --depth=1 https://github.com/Igor12joke/YuriUI-Repo.git "$AIROOT/opt/yuriui"

echo "yurios" > "$AIROOT/etc/hostname"
echo "$UI_MODE" > "$AIROOT/etc/yurios-mode"
cat > "$AIROOT/etc/os-release" <<OSREL
NAME="YuriOS"
PRETTY_NAME="YuriOS 1.0 x86_64 (${UI_MODE})"
ID=yurios
ID_LIKE=arch
BUILD_ID=rolling
HOME_URL="https://github.com/Igor12joke/YuriUI-Repo"
OSREL

# Ensure yuri user (UID 1000) exists in Live ISO
grep -q '^yuri:' "$AIROOT/etc/passwd" || echo "yuri:x:1000:1000:YuriOS User:/home/yuri:/bin/bash" >> "$AIROOT/etc/passwd"
grep -q '^yuri:' "$AIROOT/etc/group"  || echo "yuri:x:1000:" >> "$AIROOT/etc/group"
grep -q '^yuri:' "$AIROOT/etc/shadow" || echo "yuri:\$6\$rounds=4096\$yurios\$x:19000:0:99999:7:::" >> "$AIROOT/etc/shadow"
echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > "$AIROOT/etc/sudoers.d/99-yuri-nopasswd"
echo "yuri ALL=(ALL:ALL) NOPASSWD: ALL" >> "$AIROOT/etc/sudoers.d/99-yuri-nopasswd"

cat > "$AIROOT/etc/systemd/system/getty@tty1.service.d/autologin.conf" <<'AUTOLOG'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin yuri --noclear %I $TERM
AUTOLOG

mkdir -p "$AIROOT/etc/systemd/system/multi-user.target.wants"
ln -sf /usr/lib/systemd/system/NetworkManager.service "$AIROOT/etc/systemd/system/multi-user.target.wants/NetworkManager.service"

cat > "$AIROOT/home/yuri/.config/openbox/rc.xml" <<'OBXML'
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

cat > "$AIROOT/home/yuri/.xinitrc" <<XINIT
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
chmod +x "$AIROOT/home/yuri/.xinitrc"

cat > "$AIROOT/home/yuri/.bash_profile" <<'BPROF'
if [[ -z "${DISPLAY:-}" ]] && [[ "$(tty)" == "/dev/tty1" ]]; then
  exec startx
fi
BPROF

echo "[3/4] Building x86_64 Live ISO via mkarchiso..."
mkarchiso -v -w "$WORK_DIR" -o "$OUT_DIR" "$PROFILE_DIR"

LATEST_ISO="$(ls -1t "$OUT_DIR"/yurios-x86_64-"${UI_MODE}"-*.iso 2>/dev/null | head -n1 || true)"
if [[ -n "$LATEST_ISO" ]]; then
  chown "${SUDO_USER:-$USER}:${SUDO_USER:-$USER}" "$LATEST_ISO" 2>/dev/null || true
  echo "[4/4] Done! Built ISO: $LATEST_ISO"
  echo "Test in QEMU with: ./run_yurios_x86_64_qemu.sh \"$LATEST_ISO\""
fi
