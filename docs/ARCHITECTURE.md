# Архитектура проекта

Документ объясняет, как устроен установщик и установленная система, где проходят границы компонентов и какие инварианты нельзя ломать.

## 1. Назначение и границы

Проект автоматизирует установку **Arch Linux ARM (aarch64)** на **iPad mini 2 Wi-Fi**:

- устройство: `iPad4,4` / board `j85ap`, Apple A7 `s5l8960x`, 32 ГБ eMMC, 1 ГБ RAM, экран 1536×2048;
- хост: **Linux x86_64** с USB-кабелем (сборка `tools/bin/*` — x86_64, glibc ≥ 2.38);
- установка полностью стирает eMMC и пишет GPT + два ext4-раздела + загрузочные файлы + rootfs + overlay + swapfile.

Проект **не** занимается:

- прошивкой Apple iOS и обходом блокировки активации;
- поддержкой других моделей iPad/A7 без отдельного DTB, GPT и проверки CPID;
- распространением Apple-прошивки: iBSS/iBEC/DeviceTree/IM4M/trustcache скачиваются скриптом `scripts/fetch-firmware.sh` на машине пользователя.

## 2. Общая схема загрузки

```text
ПК (Linux x86_64)                              iPad mini 2 (A7 / j85ap)
─────────────────                              ─────────────────────────
./install.sh
  │
  ├─ проверка зависимостей, payload/SHA256SUMS
  ├─ fetch-firmware.sh: ipsw v3.1.763, Apple 14G60 iBSS/iBEC/DT,
  │  HoolockLinux remote_boot IM4M/trustcache -> firmware/cache/*.img4
  │
  ├─ DFU (05ac:1227) ──────────────────────────► ожидание DFU
  ├─ checkm8.sh (gaster-worker, профили таймингов)
  │    └─ iBSS → iBEC → RestoreDeviceTree → RestoreTrustCache
  │       → RestoreKernelCache (m1n1-idevice + monitor-stub) → bootx
  │
  ├─ /dev/ttyACM0: m1n1 USB-прокси ◄───────────► m1n1 (EL1, USB proxy)
  ├─ m1n1/proxyclient/tools/linux.py: kboot
  │    Image.gz + s5l8960x-j85.dtb + installer-initramfs.cpio.gz
  │                                              │
  │                                              ├─ BusyBox initramfs
  │                                              ├─ configfs USB gadget NCM/RNDIS
  │                                              ├─ unudhcpd: 172.16.42.1 ↔ 172.16.42.2
  │                                              └─ /bin/sh /init (install_init.sh)
  │
  ├─ HTTP-сервер 172.16.42.2:8000 ◄────────────► wget payload/* + маркеры стадий
  │    /__stage__/<stage>                        │
  │                                              ├─ gpt: newgpt-head/tail.bin -> /dev/asp0n1
  │                                              ├─ mkfs: mke2fs p1 (pmos_boot) / p2 (pmos_root)
  │                                              ├─ rootfs: rootfs.tar.gz -> /mnt
  │                                              ├─ boot: boot.tar.gz -> /mnt/boot
  │                                              ├─ overlay: overlay.tar.gz -> /mnt
  │                                              ├─ machine-id: новый /etc/machine-id
  │                                              ├─ swap: 2 GiB /swapfile + mkswap
  │                                              ├─ verify: файлы, fstab, sshd, пароли, Firefox
  │                                              └─ poweroff
  │
  └─ scripts/boot_arch.sh (повторный DFU)
       └─ m1n1 → linux.py с kernel/initramfs-arch.cpio.gz
          → USB gadget сеть → SSH root@172.16.42.1
          → systemd graphical.target → Xorg → LXQt/Openbox
```

## 3. Карта репозитория

| Путь | Что внутри | Можно ли менять без пересборки payload |
|---|---|---|
| `install.sh` | Главный сценарий установки: проверки, fetch, DFU, HTTP-сервер, мониторинг стадий | да |
| `scripts/boot_m1n1.sh` | DFU → checkm8 → сборка IMG4 → отправка iBSS/iBEC/DT/TC/RKC → `bootx` | да |
| `scripts/checkm8.sh` | Обёртка над `gaster-worker`: таблица профилей таймингов, сохранение победившего профиля, проверка `PWND:[gaster]` | да |
| `scripts/fetch-firmware.sh` | Скачивание `ipsw` v3.1.763, извлечение Apple 14G60, расшифровка iBSS/iBEC, IM4M/trustcache, вызов `boot_m1n1.sh --prep` | да |
| `scripts/boot_arch.sh` | Загрузка уже установленной системы, USB-сеть, ожидание SSH, проверка сервисов | да |
| `scripts/build-payload.sh` | Сборка `payload/*` из рабочего дерева мейнтейнера (`../kernel`, `../work`) | — |
| `scripts/make-installer-initramfs.sh` | Сборка `initramfs/installer-initramfs.cpio.gz` и встраивание хешей payload | — |
| `scripts/package-release.sh` | Создание `dist/ipad-mini2-archlinux-installer-v1.0.0.tar.gz` + `.sha256` | — |
| `scripts/publish-github.sh` | Публикация GitHub Release и загрузка ассетов через `gh` | — |
| `initramfs/install_init.sh` | `/init` установщика: стадии установки, проверки, `machine-id` | требует пересборки initramfs |
| `initramfs/base/` | BusyBox (aarch64 musl), musl loader/libc, `extract.cpio.lzma`, `init_functions.sh` | — |
| `initramfs/installer-initramfs.cpio.gz` | Готовый installer initramfs (в git; ~3 МБ) | пересобирается скриптом |
| `kernel/` | `Image.gz`, `s5l8960x-j85.dtb`, `initramfs-arch.cpio.gz` (копия `initramfs-pmos.cpio.gz`) | да, но нужны исходники ядра/DTB |
| `payload/` | В git только `SHA256SUMS` и `README.md`; большие ассеты — в GitHub Releases | — |
| `m1n1/` | `build/m1n1-idevice.macho`, `build/monitor-stub.macho`, `proxyclient/` (включая `tools/linux.py`) | да |
| `tools/` | x86_64 бинарники `gaster`, `gaster-worker`, `irecovery`, `hBootPatcher`, Python-зависимости, `usb_reset_watch.py` | да |
| `system/` | Санитизированный справочный снимок конфигов/юнитов установленной системы (для разработки rootfs) | не влияет на payload автоматически |
| `docs/` | Архитектура, железо, тестирование, roadmap | да |
| `tests/` | `checkm8-mock.sh` — оффлайн-тесты логики checkm8 | да |
| `ci/github-actions-ci.yml` | Шаблон CI (лежит вне `.github/workflows/`, чтобы push не требовал scope `workflow`) | — |
| `licenses/`, `NOTICE.md`, `LICENSE` | Лицензии и происхождение компонентов | да |

## 4. Разделение git и GitHub Releases

В git намеренно **не попадают** большие/запрещённые файлы (см. `.gitignore`):

- `payload/rootfs.tar.gz` (~997 МиБ), `boot.tar.gz`, `overlay.tar.gz`, `e2fs-bundle.tar.gz`, `newgpt-*.bin`;
- `firmware/` (Apple-прошивка), `tools/bin/ipsw`, `logs/`, `dist/`.

Эти файлы лежат в GitHub Releases. `install.sh` и `publish-github.sh` проверяют SHA256 по `payload/SHA256SUMS`. `make-installer-initramfs.sh` встраивает хеши payload в `/payload-hashes.sh`, поэтому после изменения любого payload-ассета нужно пересобрать initramfs.

## 5. Подробности установки

### 5.1. Разметка eMMC

- Целевое устройство: `/dev/asp0n1`, проверяется точный размер **32 000 000 000 байт**.
- `payload/newgpt-head.bin` и `newgpt-tail.bin` (по 16 МиБ) записываются в начало и конец диска; это проверенная GPT-разметка:
  - `pmos_boot` — 512 МиБ, ext4, метка `pmos_boot`, `/dev/asp0n1p1`;
  - `pmos_root` — ~29.3 ГиБ, ext4, метка `pmos_root`, `/dev/asp0n1p2`.
- Не редактируйте GPT-образы вручную без проверки на реальном устройстве: ошибка в таблице разделов делает eMMC нечитаемым без восстановления из дампа.

### 5.2. Стадии `initramfs/install_init.sh`

Обмен с хостом идёт через HTTP `172.16.42.2:8000`:

- `/__stage__/<name>` — устройство сообщает о переходе на стадию;
- `/__failed__/<reason>` — сообщение об ошибке (хост видит в `logs/install-http.log`);
- `/__done__` — завершение (эндпоинта на сервере нет, 404 безвреден).

Стадии: `host-ready` → `waiting-host` → `gpt` → `mkfs` → `rootfs` → `boot` → `overlay` → `swap` → `verify` → `done`.

Важные моменты:

- `rootfs.tar.gz` скачивается потоково: `wget | tee >(sha256sum) | gzip -dc | tar`, затем сверяется SHA256.
- `overlay.tar.gz` накладывается поверх rootfs: чистый Firefox-профиль + `usb0.nmconnection` + `unmanaged-usb0.conf`.
- **Генерация `/etc/machine-id`**: в санитизированном rootfs нет `machine-id`, поэтому установщик создаёт новый 32-символьный hex из `/dev/urandom`, ставит права `0444` и симлинк `/var/lib/dbus/machine-id → ../../../etc/machine-id`. Без этого systemd считает загрузку первой, запускает `systemd-firstboot.service` на консоли и блокирует `sysinit.target`/`multi-user.target` — SSH и рабочий стол не поднимаются.
- `/swapfile` создаётся на устройстве (2 ГиБ) и прописывается в `fstab` с `pri=10`.
- `verify` проверяет наличие ключевых файлов (включая `etc/machine-id`), цели симлинков, `fstab`, `sshd_config`, `default.target → graphical.target`, профиль Firefox, хеши паролей `root`/`user`, корректность `machine-id` и D-Bus-симлинка.
- После `verify` установщик пишет `/var/log/ipad-installer.log`, размонтирует разделы, сообщает `done` и выключает iPad (`poweroff -f`).

### 5.3. HTTP-сервер и сеть установщика

- `install.sh` поднимает `python3 -m http.server` на `172.16.42.2:8000` (bind на USB-интерфейсе).
- В initramfs `usb0` настраивается через configfs gadget (NCM/RNDIS), `unudhcpd` раздаёт адреса; устройство получает `172.16.42.1/24`.
- `install.sh` определяет интерфейс по USB VID:PID `05ac:4142` (NCM) или `0525:a4a2` (RNDIS) и назначает `172.16.42.2/24`.
- `scripts/boot_arch.sh` после загрузки установленной системы дополнительно делает best-effort NAT `172.16.42.0/24` в интерфейс с default-маршрутом (через `iptables`, если доступно).

### 5.4. checkm8 и m1n1

- `checkm8.sh` использует `tools/bin/gaster-worker` и профили `usb_timeout_ms`, `abort_min`, `abort_max`, `abort_raise`.
- Первый профиль — проверенный `proven-5-0-5`. Победивший профиль сохраняется в `~/.config/ipad-mini2-installer/timing.env` (или `XDG_CONFIG_HOME/...`) и в следующий раз пробуется первым.
- Коды возврата: `0` — успех; `3` — устройство вышло из DFU; `4` — не удался PATCH (нужно заново перевести в DFU).
- `boot_m1n1.sh` патчит iBSS/iBEC через `hBootPatcher -airs`, упаковывает iBoot-компоненты и `m1n1-idevice.macho` + `monitor-stub.macho` (LZSS) через `ipsw img4 create` с `im4m`, затем отправляет через `irecovery` и вызывает `bootx`.
- m1n1 запускается в EL1 и поднимает USB-прокси CDC ACM (`/dev/ttyACM*`); `m1n1/proxyclient/tools/linux.py` загружает ядро и initramfs через `kboot`.
- `termios.error: (25, 'Inappropriate ioctl for device')` в конце `linux.py` — известный безвредный шум после передачи ядра; не признак сбоя.

## 6. Установленная система

### 6.1. Загрузка и systemd

- Ядро: `Image.gz` + `s5l8960x-j85.dtb`; cmdline: `console=tty0 console=ttySAC0,115200 earlycon loglevel=7 root=LABEL=pmos_root rw`.
- `/boot` — отдельный ext4 `pmos_boot`, монтируется через `fstab`.
- `default.target → graphical.target`.
- Автологин: `getty@tty1` запускает `agetty --autologin user`; `/home/user/.profile` запускает `startx` на tty1.
- `journald` намеренно настроен на `Storage=volatile`, `RuntimeMaxUse=12M`: журнал в `/run/log/journal`, не пишется на eMMC. После перезагрузки прошлые логи недоступны — для отладки включайте persistent journal или отладочный сервис.

### 6.2. Сеть

- `usb0`:
  - NetworkManager помечает `usb0` как unmanaged (`/etc/NetworkManager/conf.d/unmanaged-usb0.conf`);
  - `ipad-usb0-net.service` (`/usr/local/sbin/ipad-usb0-net.sh`) поднимает `usb0` и назначает `172.16.42.1/24`;
  - в overlay также поставляется `usb0.nmconnection` (совместимый профиль с `172.16.42.1/24`).
- Wi-Fi BCM43241 (HSIC):
  - `apple-a7-wifi.service` → `/usr/local/sbin/a7-wifi-up.sh`;
  - `modprobe apple_a7_wlan confirm_native=1 keep_active=1`, ожидание `session_active=Y`, `brcmfmac hsic_bind=1`, привязка USB `0a5c:bd1c`/`0a5c:bd21` к `brcmfmac`;
  - `wlan0` управляется NetworkManager; Wi-Fi-профили в payload не входят, подключение — через `nm-applet`/`nmcli`.
- `ipad-usb-keepalive.service` отключает autosuspend USB-устройств.

### 6.3. Графический стек и рабочий стол

- Xorg `modesetting` на `/dev/dri/card1`, `glamor`, `TearFree=true`, `PageFlip=false` (`20-modesetting.conf`; overlay кладёт этот конфиг поверх rootfs). `TearFree` устраняет разрывы изображения при повороте панели; `PageFlip` с ним несовместим и явно отключён.
- Экран повёрнут в ландшафт: `xrandr --rotate left` в `.xinitrc`; тачскрин калибруется `CalibrationMatrix` (`40-touchscreen.conf`).
- LXQt + Openbox (`~/.xinitrc` → `dbus-run-session` → `nm-applet`, `onboard-start.sh`, `startlxqt`).
- Масштаб интерфейса 1.5: `QT_SCALE_FACTOR=1.5`, `GDK_DPI_SCALE=1.5`, `XCURSOR_SIZE=48`; для Onboard масштаб сбрасывается, чтобы клавиатура 2048×420 не вылезала за экран.
- Onboard запускается через `onboard-start.sh` с `flock` (один экземпляр).
- Автоповорот: `ipad-autorotate.service` (от root) слушает `iio-sensor-proxy`/`monitor-sensor`, меняет `xrandr --rotate` и матрицу только у `iPad4,4 Touchscreen`; внешний указатель не трогается.
- Батарея в панели LXQt: плагин `customcommand` → `battery-status.sh` (`/sys/class/power_supply/battery`).
- Кнопки громкости → `volume-key.sh` (`wpctl`), Home → `camera-stop.sh` + `ToggleShowDesktop`.
- Камеры: `t8010_isp` даёт `/dev/video0` (задняя) и `/dev/video1` (передняя); `ipad-camera.sh` показывает поток через `mpv`, повторный запуск переключает камеру.
- Звук: карта `iPad mini Headset` (CS42L81), jack-детект `spi1.0-jack`; PipeWire/WirePlumber, автопереключение на наушники не настроено.
- GPU: PowerVR A7 через OrchardLinux Mesa (Vulkan/Zink → OpenGL 2.1/GLES 3.0); ядро может писать `Running on unsupported hardware; you may encounter bugs!` — это ожидаемо и не мешает выводу.

### 6.4. Память и оптимизации

- zram: `/dev/zram0` 1792 МиБ, zstd, swap priority 100 (`zram-generator.conf`);
- `/swapfile` 2 ГиБ, priority 10, подключён в `fstab`;
- `earlyoom` (`-m 3 -s 3`, shield systemd/sshd/Xorg/NetworkManager, предпочитает убивать Firefox);
- sysctl: `vm.swappiness=150`, `vm.page-cluster=0`, `vm.vfs_cache_pressure=150`, `vm.dirty_*_ratio`, `vm.watermark_*`;
- journald volatile 12 МиБ, coredump отключён (`Storage=none`), tty2–6 отключены, лишние таймеры отключены;
- Firefox: `user.js` + `local-settings.js` (software WebRender, 1 content-процесс, без HTTP/3, AV1, VP9, WebM, с отключённым дисковым кэшем и масштабом 1.5), uBlock Origin через `policies.json` и локальный `uBlock0.xpi`.

### 6.5. zapret

В rootfs включён `zapret.service` (`/opt/zapret/config`, nftables + `nfqws`, hostlist для YouTube/Google-доменов). Это предустановленная сетевая настройка из исходной сборки; она может быть полезна при DPI-блокировках, но не гарантирует работу видео (например, при блокировке по IP-диапазону). Пользователи и контрибьюторы должны учитывать местное законодательство и при необходимости отключать сервис.

## 7. Санитизация и приватность

`payload/rootfs.tar.gz` собирается из очищенного rootfs и **не содержит**:

- Wi-Fi-подключений и паролей;
- SSH host-ключей, `/root`, `.ssh`, истории bash, `.Xauthority`, `.cache`, `.mozilla` из устройства, `resolv.conf`;
- `switch-debug.log`, `pulse/cookie`, `.xash_id`, `recent-files.conf`;
- `machine-id` (генерируется при установке);
- `/swapfile` и старых `/boot`-файлов.

`overlay.tar.gz` содержит только `usb0.nmconnection`, `unmanaged-usb0.conf` и чистый профиль Firefox (`profiles.ini`, `installs.ini`, `user.js`). Установщик дополнительно удаляет потенциальные остатки из старых архивов перед генерацией `machine-id`.

Важно: в `system/` лежит только санитизированная справочная копия конфигов; личные Wi-Fi-профили и пользовательские данные туда не включены.

## 8. Инварианты и типичные ошибки

- **Не меняйте payload-ассеты без пересборки initramfs**: хеши встроены в `/payload-hashes.sh`.
- **Не добавляйте Apple-прошивку, `ipsw`, `logs/`, `dist/` и большие payload-файлы в git** — CI/`.gitignore`/`publish-github.sh` это проверяют.
- **Не удаляйте генерацию `machine-id`**: без неё первый старт зависает на `systemd-firstboot.service`.
- **Не делайте `usb0` managed в NetworkManager без проверки**: это может конфликтовать с `ipad-usb0-net.service` и ломать SSH по USB.
- **Не трогайте `newgpt-*.bin` и размер диска 32 000 000 000 байт** без реальной проверки на устройстве.
- **Не отключайте `keep_active`/HSIC-инициализацию Wi-Fi** без теста на железе.
- После изменения `scripts/checkm8.sh` прогоняйте `tests/checkm8-mock.sh`.
- После изменения `initramfs/install_init.sh` проверяйте синтаксис под aarch64 BusyBox в QEMU и пересобирайте `installer-initramfs.cpio.gz`.
