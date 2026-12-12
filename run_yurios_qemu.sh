#!/usr/bin/env bash
set -euo pipefail

DISK="yurios-arm64.qcow2"
EFI_FW="/usr/share/edk2/aarch64/QEMU_EFI.fd"
NO_GL=0
UI_MODE="$(cat .yurios_last_mode 2>/dev/null || echo phone)"
PAD_EVDEV=""

for arg in "$@"; do
  case "$arg" in
    --nogl) NO_GL=1 ;;
    --phone|--mobile) UI_MODE="phone" ;;
    --handheld|--xmb) UI_MODE="handheld" ;;
    --tablet) UI_MODE="tablet" ;;
    --pc|--desktop) UI_MODE="pc" ;;
    --pad=*) PAD_EVDEV="${arg#--pad=}" ;;
    -h|--help)
      echo "Usage: $0 [disk.qcow2] [--phone|--handheld|--tablet|--pc] [--nogl] [--pad=/dev/input/eventX]"
      exit 0
      ;;
    *)
      if [[ -f "$arg" ]]; then
        DISK="$arg"
      fi
      ;;
  esac
done

if [[ ! -f "$DISK" ]]; then
  echo "Disk not found: $DISK"
  exit 1
fi
if [[ ! -f "$EFI_FW" ]]; then
  echo "QEMU ARM64 UEFI firmware not found: $EFI_FW"
  exit 1
fi

if [[ "$UI_MODE" == "phone" ]]; then
  XRES=720
  YRES=1280
else
  XRES=1280
  YRES=720
fi
echo "[*] Mode: $UI_MODE -> ${XRES}x${YRES}"

GPU_ARGS=(-device "virtio-gpu-pci,xres=${XRES},yres=${YRES}")
DISP_ARGS=()
if [[ $NO_GL -eq 0 ]] && qemu-system-aarch64 -device help 2>/dev/null | grep -q "virtio-gpu-gl-pci"; then
  if qemu-system-aarch64 -display help 2>/dev/null | grep -qw "sdl"; then
    echo "[*] Enabling 3D virgl GPU acceleration (virtio-gpu-gl-pci + sdl,gl=on)"
    GPU_ARGS=(-device "virtio-gpu-gl-pci,xres=${XRES},yres=${YRES}")
    DISP_ARGS=(-display sdl,gl=on)
  else
    echo "[*] Enabling 3D virgl GPU acceleration (virtio-gpu-gl-pci + gtk,gl=on via X11)"
    export GDK_BACKEND=x11
    GPU_ARGS=(-device "virtio-gpu-gl-pci,xres=${XRES},yres=${YRES}")
    DISP_ARGS=(-display gtk,gl=on)
  fi
else
  echo "[!] virtio-gpu-gl-pci not available or --nogl set — using software virtio-gpu-pci"
fi

PAD_ARGS=()
if [[ -z "$PAD_EVDEV" ]]; then
  PAD_EVDEV="$(ls -1 /dev/input/by-id/*event-joystick* /dev/input/by-path/*event-joystick* 2>/dev/null | head -n1 || true)"
fi
if [[ -n "$PAD_EVDEV" && -r "$PAD_EVDEV" ]]; then
  echo "[*] Passing through gamepad to VM: $PAD_EVDEV"
  PAD_ARGS=(-device "virtio-input-host-pci,evdev=$PAD_EVDEV")
elif [[ -n "$PAD_EVDEV" ]]; then
  echo "[!] Gamepad found ($PAD_EVDEV) but not readable — run with sudo or add user to input group for passthrough."
fi

exec qemu-system-aarch64 \
  -M virt \
  -accel tcg,thread=multi \
  -cpu cortex-a72 \
  -m 2048 \
  -smp 4 \
  -bios "$EFI_FW" \
  "${GPU_ARGS[@]}" \
  "${DISP_ARGS[@]}" \
  -device qemu-xhci \
  -device usb-kbd \
  -device usb-tablet \
  "${PAD_ARGS[@]}" \
  -drive if=none,id=hd0,file="$DISK" \
  -device virtio-blk-pci,drive=hd0 \
  -serial mon:stdio \
  -netdev user,id=net0 \
  -device virtio-net-pci,netdev=net0
