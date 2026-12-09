# YuriOS (ARM64 / aarch64) — Guide

**YuriOS** is a lightweight **Arch Linux ARM (`aarch64`)** operating system image that boots with a custom **Plymouth** splash screen directly into fullscreen **[YuriUI](https://github.com/Igor12joke/YuriUI-Repo)** over Xorg + Openbox.

## Features
- Instant boot with hidden GRUB menu (`timeout=0`, `quiet splash`).
- Custom **Plymouth** boot splash from any `*.png` / `*.jpg` / `*.jpeg` / `*.webp` image in the repo root or `assets/`.
- Native fullscreen **YuriUI** mode (`/etc/yurios-release`, `YURIOS=1`, `--yurios`).
- Automatic login on `tty1` as `yuri` (password `yuri`, `root` password `yuri`), borderless Openbox, and visible Xorg cursor (`xsetroot -cursor_name left_ptr`).
- **virgl** 3D GPU acceleration in QEMU (`virtio-gpu-gl-pci` + `gtk,gl=on`) with automatic fallback to `virtio-gpu-pci`.
- Networking via `NetworkManager` and audio via `PipeWire`.

## Host Dependencies (Arch Linux x86_64)
```bash
sudo pacman -S --needed \
  arch-install-scripts qemu-user-static qemu-user-static-binfmt \
  qemu-system-aarch64 qemu-hw-display-virtio-gpu-gl virglrenderer \
  edk2-aarch64 dosfstools e2fsprogs parted libarchive curl qemu-img
```

## Building the Image
1. Place a splash image (`*.png`, `*.jpg`, `*.jpeg`, or `*.webp`) in the repository root or `assets/`.
2. Run the builder:
   ```bash
   chmod +x build_yurios_arm64.sh run_yurios_qemu.sh
   sudo ./build_yurios_arm64.sh
   ```
   - Subsequent runs reuse the unpacked rootfs, pull the latest `/opt/yuriui`, and regenerate `.qcow2`.
   - For a full clean rebuild from scratch:
     ```bash
     sudo ./build_yurios_arm64.sh --clean
     ```

## Running in QEMU
```bash
./run_yurios_qemu.sh
```
To disable 3D acceleration:
```bash
./run_yurios_qemu.sh yurios-arm64.qcow2 --nogl
```

## Default Credentials
- User: `yuri` / password: `yuri` (passwordless `sudo`)
- `root` / password: `yuri`
