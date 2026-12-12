#!/usr/bin/env bash
set -euo pipefail

ISO="${1:-}"
if [[ -z "$ISO" ]]; then
  ISO="$(ls -1t yurios-x86_64-*.iso 2>/dev/null | head -n1 || true)"
fi
if [[ -z "$ISO" || ! -f "$ISO" ]]; then
  echo "ISO not found! Build first with: sudo ./build_yurios_x86_64_iso.sh [--pc|--tablet]"
  exit 1
fi

GPU_ARGS=(-device virtio-gpu-pci,xres=1280,yres=720)
DISP_ARGS=()
if [[ "${2:-}" != "--nogl" ]] && qemu-system-x86_64 -device help 2>/dev/null | grep -q "virtio-gpu-gl-pci"; then
  if qemu-system-x86_64 -display help 2>/dev/null | grep -qw "sdl"; then
    GPU_ARGS=(-device virtio-gpu-gl-pci,xres=1280,yres=720)
    DISP_ARGS=(-display sdl,gl=on)
  else
    export GDK_BACKEND=x11
    GPU_ARGS=(-device virtio-gpu-gl-pci,xres=1280,yres=720)
    DISP_ARGS=(-display gtk,gl=on)
  fi
fi

KVM_ARG=()
if [[ -r /dev/kvm && -w /dev/kvm ]]; then
  KVM_ARG=(-enable-kvm -cpu host)
else
  KVM_ARG=(-cpu qemu64)
fi

exec qemu-system-x86_64 \
  "${KVM_ARG[@]}" \
  -m 2048 \
  -smp 4 \
  -cdrom "$ISO" \
  -boot d \
  "${GPU_ARGS[@]}" \
  "${DISP_ARGS[@]}" \
  -device qemu-xhci \
  -device usb-kbd \
  -device usb-tablet \
  -netdev user,id=net0 \
  -device virtio-net-pci,netdev=net0
