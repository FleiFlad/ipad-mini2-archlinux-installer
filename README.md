# iPad mini 2 (iPad4,4 / j85ap, Apple A7 s5l8960x) — Arch Linux ARM Installer

**Arch Linux ARM installer для iPad mini 2 Wi-Fi (iPad4,4 / j85ap, Apple A7 s5l8960x):** автоматическая установка Linux на iPad через DFU + checkm8 + m1n1, с рабочим окружением LXQt/Openbox/Onboard, сенсорным экраном, Wi-Fi (Broadcom BCM43241), USB-сетью, звуком, камерами, GPU PowerVR, автоповоротом, Bluetooth, zram/swap и Firefox. В репозитории — скрипты установки, initramfs, ядро/DTB, готовый установщик, релизные ассеты и документация по драйверам (Wi-Fi/HSIC, GPU, дисплей, тачскрин, камеры, звук).

Установка выполняется с Linux-ПК через DFU + checkm8 + m1n1. После установки iPad загружается только «холодным» способом с ПК (каждый раз нужен DFU + `scripts/boot_arch.sh`); это не untethered-загрузка.

**Ключевые слова:** iPad mini 2, iPad4,4, j85ap, j85, Apple A7, s5l8960x, Arch Linux ARM, Linux on iPad, installer, checkm8, m1n1, DFU, LXQt, Openbox, PowerVR, Arch Linux ARM installer.

> **ВНИМАНИЕ:** `install.sh` полностью стирает eMMC iPad — GPT, rootfs, `/boot` и все данные. Откат без резервной копии невозможен. Сделайте бэкап до запуска установки.

---

## Содержание

- [Что получается после установки](#что-получается-после-установки)
- [Требования](#требования)
- [Установка по шагам](#установка-по-шагам)
- [Вход в установленную систему](#вход-в-установленную-систему)
- [Release assets](#release-assets)
- [Как работает checkm8 (автоподбор таймингов)](#как-работает-checkm8-автоподбор-таймингов)
- [Скрипты](#скрипты)
- [DFU и повторная загрузка](#dfu-и-повторная-загрузка)
- [Решение проблем](#решение-проблем)
- [Санитизация и приватность](#санитизация-и-приватность)
- [Проверка и статус](#проверка-и-статус)
- [Публикация на GitHub](#публикация-на-github)
- [Для мейнтейнеров](#для-мейнтейнеров)
- [Документация для разработчиков](#документация-для-разработчиков)
- [Лицензии и сторонние компоненты](#лицензии-и-сторонние-компоненты)

---

## Что получается после установки

- **Arch Linux ARM** (aarch64), ядро `Image.gz` + `s5l8960x-j85.dtb`.
- Вход: `root` / `1234`, пользователь `user` / `1234` (автологин в tty1 → `startx` → LXQt).
- **LXQt + Openbox + Onboard** (экранная клавиатура с Gamepad-раскладкой), автоповорот, регулировка яркости/громкости.
- **Сеть:** Wi-Fi BCM43241 (`apple-a7-wlan`/`brcmfmac`) + USB gadget NCM/RNDIS `usb0` (`172.16.42.1/24` на iPad, `172.16.42.2/24` на ПК), SSH `root@172.16.42.1`.
- **Firefox** с чистым профилем и `policies.json` (uBlock Origin установлен локально), настройками под 1 ГБ RAM и 720p H.264.
- **Звук** (ALSA/WirePlumber/PulseAudio), **камеры**, **GPU PowerVR**, **Bluetooth**, `earlyoom`, `zram`, `/swapfile` 2 ГиБ.
- NetworkManager: только чистое подключение `usb0` (Wi-Fi подключается заново через `nm-applet`).

Подробный статус железа: `work/SYSTEM-STATUS.md` в рабочем дереве проекта (в релизный архив не входит).

---

## Требования

**ПК (хост):**
- Linux **x86_64**, glibc ≥ 2.38 (Arch Linux, Ubuntu 24.04+, Fedora 39+, Debian 13+; на Ubuntu 22.04/Debian 12 бинарники `tools/bin/*` не запустятся);
- runtime-библиотеки для `tools/bin/*`: на Arch Linux
  `sudo pacman -S --needed libusb libplist libimobiledevice-glue readline ncurses openssl systemd-libs`
  (в других дистрибутивах — их аналоги; `install.sh` проверяет через `ldd` и подскажет, чего не хватает);
- `bash`, `python3` ≥ 3.8, `curl` или `wget`, `tar`, `gzip`, `sha256sum`, `lsusb` (usbutils), `sudo`;
- ~2–3 ГБ свободного места (payload + `firmware/cache` + скачанный `ipsw`);
- доступ в интернет при первом запуске: Apple CDN (IPSW 10.3.3 14G60), GitHub (`blacktop/ipsw` v3.1.763, `HoolockLinux/remote_boot` commit `e254a58`).

**iPad:**
- iPad mini 2 **Wi-Fi (iPad4,4 / j85ap)**, CPID `0x8960`. Скрипты проверяют CPID и размер eMMC (32 000 000 000 байт) и отказываются работать с другим устройством;
- кабель Lightning–USB (желательно качественный, с передачей данных);
- заряд ≥ 50%.

**Важно:** Apple-прошивка (iBSS/iBEC/DeviceTree/im4m/trustcache) **не входит** в репозиторий и не распространяется в нём — `scripts/fetch-firmware.sh` скачивает и расшифровывает её на вашем ПК при установке.

---

## Установка по шагам

### Шаг 0. Бэкап (обязательно)

Установщик стирает eMMC. Если на iPad уже есть Linux и SSH работает, полный raw-бэкап делается так:

```bash
mkdir -p backup
ssh root@172.16.42.1 'dd if=/dev/asp0n1 bs=4M status=progress' \
  | zstd -T0 -3 -o backup/asp0n1-full-32GB.img.zst
zstd -t backup/asp0n1-full-32GB.img.zst
echo "size: $(zstd -dc backup/asp0n1-full-32GB.img.zst | wc -c)"   # 32000000000
sha256sum backup/asp0n1-full-32GB.img.zst > backup/asp0n1-full-32GB.img.zst.sha256
```

Для восстановления образа потребуется загрузить helper/initramfs и записать `zstd -dc backup/... | dd of=/dev/asp0n1 bs=4M` (образ содержит GPT, `/boot` и rootfs).

### Шаг 1. Скачайте installer и release assets

**Вариант А — готовый релизный архив** `ipad-mini2-archlinux-installer-v1.0.0.tar.gz` из GitHub Releases:

```bash
mkdir -p ipad-mini2-archlinux-installer && cd ipad-mini2-archlinux-installer
curl -fLO https://github.com/FleiFlad/ipad-mini2-archlinux-installer/releases/download/v1.0.0/ipad-mini2-archlinux-installer-v1.0.0.tar.gz
curl -fLO https://github.com/FleiFlad/ipad-mini2-archlinux-installer/releases/download/v1.0.0/ipad-mini2-archlinux-installer-v1.0.0.tar.gz.sha256
sha256sum -c ipad-mini2-archlinux-installer-v1.0.0.tar.gz.sha256
tar -xzf ipad-mini2-archlinux-installer-v1.0.0.tar.gz --strip-components=1
```

**Вариант Б — `git clone` репозитория:**

```bash
git clone https://github.com/FleiFlad/ipad-mini2-archlinux-installer.git ipad-mini2-archlinux-installer
cd ipad-mini2-archlinux-installer
```

**Затем скачайте release assets в `payload/`.** Если установлен `gh`:

```bash
mkdir -p payload
gh release download v1.0.0 -R FleiFlad/ipad-mini2-archlinux-installer -D payload \
  -p rootfs.tar.gz -p boot.tar.gz -p overlay.tar.gz -p e2fs-bundle.tar.gz \
  -p newgpt-head.bin -p newgpt-tail.bin -p SHA256SUMS
```

Без `gh` — скачайте те же файлы со страницы Releases в браузере и положите в `payload/`:

```
payload/rootfs.tar.gz
payload/boot.tar.gz
payload/overlay.tar.gz
payload/e2fs-bundle.tar.gz
payload/newgpt-head.bin
payload/newgpt-tail.bin
payload/SHA256SUMS
```

Проверьте целостность:

```bash
(cd payload && sha256sum -c SHA256SUMS)
(cd initramfs && sha256sum -c installer-initramfs.cpio.gz.sha256)
./install.sh --dry-run      # проверит зависимости/payload/initramfs и покажет план, ничего не стирая
```

### Шаг 2. Переведите iPad в DFU

1. Отключите кабель USB.
2. Зажмите **Power + Home** и держите 10 секунд.
3. Отпустите **Power**, **Home** держите ещё ~10 секунд.
4. Подключите кабель к ПК. В `lsusb` должно быть `05ac:1227` (`Apple, Inc. Mobile Device (DFU Mode)`).
5. Убедитесь, что `tools/bin/irecovery -q` (через `sudo`) показывает `CPID: 0x8960`, `MODEL: j85ap`.

Скрипт ждёт DFU до 120 секунд (`--wait N`), так что iPad можно перевести в DFU и после запуска `install.sh`.

### Шаг 3. Запустите установку

```bash
./install.sh
```

Скрипт сам запросит `sudo`:

1. проверит зависимости, payload и `initramfs/installer-initramfs.cpio.gz`;
2. скачает Apple iOS 10.3.3 (14G60) iBSS/iBEC/DeviceTree, публичные `im4m/0x8960.im4m` и `empty_trustcache.bin`, соберёт `firmware/ipad4,4_10.3.3_14G60/cache/*.img4` (в `firmware/` локально, в git не попадает);
3. попросит ввести `ERASE` (или запустите с `--yes` для неинтерактивного режима);
4. запустит `scripts/boot_m1n1.sh`: DFU → `checkm8.sh` (gaster-worker с автоподбором таймингов) → m1n1;
5. загрузит installer initramfs через USB-прокси m1n1 (`/dev/ttyACM*`);
6. поднимет USB gadget network (`172.16.42.2/24` на ПК) и HTTP-сервер `:8000`;
7. на iPad: GPT → `mkfs.ext4` p1/p2 → потоковая загрузка и распаковка `rootfs.tar.gz` с проверкой SHA256 → `/boot` → overlay → `/swapfile` 2 ГиБ → проверка → `poweroff`;
8. предложит сразу загрузить установленную систему (`scripts/boot_arch.sh`) или выведет команду для ручного запуска.

Во время `Stage: SPRAY` / `Stage: PATCH` **не отключайте кабель** — USB-порт перезагрузится автоматически. Прогресс установки виден в консоли (`[  120s] rootfs...`) и в `logs/install-http.log`.

Полезные опции `install.sh`:

```bash
./install.sh --dry-run          # только проверка, без стирания
./install.sh --yes              # без запроса ERASE
./install.sh --no-fetch         # использовать уже подготовленную firmware/
./install.sh --wait 180         # ждать DFU 180 секунд
./install.sh --timeout 2400     # таймаут установки на устройстве, сек
./install.sh --no-boot          # не предлагать загрузку после установки
./install.sh --boot             # сразу запустить boot_arch.sh после установки
```

### Шаг 4. Загрузите установленную систему

После успешной установки iPad выключается. Снова переведите его в DFU (шаг 2) и выполните:

```bash
./scripts/boot_arch.sh
```

Скрипт: DFU → `checkm8.sh` → m1n1 → `linux.py` с `kernel/Image.gz`, `s5l8960x-j85.dtb`, `initramfs-arch.cpio.gz` → USB gadget network → ждёт SSH `172.16.42.1:22` (до 300 с) → проверяет сервисы (best-effort).

После загрузки на экране iPad запустится LXQt (автологин `user` → `startx`), а с ПК будет доступен SSH.

---

## Вход в установленную систему

```bash
ssh root@172.16.42.1        # пароль 1234
# или
ssh user@172.16.42.1        # пароль 1234
```

Сразу после первого входа смените пароли:

```bash
passwd          # root
passwd user     # пользователь user
```

Если на ПК не настроен адрес USB-интерфейса, `boot_arch.sh` делает это сам (`ip addr replace 172.16.42.2/24 dev <usb-iface>`), плюс best-effort NAT для выхода iPad в интернет через ПК. Wi-Fi на iPad подключается через `nm-applet` (значок сети в трее LXQt).

---

## Release assets

Крупные/бинарные файлы не коммитятся в git (см. `.gitignore`), а прикрепляются к GitHub Release. Имена и SHA256 — в `payload/SHA256SUMS`.

| Asset | Назначение | ~Размер |
|---|---|---|
| `rootfs.tar.gz` | санитизированный Arch Linux ARM rootfs (без `/boot`, swapfile, личных данных) | ~997 МиБ |
| `boot.tar.gz` | `Image.gz`, `s5l8960x-j85.dtb`, `initramfs-pmos.cpio.gz`, `initramfs-arch.cpio.gz` | ~13 МиБ |
| `overlay.tar.gz` | чистый Firefox-профиль + `usb0.nmconnection` + `unmanaged-usb0.conf` | ~1 КиБ |
| `e2fs-bundle.tar.gz` | musl `mke2fs` + библиотеки для installer initramfs | ~1,2 МиБ |
| `newgpt-head.bin` | GPT: 16 МиБ с сектора 0 | 16 МиБ |
| `newgpt-tail.bin` | GPT: 16 МиБ с сектора 7808404 | 16 МиБ |
| `SHA256SUMS` | контрольные суммы payload (также лежит в репозитории) | <1 КиБ |
| `ipad-mini2-archlinux-installer-v1.0.0.tar.gz` (+ `.sha256`) | исходники/скрипты installer для распаковки на ПК | ~19 МиБ |

Все asset'ы < 2 ГиБ (лимит GitHub Release assets), поэтому разбиение на части не требуется.

**Релизный архив** содержит только installer: скрипты, `kernel/`, `initramfs/` (включая собранный `installer-initramfs.cpio.gz`), `tools/`, `m1n1/`, `payload/SHA256SUMS`, `payload/README.md`, `README.md`, `NOTICE.md`, `licenses/`. Apple-прошивки, `payload/*.tar.gz|bin`, `tools/bin/ipsw`, `firmware/`, `logs/` и `dist/` в архив/репозиторий не входят.

---

## Как работает checkm8 (автоподбор таймингов)

`scripts/checkm8.sh` оборачивает `tools/bin/gaster-worker`:

- проверяет устройство через `irecovery -q`: `ECID`, `CPID = 0x8960`, `BDID`; при неверном CPID останавливается;
- перебирает профили таймингов `gaster-worker`:

| Профиль | `ORCHARD_GASTER_USB_TIMEOUT` | `ABORT_MIN` | `ABORT_MAX` | `ABORT_RAISE` |
|---|---:|---:|---:|---|
| `proven-5-0-5` (проверенный на устройстве, всегда первый) | 5 | 0 | 5 | false |
| `usb-10` | 10 | 0 | 10 | false |
| `usb-20` | 20 | 0 | 20 | false |
| `raise-5` | 5 | 0 | 5 | true |
| `usb-10-raise` | 10 | 0 | 10 | true |
| `usb-20-raise` | 20 | 0 | 20 | true |
| `abort-window-20-5` | 20 | 5 | 20 | true |
| `usb-50` | 50 | 0 | 50 | false |

- на каждую попытку запускает `tools/usb_reset_watch.py` (автоматический USB port reset после `Stage: PATCH`, если устройство не вернулось само);
- успех подтверждает только по `PWND:[gaster]` в `irecovery -q`;
- победивший профиль сохраняет в `~/.config/ipad-mini2-installer/timing.env` (при запуске через `sudo` — в `.config` пользователя из `SUDO_USER`) и в следующий раз пробует его первым;
- пишет `logs/checkm8-summary.log` и `logs/checkm8-attempt-N.log`;
- при `rc=4` (`PATCH failed after 3 RESET attempts`) **останавливается** и показывает инструкцию по повторному входу в DFU, не «долбя» устройство дальнейшими профилями;
- при исчезновении DFU (`rc=3`) также просит заново перевести iPad в DFU.

Настройки:

```bash
GASTER_PWN_TIMEOUT=120 ./scripts/boot_m1n1.sh   # таймаут одного профиля, сек (по умолчанию 120)
CHECKM8_TRACE=1 ./scripts/checkm8.sh            # писать ORCHARD_GASTER_TRACE в logs/
CHECKM8_ALERTS=0 ./scripts/checkm8.sh           # без звука/уведомлений о SPRAY/PATCH
./scripts/checkm8.sh --list-profiles           # показать таблицу профилей
./scripts/checkm8.sh --dry-run                 # показать план без USB
```

**Во время `Stage: SPRAY` / `Stage: PATCH` не отключайте кабель** — USB-порт перезагрузится автоматически (watcher или сам gaster-worker).

---

## Скрипты

| Файл | Назначение |
|---|---|
| `install.sh` | полный цикл установки; опции `--yes`, `--dry-run`, `--no-fetch`, `--wait N`, `--timeout N`, `--no-boot`, `--boot` |
| `scripts/checkm8.sh` | checkm8 через `gaster-worker` с профилями таймингов, сохранением профиля и логами |
| `scripts/boot_m1n1.sh` | DFU → checkm8 → патч iBSS/iBEC → DeviceTree/TrustCache/KernelCache → `bootx` (m1n1). Опции `--prep`, `--dry-run`, `--wait N`, `--no-pwn` |
| `scripts/boot_arch.sh` | загрузка уже установленной Arch: m1n1 → `linux.py` → сеть → SSH-проверка; `--wait N`, `--no-pwn`, `--dry-run` |
| `scripts/fetch-firmware.sh` | скачивание pinned `ipsw` v3.1.763, извлечение iBSS/iBEC/DeviceTree из Apple IPSW 14G60 по HTTP Range, расшифровка, `im4m` + trustcache, сборка `firmware/cache/*.img4`; `--no-prep` |
| `scripts/build-payload.sh` | (мейнтейнер) сборка `payload/*` и `payload/SHA256SUMS`, затем `make-installer-initramfs.sh` |
| `scripts/make-installer-initramfs.sh` | (мейнтейнер) сборка `initramfs/installer-initramfs.cpio.gz` с встроенными SHA256 payload |
| `scripts/package-release.sh` | (мейнтейнер) сборка `dist/ipad-mini2-archlinux-installer-v1.0.0.tar.gz` |
| `scripts/publish-github.sh` | (мейнтейнер) загрузка release assets в GitHub Release через `gh` |
| `tests/checkm8-mock.sh` | оффлайн mock-тесты `checkm8.sh` (failover, `timing.env`, `rc=4`) |

### `install.sh` — подробнее

- `--dry-run` — проверить зависимости, SHA256 payload/initramfs и показать план, ничего не меняя;
- `--yes` — без интерактивного подтверждения `ERASE`;
- `--no-fetch` — использовать уже подготовленную `firmware/`;
- `--wait N` — сколько секунд ждать DFU (по умолчанию 120);
- `--timeout N` — таймаут установки на устройстве (по умолчанию 1800 с);
- `--no-boot` — не предлагать загрузку после установки;
- `--boot` — сразу после установки запустить `scripts/boot_arch.sh`.

Логи: `logs/install-http.log`, `logs/install-linux.log`, `logs/checkm8-*.log`, `logs/boot_arch-linux.log`; на самом iPad лог установки копируется в `/var/log/ipad-installer.log`.

---

## DFU и повторная загрузка

1. Отключите кабель.
2. Зажмите **Power + Home** и держите 10 секунд.
3. Отпустите **Power**, **Home** держите ещё ~10 секунд.
4. Подключите кабель к ПК — в `lsusb` должно быть `05ac:1227`.
5. Запустите `./install.sh` (первая установка) или `./scripts/boot_arch.sh` (загрузка).

Если iPad уже в pwned DFU (`PWND:[gaster]` в `irecovery -q`), можно передать `--no-pwn` в `boot_m1n1.sh` / `boot_arch.sh`.

---

## Решение проблем

| Симптом | Что делать |
|---|---|
| `install.sh` пишет `не найдена команда` / `не хватает системных библиотек` | установите пакеты из раздела «Требования»; на Arch: `libusb libplist libimobiledevice-glue readline ncurses openssl systemd-libs usbutils` |
| `ldd`: `GLIBC_2.38 not found` | хост слишком старый (Ubuntu 22.04 / Debian 12); нужен Arch, Ubuntu 24.04+, Fedora 39+, Debian 13+ |
| `DFU не найден` / `05ac:12ab` | iPad в обычном режиме, а не в DFU; повторите шаг 2, проверьте `lsusb` (`05ac:1227`) |
| checkm8 `rc=4` или `rc=3` | переведите iPad в DFU заново (шаг 2) и повторите; не отключайте кабель во время `SPRAY/PATCH`; логи в `logs/checkm8-*` |
| `Неверный CPID` / `wrong-device-size` | подключён не iPad mini 2 Wi-Fi (iPad4,4 / 0x8960 / 32 ГБ); установка остановлена для безопасности |
| `не удалось занять 172.16.42.2:8000` | порт 8000 занят: освободите его (`ss -ltnp | grep :8000`); initramfs обращается именно к `172.16.42.2:8000`, поэтому менять порт нельзя |
| после загрузки `ping 172.16.42.1` идёт, а SSH `Connection refused` | система ещё загружается (fsck/первый старт); подождите 1–3 минуты и повторите `ssh root@172.16.42.1` |
| `linux.py` завершился с `termios.error` | это нормально после передачи ядра (kboot); `boot_arch.sh` продолжает ждать сеть и SSH |
| нет звука/Wi-Fi/камер | проверьте `systemctl --failed`, `dmesg`, `aplay -l`; Wi-Fi подключается через `nm-applet` |

---

## Санитизация и приватность

В `payload/rootfs.tar.gz` и overlay **нет**:

- Wi-Fi подключений и паролей (все личные сети исключены; остаётся только чистый `usb0.nmconnection`);
- SSH host-ключей, `/root`, `.ssh`, истории bash, `.Xauthority`, `.cache`, `.mozilla` из устройства, `machine-id`, `resolv.conf`;
- `switch-debug.log`, `pulse/cookie`, `.xash_id`, `recent-files.conf`, игр, `/swapfile` и старых `/boot`-файлов;
- Apple-прошивки и персональных ключей.

При установке генерируется новый уникальный `/etc/machine-id` (и симлинк `/var/lib/dbus/machine-id`), поэтому `systemd-firstboot` не запускается и не блокирует первый старт запросами в консоли.

Пароли по умолчанию: `root` / `1234`, `user` / `1234` (смените после первого входа: `passwd`).

Firefox-профиль создаётся заново из overlay (`profiles.ini`, `installs.ini`, `user.js`), `policies.json` и `uBlock0.xpi` уже в rootfs.

---

## Проверка и статус

Оффлайн-проверки (без стирания iPad):

- `bash -n` для `install.sh`, `scripts/*.sh`, `tests/*.sh`; `busybox sh -n` для `initramfs/install_init.sh`;
- `tests/checkm8-mock.sh`: перебор профилей, сохранение/повторное использование `timing.env`, остановка на `rc=4`, `--list-profiles`/`--dry-run`;
- `boot_m1n1.sh --dry-run`, `boot_arch.sh --dry-run`, `install.sh --dry-run`;
- `fetch-firmware.sh`: скачивание pinned `ipsw` v3.1.763, извлечение Apple-компонентов, расшифровка, загрузка `im4m`/trustcache, сборка `cache/*.img4` — совпадает с проверенными образами;
- `payload/SHA256SUMS` и `initramfs/installer-initramfs.cpio.gz.sha256`;
- сборка `installer-initramfs.cpio.gz` и проверка состава/встроенных хешей;
- тест потоковой распаковки `wget | tee >(sha256sum) | gzip -dc | tar` под aarch64 busybox в QEMU.

Проверено на реальном iPad mini 2 Wi-Fi (iPad4,4 / 32 ГБ):

- чистая установка с нуля через `./install.sh`: checkm8 с первой попытки (профиль `proven-5-0-5`), стадии `gpt → mkfs → rootfs → boot → overlay → swap → verify → done` без ошибок;
- первая загрузка установленной системы через `./scripts/boot_arch.sh`: USB-gadget сеть и SSH `root@172.16.42.1` поднимаются, `sshd`, `NetworkManager`, `apple-a7-wifi`, `ipad-usb0-net` активны, запускается графическая сессия LXQt + Openbox (`Xorg`, `lxqt-session`, `openbox`), экранная клавиатура Onboard;
- проверены Wi-Fi, звук, камеры, GPU PowerVR, Firefox, автоповорот, Bluetooth, zram/swap и оптимизации сервисов;
- учтён и исправлен нюанс первого старта: без `/etc/machine-id` система застревала на `systemd-firstboot.service` до `multi-user.target`; установщик теперь создаёт новый уникальный `machine-id` и симлинк `/var/lib/dbus/machine-id` (логика проверена под aarch64 busybox в QEMU), поэтому этот блокирующий сценарий исключён.

---

## Публикация на GitHub

Перед первым push убедитесь, что в индекс не попадают большие assets и Apple-прошивка (`.gitignore` уже настроен):

```bash
git init -b main
git add .
git status --ignored
git commit -m "iPad mini 2 Arch Linux ARM installer v1.0.0"
git remote add origin https://github.com/FleiFlad/ipad-mini2-archlinux-installer.git
git push -u origin main
```

Сборка релизного архива и публикация release assets (нужен установленный и авторизованный `gh`):

```bash
./scripts/package-release.sh
./scripts/publish-github.sh FleiFlad/ipad-mini2-archlinux-installer v1.0.0
```

Скрипт `publish-github.sh` проверит `payload/SHA256SUMS`, создаст GitHub Release `v1.0.0` с описанием из `RELEASE_NOTES.md` и загрузит туда:

- `payload/rootfs.tar.gz`, `boot.tar.gz`, `overlay.tar.gz`, `e2fs-bundle.tar.gz`, `newgpt-head.bin`, `newgpt-tail.bin`, `SHA256SUMS`;
- `dist/ipad-mini2-archlinux-installer-v1.0.0.tar.gz` и `.sha256`.

Без `gh` те же файлы можно загрузить через веб-интерфейс GitHub Releases. **Не загружайте в GitHub и Release** содержимое `firmware/`, `tools/bin/ipsw`, `logs/` — Apple-прошивка скачивается пользователем скриптом `fetch-firmware.sh`.

---

## Для мейнтейнеров

Требуется рабочее дерево проекта (родительская папка с `kernel/`, `work/`, `m1n1/`, `tools/`), см. `scripts/build-payload.sh`.

```bash
# пересобрать boot/e2fs/overlay, SHA256SUMS и installer initramfs
./scripts/build-payload.sh

# принудительно пересобрать и санитизировать rootfs (~1 мин, нужен bsdtar)
FORCE_ROOTFS=1 ./scripts/build-payload.sh

# только installer initramfs (после изменения install_init.sh)
./scripts/make-installer-initramfs.sh

# проверить, что ничего лишнего не попало в git
git status --ignored
```

Сборка релизного архива:

```bash
./scripts/package-release.sh   # создаёт dist/ipad-mini2-archlinux-installer-v1.0.0.tar.gz + .sha256
```

---

## Документация для разработчиков

- [`CONTRIBUTING.md`](CONTRIBUTING.md) — как присоединиться, требования к окружению, стиль, обязательные проверки, пересборка rootfs/payload и релиз.
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — схема загрузки, стадии установки, карта репозитория, инварианты и приватность.
- [`docs/HARDWARE.md`](docs/HARDWARE.md) — платформа iPad4,4 / j85ap, драйверы, матрица поддержки и ограничения.
- [`docs/DRIVERS.md`](docs/DRIVERS.md) — точные инструкции по драйверам и прошивкам: порядок загрузки, параметры модулей, проверка, типовые ошибки и пересборка (Wi-Fi/HSIC, GPU PowerVR, дисплей/тачскрин, камеры, звук, Bluetooth, сенсоры, USB).
- [`docs/TESTING.md`](docs/TESTING.md) — оффлайн- и QEMU-проверки, чек-лист на реальном устройстве, отладка зависаний.
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — идеи и приоритеты для развития проекта.
- [`system/`](system/README.md) — санитизированный справочный снимок конфигов установленной системы (юниты, скрипты, Xorg, Firefox, sysctl).

---

## Лицензии и сторонние компоненты

Скрипты установщика распространяются по лицензии MIT (см. `LICENSE`). В составе также используются сторонние компоненты (BusyBox, e2fsprogs, Linux kernel, m1n1, libirecovery, gaster/gaster-worker, hBootPatcher, ipsw, Arch Linux ARM packages) — их лицензии и источники перечислены в `NOTICE.md`, собранные тексты лицензий — в `licenses/`.
