# iPad mini 2 Arch Linux ARM Installer v1.0.0

Автоматический установщик **Arch Linux ARM** на **iPad mini 2 Wi-Fi (iPad4,4 / j85ap, Apple A7 s5l8960x)**.

> **ВНИМАНИЕ:** установщик полностью стирает eMMC iPad (GPT, rootfs, `/boot`, все данные). Сделайте резервную копию до запуска. Откат без бэкапа невозможен.

## Что внутри

- **Arch Linux ARM (aarch64)**, ядро `Image.gz` + `s5l8960x-j85.dtb`.
- **LXQt + Openbox + Onboard** (экранная клавиатура), автоповорот, яркость/громкость.
- **Сеть:** Wi-Fi BCM43241 + USB gadget NCM/RNDIS (`172.16.42.1/24` на iPad, `172.16.42.2/24` на ПК), SSH.
- **Firefox** с чистым профилем и локальным uBlock Origin, настройками под 1 ГБ RAM.
- **Звук, камеры, GPU PowerVR, Bluetooth**, `earlyoom`, `zram`, `/swapfile` 2 ГиБ.
- **Первый старт без ручной настройки:** установщик генерирует новый уникальный `/etc/machine-id` и симлинк `/var/lib/dbus/machine-id`, поэтому `systemd-firstboot` не блокирует загрузку до SSH и рабочего стола.
- Логин: `root` / `1234`, `user` / `1234` (смените после первого входа).

## Установка

Полная инструкция — в `README.md` (раздел «Установка по шагам»). Кратко:

```bash
# 1. Скачайте этот релизный архив и контрольную сумму, распакуйте
curl -fLO https://github.com/FleiFlad/ipad-mini2-archlinux-installer/releases/download/v1.0.0/ipad-mini2-archlinux-installer-v1.0.0.tar.gz
curl -fLO https://github.com/FleiFlad/ipad-mini2-archlinux-installer/releases/download/v1.0.0/ipad-mini2-archlinux-installer-v1.0.0.tar.gz.sha256
sha256sum -c ipad-mini2-archlinux-installer-v1.0.0.tar.gz.sha256
mkdir -p ipad-mini2-archlinux-installer && tar -xzf ipad-mini2-archlinux-installer-v1.0.0.tar.gz --strip-components=1 -C ipad-mini2-archlinux-installer
cd ipad-mini2-archlinux-installer

# 2. Скачайте release assets в payload/ (через gh или вручную со страницы релиза)
mkdir -p payload
gh release download v1.0.0 -R FleiFlad/ipad-mini2-archlinux-installer -D payload \
  -p rootfs.tar.gz -p boot.tar.gz -p overlay.tar.gz -p e2fs-bundle.tar.gz \
  -p newgpt-head.bin -p newgpt-tail.bin -p SHA256SUMS

# 3. Проверьте и запустите
(cd payload && sha256sum -c SHA256SUMS)
(cd initramfs && sha256sum -c installer-initramfs.cpio.gz.sha256)
./install.sh --dry-run
./install.sh          # стирает iPad; подтверждение ERASE

# 4. После установки — снова DFU и загрузка
./scripts/boot_arch.sh
```

Требования к ПК: Linux x86_64, glibc ≥ 2.38, `python3`, `curl`/`wget`, `usbutils`, runtime-библиотеки из `README.md` (Arch:
`sudo pacman -S --needed libusb libplist libimobiledevice-glue readline ncurses openssl systemd-libs`).

## Release assets

| Asset | Назначение |
|---|---|
| `ipad-mini2-archlinux-installer-v1.0.0.tar.gz` (+ `.sha256`) | скрипты, ядро, initramfs установщика, инструменты, документация |
| `rootfs.tar.gz` | санитизированный Arch Linux ARM rootfs (~997 МиБ) |
| `boot.tar.gz` | `Image.gz`, `.dtb`, `initramfs-pmos.cpio.gz`, `initramfs-arch.cpio.gz` |
| `overlay.tar.gz` | чистый Firefox-профиль и `usb0.nmconnection` |
| `e2fs-bundle.tar.gz` | musl `mke2fs` для installer initramfs |
| `newgpt-head.bin`, `newgpt-tail.bin` | GPT (16 МиБ + 16 МиБ) |
| `SHA256SUMS` | контрольные суммы payload |

Apple-прошивка (iBSS/iBEC/DeviceTree/im4m/trustcache) **не входит** в релиз: `scripts/fetch-firmware.sh` скачивает и расшифровывает её на вашем ПК при установке.

## checkm8 с автоподбором таймингов

`scripts/checkm8.sh` перебирает профили таймингов `gaster-worker` (начиная с проверенного `proven-5-0-5`), подтверждает успех по `PWND:[gaster]`, сохраняет победивший профиль в `~/.config/ipad-mini2-installer/timing.env` и останавливается при `rc=4`/`rc=3`. Подробности и таблица профилей — в `README.md`.

## Проверка

- Синтаксис всех скриптов (`bash -n`), `initramfs/install_init.sh` проверен под aarch64 busybox в QEMU.
- `tests/checkm8-mock.sh`: failover профилей, повторное использование сохранённого профиля, остановка на `rc=4`, `--list-profiles`, `--dry-run`.
- Dry-run `install.sh`, `boot_m1n1.sh`, `boot_arch.sh`; проверка `payload/SHA256SUMS` и SHA256 initramfs.
- `fetch-firmware.sh`: скачивание pinned `ipsw` v3.1.763, извлечение и расшифровка компонентов Apple 14G60, сборка `firmware/cache/*.img4`.
- **Проверено на реальном iPad mini 2 Wi-Fi (iPad4,4 / 32 ГБ):** чистая установка с нуля (`gpt → mkfs → rootfs → boot → overlay → swap → verify → done`), первая загрузка через `scripts/boot_arch.sh`, работа SSH, LXQt + Openbox, Onboard, Wi-Fi, звука, камер, GPU PowerVR, Firefox, автоповорота, Bluetooth, zram/swap и оптимизаций сервисов. Подробности — в `README.md`, раздел «Проверка и статус».

## Лицензии

Скрипты установщика — MIT (`LICENSE`). Сторонние компоненты и их лицензии перечислены в `NOTICE.md`; тексты лицензий — в `licenses/`. Apple-прошивка и товарные знаки Apple не распространяются.
