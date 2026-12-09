# YuriOS (ARM64 / aarch64) — Посібник

**YuriOS** — легка ОС на базі **Arch Linux ARM (`aarch64`)**, яка завантажується з кастомною заставкою **Plymouth** безпосередньо у повноекранну оболонку **[YuriUI](https://github.com/Igor12joke/YuriUI-Repo)** поверх Xorg + Openbox.

## Основні можливості
- Миттєве завантаження без меню GRUB (`timeout=0`, `quiet splash`).
- Кастомна заставка **Plymouth** з будь-якого `*.png` / `*.jpg` / `*.jpeg` / `*.webp` файлу в корені або в `assets/`.
- Повноекранний режим **YuriUI** (`/etc/yurios-release`, `YURIOS=1`, `--yurios`).
- Автологін на `tty1` під користувачем `yuri` (пароль `yuri`, для `root` також `yuri`), Openbox без рамок і видимий курсор (`xsetroot -cursor_name left_ptr`).
- 3D-прискорення **virgl** у QEMU (`virtio-gpu-gl-pci` + `gtk,gl=on`) з автоматичним переходом на `virtio-gpu-pci`, якщо GL недоступний.
- Мережа через `NetworkManager`, звук через `PipeWire`.

## Залежності на хості (Arch Linux x86_64)
```bash
sudo pacman -S --needed \
  arch-install-scripts qemu-user-static qemu-user-static-binfmt \
  qemu-system-aarch64 qemu-hw-display-virtio-gpu-gl virglrenderer \
  edk2-aarch64 dosfstools e2fsprogs parted libarchive curl qemu-img
```

## Збірка образу
1. Поклади зображення для заставки (`*.png`, `*.jpg`, `*.jpeg` або `*.webp`) у корінь репозиторію або в папку `assets/`.
2. Запусти збірку:
   ```bash
   chmod +x build_yurios_arm64.sh run_yurios_qemu.sh
   sudo ./build_yurios_arm64.sh
   ```
   - Повторний запуск оновлює `/opt/yuriui`, налаштування та перезбирає `.qcow2` без повторного розпакування rootfs.
   - Для повної перезбірки з нуля:
     ```bash
     sudo ./build_yurios_arm64.sh --clean
     ```

## Запуск у QEMU
```bash
./run_yurios_qemu.sh
```
Якщо потрібно вимкнути 3D-прискорення:
```bash
./run_yurios_qemu.sh yurios-arm64.qcow2 --nogl
```

## Дані для входу
- Користувач: `yuri` / пароль: `yuri` (`sudo` без пароля)
- `root` / пароль: `yuri`
