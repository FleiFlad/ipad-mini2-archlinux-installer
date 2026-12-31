# Как внести вклад в проект

Спасибо за интерес! Проект — установщик и набор настроек Arch Linux ARM для iPad mini 2 Wi-Fi (`iPad4,4` / `j85ap` / Apple A7 `s5l8960x`). Мы рады PR, issue, тестам на реальном железе и улучшению документации.

## 1. С чего начать

1. Прочитайте [`README.md`](README.md) (пользовательская инструкция), [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`docs/HARDWARE.md`](docs/HARDWARE.md), [`docs/DRIVERS.md`](docs/DRIVERS.md) (точные инструкции по драйверам и прошивкам) и [`docs/TESTING.md`](docs/TESTING.md).
2. Скачайте релизные ассеты в `payload/` (они не хранятся в git) — см. раздел «Установка» в README или:
   ```bash
   mkdir -p payload
   gh release download v1.0.0 -R FleiFlad/ipad-mini2-archlinux-installer -D payload \
     -p rootfs.tar.gz -p boot.tar.gz -p overlay.tar.gz -p e2fs-bundle.tar.gz \
     -p newgpt-head.bin -p newgpt-tail.bin -p SHA256SUMS
   (cd payload && sha256sum -c SHA256SUMS)
   ```
3. Проверьте, что окружение проходит dry-run:
   ```bash
   ./install.sh --dry-run
   ```
   Для dry-run нужны только bash, python3, tar, gzip, sha256sum, curl/wget; для реальной установки — root/sudo, USB-доступ и зависимости бинарников.

## 2. Требования к окружению разработчика

- **Linux x86_64** (бинарники `tools/bin/gaster`, `gaster-worker`, `irecovery`, `hBootPatcher` собраны под x86_64).
- **glibc ≥ 2.38** (Arch, Ubuntu 24.04+, Fedora 39+, Debian 13+).
- Runtime-библиотеки: `libusb`, `libplist`, `libimobiledevice-glue`, `readline`, `ncurses`, `openssl`, `systemd-libs`; утилита `lsusb` (`usbutils`).
  На Arch:
  ```bash
  sudo pacman -S --needed libusb libplist libimobiledevice-glue readline ncurses openssl systemd-libs usbutils
  ```
- `python3 >= 3.8` (стандартные модули + `tools/pylibs` для m1n1).
- Для правок installer initramfs: `cpio`, `gzip`, `qemu-user-static`/`qemu-aarch64-static` (для синтаксической проверки под aarch64 BusyBox).
- Для полной пересборки payload: `bsdtar` (`libarchive-tools`) и рабочее дерево мейнтейнера (см. раздел 6).
- Для публикации релиза: `gh` (GitHub CLI), авторизованный с доступом к репозиторию. Для push файлов `.github/workflows/*` токену нужен scope `workflow` (`gh auth refresh -h github.com -s workflow`).

## 3. Где что менять

| Задача | Файлы | Что пересобрать |
|---|---|---|
| Логика установки на хосте, стадии, HTTP, сообщения | `install.sh` | ничего (но пересобрать `dist/` для релиза) |
| DFU/checkm8/m1n1 | `scripts/checkm8.sh`, `scripts/boot_m1n1.sh`, `scripts/fetch-firmware.sh`, `tools/` | тесты checkm8; для релиза — `dist/` |
| Загрузка установленной системы | `scripts/boot_arch.sh` | `dist/` |
| `/init` установщика, проверки, `machine-id`, swap | `initramfs/install_init.sh` | `./scripts/make-installer-initramfs.sh`, затем `./scripts/package-release.sh` |
| Настройки установленной системы (юниты, скрипты, Xorg, Firefox, sysctl и т.п.) | `system/` (справочно) + rootfs payload | нужна пересборка `payload/rootfs.tar.gz` и initramfs; см. раздел 6 |
| Документация | `README.md`, `docs/`, `CONTRIBUTING.md`, `RELEASE_NOTES.md` | `./scripts/package-release.sh` |
| CI | `ci/github-actions-ci.yml` | скопировать в `.github/workflows/ci.yml` и запушить с scope `workflow` |

## 4. Стиль и правила

- Shell-скрипты: `#!/usr/bin/env bash` для хостовых, `set -euo pipefail`; для initramfs — `/bin/busybox sh` (POSIX sh + BusyBox applets, без bash-измов).
- Сообщения пользователю в существующих скриптах — на русском; технические имена/команды — латиницей. Английские комментарии/переводы приветствуются.
- Не добавляйте в git:
  - Apple-прошивку (`firmware/`), `tools/bin/ipsw`, `logs/`, `dist/`;
  - большие ассеты (`payload/*.tar.gz`, `payload/*.bin`) — только GitHub Releases;
  - персональные данные: Wi-Fi-профили/пароли, SSH-ключи, `machine-id`, серийники/ECID, дампы eMMC, скриншоты с личной информацией.
- Не коммитьте `__pycache__`, временные файлы, `.pyc`.
- Одно изменение — один логичный коммит/PR; описывайте, что проверено (оффлайн/на устройстве).
- Не ломайте инварианты из `docs/ARCHITECTURE.md` (особенно генерацию `machine-id`, разделение git/Releases, `usb0` unmanaged + `ipad-usb0-net`, размер eMMC 32 000 000 000 байт).
- Участвуя, вы соглашаетесь, что ваш вклад распространяется под лицензией MIT (как и проект).

## 5. Обязательные проверки перед PR

```bash
bash -n install.sh
for f in scripts/*.sh tests/*.sh; do bash -n "$f"; done
./tests/checkm8-mock.sh
./install.sh --dry-run
Q=$(command -v qemu-aarch64-static || command -v qemu-aarch64)
"$Q" -L initramfs/base initramfs/base/bin/busybox sh -n initramfs/install_init.sh
```

Если менялся `initramfs/install_init.sh`:

```bash
./scripts/make-installer-initramfs.sh
# проверьте, что изменился initramfs/installer-initramfs.cpio.gz.sha256
./install.sh --dry-run
```

Если менялись скрипты/документация, входящие в релизный архив:

```bash
./scripts/package-release.sh
```

Если менялись payload-ассеты — обязательно пересоберите installer initramfs (в него встраиваются SHA256), проверьте `payload/SHA256SUMS` и обновите ассеты в GitHub Release.

Для изменений, затрагивающих железо/загрузку, приложите результаты проверки на реальном iPad (см. `docs/TESTING.md`) или явно укажите, что проверено только оффлайн.

## 6. Пересборка rootfs и payload (для мейнтейнеров)

`payload/rootfs.tar.gz` не хранится в git и собирается из рабочего дерева мейнтейнера. `scripts/build-payload.sh` ожидает в родительской папке (`SRC_ROOT`, по умолчанию `..`):

```text
../kernel/Image.gz
../kernel/s5l8960x-j85.dtb
../kernel/initramfs-pmos.cpio.gz
../work/rootfs-clean.tar.gz      (или ROOTFS_SRC=...)
../work/e2fs-bundle/
../work/clean-overlay/
../work/newgpt-head.bin
../work/newgpt-tail.bin
```

Команды:

```bash
# пересобрать boot/overlay/e2fs/GPT и SHA256SUMS + installer initramfs
./scripts/build-payload.sh

# принудительно пересобрать и санитизировать rootfs (~1 мин, нужен bsdtar)
FORCE_ROOTFS=1 ROOTFS_SRC=/path/to/rootfs.tar.gz ./scripts/build-payload.sh
```

Что попадает в `payload/rootfs.tar.gz` и как он санитизируется — см. `scripts/build-payload.sh` и `docs/ARCHITECTURE.md`. Каталог `system/` — **справочный снимок** активных конфигов установленной системы (юниты, скрипты, Xorg, sysctl, Firefox и т.д.) без личных данных. Он помогает понять, что должно быть в rootfs, но пока **не применяется автоматически** при сборке; при изменении `system/` нужно обновить rootfs-источник и пересобрать payload (или реализовать автоматическое наложение — см. `docs/ROADMAP.md`).

Проверка rootfs перед релизом:

```bash
# примеры проверок целостности
tar -tzf payload/rootfs.tar.gz >/dev/null
gzip -t payload/rootfs.tar.gz
(cd payload && sha256sum -c SHA256SUMS)
```

## 7. CI и GitHub

В репозитории лежит шаблон CI `ci/github-actions-ci.yml`. Он намеренно вынесен из `.github/workflows/`, потому что OAuth-токен без scope `workflow` не может пушить файлы в `.github/workflows/`. Чтобы включить CI:

1. Получите scope: `gh auth refresh -h github.com -s workflow` (или используйте токен/ключ с правом изменения workflows).
2. Скопируйте `ci/github-actions-ci.yml` в `.github/workflows/ci.yml` и закоммитьте.
3. Убедитесь, что workflow проходит на GitHub Actions.

CI проверяет синтаксис, `checkm8-mock.sh`, dry-run и отсутствие запрещённых файлов в git. Аппаратные тесты в CI невозможны.

## 8. Релиз

```bash
./scripts/package-release.sh
./scripts/publish-github.sh FleiFlad/ipad-mini2-archlinux-installer v1.0.0
```

Перед публикацией `publish-github.sh` проверяет `payload/SHA256SUMS`, `dist/*.sha256`, чистоту git-дерева и запрет на firmware/logs/ipsw в списке ассетов. Описание релиза берётся из `RELEASE_NOTES.md`.

## 9. Безопасность и тестирование на устройстве

- **Установщик стирает eMMC.** Перед запуском на реальном iPad сделайте полный дамп (`dd`/аналог) и проверьте его SHA256; храните бэкап вне репозитория.
- Не запускайте установщик на устройстве с другим CPID/размером eMMC: скрипты проверяют CPID `0x8960`, модель `iPad4,4`/`j85ap` и размер `/dev/asp0n1` 32 000 000 000 байт.
- Не вынимайте кабель во время checkm8 `SPRAY/PATCH` и во время записи eMMC.
- После теста восстановите бэкап, если устройство нужно вернуть в исходное состояние.

## 10. Issues и обсуждения

При сообщении об ошибке приложите:

- модель/размер eMMC, версию/коммит;
- команду и флаги;
- `lsusb` в момент сбоя;
- релевантные строки из `logs/` (без ECID/серийников/личных данных);
- для проблем загрузки — `systemctl --failed`, `systemctl list-jobs`, `journalctl -b -p warning` с устройства, если есть доступ.

Шаблон отчёта и чек-лист — в `docs/TESTING.md`. Спасибо за помощь в развитии проекта!
