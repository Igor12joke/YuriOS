#!/usr/bin/env bash
set -euo pipefail

DISK="${1:-yurios-arm64.qcow2}"
EFI_FW="/usr/share/edk2/aarch64/QEMU_EFI.fd"

if [[ ! -f "$DISK" ]]; then
  echo "Disk not found: $DISK"
  exit 1
fi
if [[ ! -f "$EFI_FW" ]]; then
  echo "QEMU ARM64 UEFI firmware not found: $EFI_FW"
  exit 1
fi

GPU_ARGS=(-device virtio-gpu-pci,xres=720,yres=1280)
DISP_ARGS=()
if [[ "${2:-}" != "--nogl" ]] && qemu-system-aarch64 -device help 2>/dev/null | grep -q "virtio-gpu-gl-pci"; then
  if qemu-system-aarch64 -display help 2>/dev/null | grep -qw "sdl"; then
    echo "[*] Enabling 3D virgl GPU acceleration (virtio-gpu-gl-pci + sdl,gl=on)"
    GPU_ARGS=(-device virtio-gpu-gl-pci,xres=720,yres=1280)
    DISP_ARGS=(-display sdl,gl=on)
  else
    echo "[*] Enabling 3D virgl GPU acceleration (virtio-gpu-gl-pci + gtk,gl=on via X11)"
    export GDK_BACKEND=x11
    GPU_ARGS=(-device virtio-gpu-gl-pci,xres=720,yres=1280)
    DISP_ARGS=(-display gtk,gl=on)
  fi
else
  echo "[!] virtio-gpu-gl-pci not available — falling back to software virtio-gpu-pci"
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
  -drive if=none,id=hd0,file="$DISK" \
  -device virtio-blk-pci,drive=hd0 \
  -serial mon:stdio \
  -netdev user,id=net0 \
  -device virtio-net-pci,netdev=net0
