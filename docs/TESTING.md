# Тестирование и отладка

## 1. Быстрые оффлайн-проверки (без iPad)

```bash
# синтаксис shell-скриптов
bash -n install.sh
for f in scripts/*.sh tests/*.sh; do bash -n "$f"; done

# синтаксис install_init.sh под aarch64 BusyBox в QEMU
Q=$(command -v qemu-aarch64-static || command -v qemu-aarch64)
"$Q" -L initramfs/base initramfs/base/bin/busybox sh -n initramfs/install_init.sh

# mock-тесты checkm8 (профили, timing.env, rc=4)
./tests/checkm8-mock.sh

# help/dry-run
./install.sh --help >/dev/null
./install.sh --dry-run
./scripts/boot_m1n1.sh --help >/dev/null
./scripts/boot_arch.sh --dry-run
./scripts/fetch-firmware.sh --help >/dev/null
./scripts/checkm8.sh --list-profiles
CHECKM8_TIMING_ENV=/tmp/nonexistent ./scripts/checkm8.sh --dry-run
```

Проверка целостности ассетов (после скачивания из Releases):

```bash
(cd payload && sha256sum -c SHA256SUMS)
(cd initramfs && sha256sum -c installer-initramfs.cpio.gz.sha256)
```

Проверка, что в git не попали запрещённые файлы:

```bash
git ls-files | grep -E '(^|/)(firmware/|payload/.*\.(tar\.gz|bin)$|tools/bin/ipsw$|dist/|logs/)' && echo BAD || echo OK
```

## 2. Проверка логики machine-id в QEMU

`initramfs/install_init.sh` создаёт новый `machine-id` (исправление зависания на `systemd-firstboot`). Быстрый изолированный тест под aarch64 BusyBox:

```bash
Q=$(command -v qemu-aarch64-static || command -v qemu-aarch64)
export QEMU_LD_PREFIX="$PWD/initramfs/base"
T=$(mktemp -d /tmp/midtest.XXXXXX)
mkdir -p "$T/bin" "$T/root/etc" "$T/root/var/lib/dbus"
for a in sh od tr ln mkdir chmod readlink cat; do
  ln -s "$PWD/initramfs/base/bin/busybox" "$T/bin/$a"
done
cat > "$T/test.sh" <<'EOF'
set -e
M="$1/root"
id="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
case "$id" in *[!0-9a-f]*|'') exit 1;; esac
[ "${#id}" -eq 32 ]
printf '%s\n' "$id" > "$M/etc/machine-id"
chmod 0444 "$M/etc/machine-id"
ln -sfn ../../../etc/machine-id "$M/var/lib/dbus/machine-id"
[ "$(readlink "$M/var/lib/dbus/machine-id")" = "../../../etc/machine-id" ]
echo "PASS $id"
EOF
PATH="$T/bin:/usr/bin:/bin" "$Q" "$T/bin/sh" "$T/test.sh" "$T"
rm -rf "$T"
```

## 3. Сборка и проверка артефактов

```bash
# installer initramfs после изменения initramfs/install_init.sh
./scripts/make-installer-initramfs.sh

# релизный архив (после любых изменений файлов, входящих в архив)
./scripts/package-release.sh

# проверка публикации без загрузки
./scripts/publish-github.sh OWNER/REPO v1.0.0 --dry-run
```

Если менялись payload-ассеты (rootfs/boot/overlay/e2fs/GPT), сначала пересоберите payload и initramfs:

```bash
FORCE_ROOTFS=1 ROOTFS_SRC=/path/to/rootfs.tar.gz ./scripts/build-payload.sh
# или, если rootfs не менялся:
./scripts/build-payload.sh
```

`build-payload.sh` требует рабочее дерево мейнтейнера (см. `CONTRIBUTING.md`): `../kernel`, `../work/rootfs-clean.tar.gz`, `../work/e2fs-bundle`, `../work/clean-overlay`, `../work/newgpt-*.bin`.

## 4. Тест на реальном iPad mini 2 Wi-Fi

**Перед тестом сделайте полный дамп eMMC.** Установщик стирает диск; без бэкапа откат невозможен.

### 4.1. Чистая установка

1. Скачайте release assets в `payload/` и проверьте `sha256sum -c SHA256SUMS`.
2. Проверьте `./install.sh --dry-run`.
3. Переведите iPad в DFU (Power+Home 10 с, отпустить Power, держать Home ~10 с; в `lsusb` — `05ac:1227`).
4. Запустите `./install.sh` (подтверждение `ERASE`, либо `-y`).
5. Ожидаемые стадии в логе установки: `gpt → mkfs → rootfs → boot → overlay → swap → verify → done`, затем `poweroff`.
6. Проверьте `logs/install-http.log`: не должно быть `/__failed__/...`.

Типичное время на реальном устройстве (32 ГБ, USB 2.0): checkm8 с первой попытки `proven-5-0-5`; gpt ~1 с, mkfs ~3 с, rootfs ~80 с, swap ~30 с, всего ~2 минуты.

### 4.2. Первая загрузка

1. Снова переведите iPad в DFU.
2. Запустите `./scripts/boot_arch.sh --wait 300`.
3. Ожидается: USB gadget сеть, SSH `root@172.16.42.1` (пароль `1234`), затем рабочий стол LXQt/Openbox на экране.

Важно: `linux.py` в конце печатает `termios.error: (25, 'Inappropriate ioctl for device')` — это нормально, `boot_arch.sh` продолжает ждать сеть и SSH.

### 4.3. Чек-лист после входа по SSH

```bash
id; uname -r
systemctl get-default
systemctl is-system-running
systemctl --failed
systemctl is-active sshd NetworkManager apple-a7-wifi ipad-usb0-net ipad-autorotate iio-sensor-proxy
cat /etc/machine-id; ls -l /etc/machine-id /var/lib/dbus/machine-id
ip -br addr
ls -l /boot /dev/dri /dev/video* /dev/zram0
swapon --show
df -h /
ps -eo pid,user,args | grep -E 'Xorg|startlxqt|openbox|onboard' | grep -v grep
xrandr --query | head
aplay -l
nmcli device status
```

Ожидаемые признаки:

- `default.target` → `graphical.target`;
- `systemd-firstboot.service` не запускается (или skipped) при наличии `machine-id`;
- `usb0` = `172.16.42.1/24`; `wlan0` появляется после `apple-a7-wifi` и подключения к Wi-Fi;
- `Xorg`, `lxqt-session`, `openbox`, `onboard` запущены от `user`;
- `/swapfile` и `/dev/zram0` активны;
- `/dev/dri/card*`, `/dev/video0`, `/dev/video1` присутствуют.

### 4.4. Ручная проверка функций

- Wi-Fi: подключиться через `nm-applet`/`nmcli`, проверить `ping`/`curl`.
- Звук: `speaker-test -c 2 -t wav -l 1` или воспроизведение; кнопки громкости.
- Камеры: запустить `Camera` на рабочем столе; повторный запуск переключает заднюю/переднюю; Home закрывает.
- Автоповорот: повернуть устройство, проверить `xrandr` и тачскрин.
- Firefox: открыть сайт, проверить воспроизведение H.264 720p (если сеть позволяет), отсутствие лишних процессов.
- Батарея: процент в правой части панели LXQt.
- Перезагрузка: помнить, что kexec/warm reboot не переинициализирует дисплей/DTB; для чистого теста — снова DFU + `boot_arch.sh`.

## 5. Отладка зависаний загрузки

1. **Журнал по умолчанию volatile** (`/run/log/journal`), после перезагрузки он теряется. Для отладки:
   - временно включить persistent journal в `/etc/systemd/journald.conf.d/` (`Storage=persistent`) или
   - добавить аварийный сервис с обратной оболочкой/логированием в файл, или
   - смотреть экран/консоль (loglevel=7).
2. Проверить, что в установленной системе есть непустой `/etc/machine-id` (32 hex) и симлинк `/var/lib/dbus/machine-id`. Если `machine-id` отсутствует, systemd запускает `systemd-firstboot.service` и загрузка стоит до `multi-user.target`.
3. На хосте смотреть:
   - `logs/install-linux.log` / `logs/boot_arch-linux.log` — вывод m1n1/kernel;
   - `logs/install-http.log` — стадии установки и ошибки (`/__failed__/...`);
   - `logs/checkm8-attempt-*.log` — попытки checkm8;
   - `dmesg | tail` — USB-подключения;
   - `lsusb | grep -E '05ac:|0525:|1209:'` — DFU/pwned/gadget/m1n1.

## 6. Что приложить к issue

- модель iPad и размер eMMC (`iPad4,4`, 32 ГБ);
- версия/коммит репозитория (`git rev-parse HEAD`);
- что запускали (`./install.sh`, `./scripts/boot_arch.sh` и флаги);
- `lsusb` в момент ошибки;
- последние 50–100 строк релевантных логов из `logs/` (без серийников/ECID/личных данных);
- `systemctl --failed`, `systemctl list-jobs`, `journalctl -b -p warning` с устройства (если есть доступ по SSH/консоли);
- вывод `payload/sha256sum -c SHA256SUMS` и `initramfs/sha256sum -c installer-initramfs.cpio.gz.sha256`.
