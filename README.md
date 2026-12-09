# YuriOS (ARM64 / aarch64)

**YuriOS** — лёгкая мобильно-десктопная ОС на базе **Arch Linux ARM (`aarch64`)**, которая загружается с кастомной заставкой **Plymouth** напрямую в полноэкранную оболочку **[YuriUI](https://github.com/Igor12joke/YuriUI-Repo)** поверх Xorg + Openbox.

## Возможности
- Прямая загрузка без меню GRUB (`timeout=0`, `quiet splash`).
- Кастомный **Plymouth** сплэш-скрин из любого `*.png` / `*.jpg` / `*.jpeg` / `*.webp` файла рядом со скриптом (или в `assets/`).
- Полноэкранный режим **YuriUI** (`/etc/yurios-release`, `YURIOS=1`, `--yurios`).
- Автологин на `tty1` под пользователем `yuri` (пароль `yuri`, `root` тоже `yuri`) с автозапуском Xorg + Openbox + видимым курсором (`xsetroot -cursor_name left_ptr`).
- Поддержка 3D-ускорения **virgl** в QEMU (`virtio-gpu-gl-pci` + `gtk,gl=on`) с автооткатом на `virtio-gpu-pci`.
- Сеть через `NetworkManager`, звук через `PipeWire`.

## Зависимости на хосте (Arch Linux x86_64)
```bash
sudo pacman -S --needed \
  arch-install-scripts qemu-user-static qemu-user-static-binfmt \
  qemu-system-aarch64 qemu-hw-display-virtio-gpu-gl virglrenderer \
  edk2-aarch64 dosfstools e2fsprogs parted libarchive curl qemu-img
```

## Сборка и запуск
1. Положи свою картинку заставки (`*.png` или `*.jpg`) в корень репозитория или в папку `assets/`.
2. Собери образ:
   ```bash
   chmod +x build_yurios_arm64.sh run_yurios_qemu.sh
   sudo ./build_yurios_arm64.sh
   ```
   Для полной пересборки rootfs с нуля:
   ```bash
   sudo ./build_yurios_arm64.sh --clean
   ```
3. Запусти в QEMU:
   ```bash
   ./run_yurios_qemu.sh
   ```
   *(Если нужно отключить GL-ускорение: `./run_yurios_qemu.sh yurios-arm64.qcow2 --nogl`.)*
