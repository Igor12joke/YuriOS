# YuriOS (ARM64 / aarch64) — Руководство

**YuriOS** — лёгкая ОС на базе **Arch Linux ARM (`aarch64`)**, которая загружается с кастомной заставкой **Plymouth** напрямую в полноэкранную оболочку **[YuriUI](https://github.com/Igor12joke/YuriUI-Repo)** поверх Xorg + Openbox.

## Возможности
- Мгновенный запуск без меню GRUB (`timeout=0`, `quiet splash`).
- Кастомный **Plymouth** сплэш-скрин из любого `*.png` / `*.jpg` / `*.jpeg` / `*.webp` файла в корне или в `assets/`.
- Полноэкранный режим **YuriUI** (`/etc/yurios-release`, `YURIOS=1`, `--yurios`).
- Автологин на `tty1` под пользователем `yuri` (пароль `yuri`, для `root` тоже `yuri`), Openbox без рамок и видимый курсор (`xsetroot -cursor_name left_ptr`).
- 3D-ускорение **virgl** в QEMU (`virtio-gpu-gl-pci` + `gtk,gl=on`) с автоматическим откатом на `virtio-gpu-pci`, если GL недоступен.
- Сеть через `NetworkManager`, звук через `PipeWire`.

## Зависимости на хосте (Arch Linux x86_64)
```bash
sudo pacman -S --needed \
  arch-install-scripts qemu-user-static qemu-user-static-binfmt \
  qemu-system-aarch64 qemu-hw-display-virtio-gpu-gl virglrenderer \
  edk2-aarch64 dosfstools e2fsprogs parted libarchive curl qemu-img
```

## Сборка образа
1. Положи картинку для заставки (`*.png`, `*.jpg`, `*.jpeg` или `*.webp`) в корень репозитория или в папку `assets/`.
2. Запусти сборку:
   ```bash
   chmod +x build_yurios_arm64.sh run_yurios_qemu.sh
   sudo ./build_yurios_arm64.sh
   ```
   - Повторный запуск обновляет `/opt/yuriui`, конфиги и пересобирает `.qcow2` без повторной распаковки rootfs.
   - Для полной пересборки с нуля:
     ```bash
     sudo ./build_yurios_arm64.sh --clean
     ```

## Запуск в QEMU
```bash
./run_yurios_qemu.sh
```
Если нужно отключить 3D-ускорение:
```bash
./run_yurios_qemu.sh yurios-arm64.qcow2 --nogl
```

## Данные для входа
- Пользователь: `yuri` / пароль: `yuri` (`sudo` без пароля)
- `root` / пароль: `yuri`
