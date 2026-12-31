# system/ — справочные конфиги установленной системы

Здесь лежит санитизированная копия активных конфигурационных файлов, юнитов systemd и пользовательских скриптов, которые входят в `payload/rootfs.tar.gz` и обеспечивают работу Arch Linux ARM на iPad mini 2 Wi-Fi (`iPad4,4` / `j85ap`).

Это **не автоматический overlay** для `scripts/build-payload.sh` (он пока собирает rootfs из `../work/rootfs-clean.tar.gz` / `ROOTFS_SRC`). Каталог нужен, чтобы разработчики видели точные настройки, могли их ревьюить и переносить в rootfs при пересборке.

## Что внутри

- `etc/systemd/system/*`, `etc/systemd/*` — юниты Wi-Fi (`apple-a7-wifi`), USB-сети (`ipad-usb0-net`), автоповорота, USB keepalive, z2 rebind, zapret, автологина `getty@tty1`, zram, journald/coredump, sysctl, earlyoom, modprobe, fstab/hostname/hosts/locale/vconsole.
- `etc/X11/xorg.conf.d/*` — Xorg `modesetting`/`glamor` и калибровка тачскрина.
- `etc/ssh/sshd_config.d/10-ipad-root.conf`, `etc/sudoers.d/10-wheel` — доступ по SSH и sudo для wheel.
- `etc/NetworkManager/...` — только чистый `usb0` и `unmanaged-usb0.conf`.
- `usr/local/sbin/*` — `a7-wifi-up.sh`, `ipad-usb0-net.sh`, `ipad-usb-keepalive.sh`, `ipad-z2-rebind.sh`.
- `home/user/.xinitrc`, `.profile`, `.local/bin/*`, `.config/lxqt/*`, `.config/openbox/rc.xml`, `.config/onboard-mode`, `.local/share/applications/*`, `Desktop/Camera.desktop` — запуск LXQt/Openbox, Onboard, автоповорот, батарея, камера, громкость.
- `home/user/.mozilla/.../user.js`, `usr/lib/firefox/...` — лёгкий профиль Firefox и политики uBlock Origin.
- `opt/zapret/...` — конфиг zapret и hostlist (можно отключить/заменить).

## Чего здесь намеренно нет

- личных Wi-Fi-профилей и паролей (`*.nmconnection` с домашними/мобильными сетями);
- `machine-id` (генерируется установщиком при установке);
- SSH host-ключей, `/root`, `.ssh`, истории, кэшей, `.Xauthority`, `resolv.conf`;
- игр, скачанных файлов, баз данных приложений, `dconf/user` и прочих пользовательских данных;
- Apple-прошивки, дампов, логов, `swapfile`.

## Как использовать при пересборке rootfs

1. Возьмите базовый Arch Linux ARM rootfs и примените нужные файлы из `system/` (владелец `root:root`, кроме `home/user/**` — `1000:1000`; скрипты в `usr/local/sbin` и `home/user/.local/bin` — `0755`; `usb0.nmconnection` — `0600`).
2. Не забудьте включить нужные юниты (symlinks в `/etc/systemd/system/multi-user.target.wants/`, `getty.target.wants/`, `sysinit.target.wants/` и т.д.) — в `system/` лежат только сами файлы/юниты, без всех симлинков `wants`.
3. Убедитесь, что в rootfs нет личных данных и `machine-id` (установщик создаст его сам).
4. Пересоберите `payload/rootfs.tar.gz` и `installer-initramfs.cpio.gz` (см. `CONTRIBUTING.md`, раздел 6) и проверьте установку на реальном устройстве.

## Права и владельцы

- `etc/NetworkManager/system-connections/usb0.nmconnection` должен быть `0600 root:root` (NetworkManager отклоняет файлы с другими правами).
- Файлы в `home/user/**` должны принадлежать `1000:1000`.
- Скрипты `usr/local/sbin/*.sh` и `home/user/.local/bin/*.sh` — исполняемые (`0755`).
