#!/usr/bin/env bash
# Automatic installer for Arch Linux ARM (LXQt/Openbox/Onboard, Firefox, etc.)
# on iPad mini 2 Wi-Fi (iPad4,4 / j85ap / Apple A7 s5l8960x).
#
# Flow:
#   1. verify dependencies, payload checksums and initramfs
#   2. fetch Apple iOS 10.3.3 (14G60) components + build IMG4 cache (no Apple
#      blobs are shipped in the repository; downloaded at runtime)
#   3. ask for erase confirmation
#   4. DFU -> checkm8.sh (gaster-worker with timing profiles) -> m1n1
#   5. boot installer initramfs via m1n1 USB proxy
#   6. USB gadget network (host 172.16.42.2/24), serve payload over HTTP :8000
#   7. installer writes GPT, mkfs.ext4, streams rootfs, boot, overlay, swapfile
#   8. iPad powers off; optionally boot the installed system via boot_arch.sh

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$SCRIPT_DIR"
PAYLOAD_DIR="$ROOT_DIR/payload"
INITRAMFS="$ROOT_DIR/initramfs/installer-initramfs.cpio.gz"
LOG_DIR="${INSTALL_LOG_DIR:-$ROOT_DIR/logs}"

HTTP_PORT="${INSTALL_HTTP_PORT:-8000}"
HTTP_BIND="${INSTALL_HTTP_BIND:-172.16.42.2}"
INSTALL_TIMEOUT="${INSTALL_TIMEOUT:-1800}"
WAIT_DFU="${WAIT_DFU:-120}"
ASSUME_YES=0
DRY_RUN=0
NO_FETCH=0
NO_BOOT=0
AUTO_BOOT=0

HTTP_PID=""
LINUX_PID=""
SERVE_DIR=""
HTTP_LOG=""

die() { echo "[-] install: $*" >&2; exit 1; }
note() { echo "[*] install: $*"; }

usage() {
    cat <<'EOF'
Usage: ./install.sh [options]

Полная автоматическая установка Arch Linux ARM на iPad mini 2 Wi-Fi
(iPad4,4 / j85ap, Apple A7 0x8960).  СТИРАЕТ ВСЁ на eMMC iPad.

Options:
  -y, --yes       не спрашивать подтверждение ERASE
  --dry-run       проверить зависимости, payload и показать план, ничего не меняя
  --no-fetch      не скачивать Apple iOS 10.3.3 (14G60) компоненты (использовать
                  уже подготовленную папку firmware/)
  --wait N        ждать iPad в DFU до N секунд (по умолчанию 120)
  --timeout N     максимальное время установки на устройстве, сек (1800)
  --no-boot       не предлагать сразу загрузить установленную систему
  --boot          после установки сразу запустить scripts/boot_arch.sh
  -h, --help      эта справка

Нужны: Linux x86_64, bash, python3, curl или wget, tar, gzip, sha256sum,
lsusb (usbutils), sudo.  payload/ должен содержать release assets
(rootfs.tar.gz, boot.tar.gz, overlay.tar.gz, newgpt-*.bin, e2fs-bundle.tar.gz,
SHA256SUMS) и initramfs/installer-initramfs.cpio.gz (+ .sha256).
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -y|--yes) ASSUME_YES=1; shift ;;
            --dry-run) DRY_RUN=1; shift ;;
            --no-fetch) NO_FETCH=1; shift ;;
            --no-boot) NO_BOOT=1; shift ;;
            --boot) AUTO_BOOT=1; shift ;;
            --wait)
                [[ $# -ge 2 ]] || die "--wait требует число секунд"
                WAIT_DFU="$2"
                [[ "$WAIT_DFU" =~ ^[0-9]+$ ]] || die "--wait: ожидается целое число"
                shift 2
                ;;
            --timeout)
                [[ $# -ge 2 ]] || die "--timeout требует число секунд"
                INSTALL_TIMEOUT="$2"
                [[ "$INSTALL_TIMEOUT" =~ ^[0-9]+$ ]] || die "--timeout: ожидается целое число"
                shift 2
                ;;
            -h|--help) usage; exit 0 ;;
            *) die "неизвестный параметр: $1 (см. --help)" ;;
        esac
    done
}

cleanup() {
    if [[ -n "${HTTP_PID:-}" ]]; then
        kill "$HTTP_PID" 2>/dev/null || true
        wait "$HTTP_PID" 2>/dev/null || true
    fi
    if [[ -n "${LINUX_PID:-}" ]]; then
        kill "$LINUX_PID" 2>/dev/null || true
        wait "$LINUX_PID" 2>/dev/null || true
    fi
    if [[ -n "${SERVE_DIR:-}" && -d "$SERVE_DIR" ]]; then
        rm -rf "$SERVE_DIR"
    fi
}

check_deps() {
    local cmd missing=0
    for cmd in bash python3 tar gzip sha256sum; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            echo "[-] не найдена команда: $cmd" >&2
            missing=1
        fi
    done
    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        echo "[-] нужен curl или wget" >&2
        missing=1
    fi
    (( missing == 0 )) || die "установите недостающие зависимости"

    python3 - <<'PY' || die "нужен python3 >= 3.8"
import sys
if sys.version_info < (3, 8):
    raise SystemExit(1)
PY
    python3 -c 'import ssl, zipfile, http.server' >/dev/null 2>&1 || die "python3 установлен без стандартных модулей"

    case "$(uname -m)" in
        x86_64|amd64) : ;;
        *) die "бинарники в tools/bin собраны для x86_64 Linux, а эта машина: $(uname -m). Установите ipsw/gaster/irecovery/hBootPatcher для своей архитектуры." ;;
    esac

    local f
    for f in \
        "$ROOT_DIR/scripts/checkm8.sh" \
        "$ROOT_DIR/scripts/boot_m1n1.sh" \
        "$ROOT_DIR/scripts/fetch-firmware.sh" \
        "$ROOT_DIR/scripts/boot_arch.sh" \
        "$ROOT_DIR/tools/bin/gaster-worker" \
        "$ROOT_DIR/tools/bin/gaster" \
        "$ROOT_DIR/tools/bin/irecovery" \
        "$ROOT_DIR/tools/bin/hBootPatcher" \
        "$ROOT_DIR/tools/usb_reset_watch.py" \
        "$ROOT_DIR/m1n1/proxyclient/tools/linux.py"; do
        [[ -e "$f" ]] || die "не найден файл: $f"
    done
    for f in "$ROOT_DIR"/scripts/*.sh; do
        [[ -x "$f" ]] || chmod +x "$f" 2>/dev/null || true
    done
    for f in "$ROOT_DIR"/tools/bin/*; do
        [[ -x "$f" ]] || chmod +x "$f" 2>/dev/null || true
    done

    command -v lsusb >/dev/null 2>&1 || echo "[!] lsusb не найден (пакет usbutils); скрипт сможет работать, но диагностика USB будет беднее" >&2

    if command -v ldd >/dev/null 2>&1; then
        local tool out missing_libs=0
        for tool in tools/bin/gaster-worker tools/bin/gaster tools/bin/irecovery tools/bin/hBootPatcher; do
            out="$(ldd "$ROOT_DIR/$tool" 2>&1 || true)"
            if grep -qE 'not found|error while loading|GLIBC_[0-9.]+.*not found' <<<"$out"; then
                echo "[-] $tool не может загрузить зависимости:" >&2
                sed -n '1,6p' <<<"$out" >&2
                missing_libs=1
            fi
        done
        if (( missing_libs )); then
            cat >&2 <<'EOF'
[-] Установите runtime-библиотеки для бинарников tools/bin/*.
    Arch Linux:  sudo pacman -S --needed libusb libplist libimobiledevice-glue readline ncurses openssl systemd-libs
    Также нужны glibc >= 2.38 (Arch, Ubuntu 24.04+, Fedora 39+, Debian 13+).
    На старых дистрибутивах (Ubuntu 22.04, Debian 12) бинарники не запустятся.
EOF
            die "не хватает системных библиотек (см. сообщение выше)"
        fi
    fi

    if [[ "$DRY_RUN" -eq 0 && "${EUID:-$(id -u)}" -ne 0 ]]; then
        command -v sudo >/dev/null 2>&1 || die "нужен root или sudo"
    fi
}

verify_payload() {
    [[ -d "$PAYLOAD_DIR" ]] || die "нет каталога payload/"
    local f
    for f in SHA256SUMS rootfs.tar.gz boot.tar.gz overlay.tar.gz e2fs-bundle.tar.gz newgpt-head.bin newgpt-tail.bin; do
        [[ -f "$PAYLOAD_DIR/$f" ]] || die "в payload/ нет $f. Скачайте release assets в payload/ (см. README.md, раздел «Release assets»)."
    done
    [[ -f "$INITRAMFS" ]] || die "нет initramfs/installer-initramfs.cpio.gz (release asset)"
    [[ -f "$INITRAMFS.sha256" ]] || die "нет initramfs/installer-initramfs.cpio.gz.sha256"

    note "проверяю SHA256SUMS payload (rootfs ~1 ГБ, несколько секунд)..."
    (cd "$PAYLOAD_DIR" && sha256sum --quiet -c SHA256SUMS) || die "payload/SHA256SUMS не совпал; перекачайте assets"
    (cd "$ROOT_DIR/initramfs" && sha256sum --quiet -c installer-initramfs.cpio.gz.sha256) || die "SHA256 installer-initramfs не совпал"
    note "payload и installer initramfs проверены"
}

firmware_status() {
    local fw="$ROOT_DIR/firmware/ipad4,4_10.3.3_14G60"
    local ok=1 f
    for f in \
        "$fw/14G60__iPad4,1_2_3_4_5_6/decrypted/iBSS.ipad4b.RELEASE.bin" \
        "$fw/14G60__iPad4,1_2_3_4_5_6/decrypted/iBEC.ipad4b.RELEASE.bin" \
        "$fw/im4m/0x8960.im4m" \
        "$fw/empty_trustcache.bin"; do
        [[ -s "$f" ]] || ok=0
    done
    (( ok == 1 ))
}

print_plan() {
    cat <<EOF
[*] План установки:
    1) проверить зависимости и payload (готово)
    2) получить Apple iOS 10.3.3 (14G60): iBSS/iBEC/DeviceTree/im4m/trustcache
       -> $ROOT_DIR/firmware/ipad4,4_10.3.3_14G60/
    3) подтвердить стирание eMMC
    4) перевести iPad в DFU; checkm8.sh (профили таймингов gaster-worker) -> m1n1
    5) загрузить installer initramfs: $INITRAMFS
    6) поднять USB gadget network, раздать payload по HTTP ${HTTP_BIND}:${HTTP_PORT}
    7) устройство: GPT (16+16 МиБ) -> mkfs.ext4 p1/p2 -> rootfs (~1 ГБ) ->
       /boot -> overlay (Firefox + NetworkManager usb0) -> /swapfile 2 ГиБ ->
       проверка -> poweroff
    8) по желанию: scripts/boot_arch.sh (DFU -> m1n1 -> установленная Arch -> SSH)
    Логи: $LOG_DIR/
EOF
}

start_http_server() {
    local stage
    SERVE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ipad-installer-serve.XXXXXX")"
    for f in "$PAYLOAD_DIR"/*; do
        ln -s "$f" "$SERVE_DIR/$(basename "$f")"
    done
    mkdir -p "$SERVE_DIR/__stage__"
    for stage in host-ready waiting-host gpt mkfs rootfs boot overlay swap verify done; do
        : > "$SERVE_DIR/__stage__/$stage"
    done

    HTTP_LOG="$LOG_DIR/install-http.log"
    : > "$HTTP_LOG"

    python3 - "$HTTP_BIND" "$HTTP_PORT" <<'PY' || die "не удалось занять ${HTTP_BIND}:${HTTP_PORT} (порт занят?)"
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
try:
    s.bind((sys.argv[1], int(sys.argv[2])))
except OSError as e:
    print(e, file=sys.stderr)
    raise SystemExit(1)
s.close()
PY
    (
        cd "$SERVE_DIR"
        exec python3 -u -m http.server "$HTTP_PORT" --bind "$HTTP_BIND"
    ) > "$HTTP_LOG" 2>&1 &
    HTTP_PID=$!
    sleep 0.5
    kill -0 "$HTTP_PID" 2>/dev/null || { cat "$HTTP_LOG" >&2; die "HTTP-сервер не запустился"; }
    note "HTTP-сервер: http://${HTTP_BIND}:${HTTP_PORT}/ (pid $HTTP_PID), лог: $HTTP_LOG"
}

usb_net_if() {
    local n dev v p
    for n in /sys/class/net/*; do
        [[ -e "$n" ]] || continue
        dev="${n##*/}"
        v="$(cat "$n/device/../idVendor" 2>/dev/null || true)"
        p="$(cat "$n/device/../idProduct" 2>/dev/null || true)"
        case "$v:$p" in
            05ac:4142|0525:a4a2) echo "$dev"; return 0 ;;
        esac
    done
    return 1
}

find_ttyacm() {
    local i dev
    for i in $(seq 1 120); do
        if [[ -c /dev/ttyACM0 ]]; then echo /dev/ttyACM0; return 0; fi
        dev="$(compgen -G '/dev/ttyACM*' 2>/dev/null | head -n1 || true)"
        if [[ -n "$dev" && -c "$dev" ]]; then echo "$dev"; return 0; fi
        sleep 0.5
    done
    return 1
}

monitor_install() {
    local seen=" " stage failed elapsed=0 desc
    local -A descriptions=(
        [host-ready]="устройство на связи с HTTP-сервером"
        [waiting-host]="initramfs запущен, ждёт хост"
        [gpt]="запись GPT (16 МиБ + 16 МиБ)"
        [mkfs]="форматирование pmos_boot / pmos_root в ext4"
        [rootfs]="загрузка и распаковка rootfs (~1 ГБ, несколько минут)"
        [boot]="установка /boot (Image.gz, dtb, initramfs)"
        [overlay]="установка overlay (Firefox-профиль, NetworkManager usb0)"
        [swap]="создание и инициализация /swapfile (2 ГиБ)"
        [verify]="проверка установленной системы"
        [done]="завершение, размонтирование, poweroff"
    )

    note "ожидаю прогресс от устройства (таймаут ${INSTALL_TIMEOUT}s)..."
    while (( elapsed < INSTALL_TIMEOUT )); do
        for stage in host-ready waiting-host gpt mkfs rootfs boot overlay swap verify done; do
            if [[ "$seen" != *" $stage "* ]] && grep -q "\"GET /__stage__/$stage " "$HTTP_LOG" 2>/dev/null; then
                seen+="$stage "
                desc="${descriptions[$stage]:-$stage}"
                printf '[%4ds] %s\n' "$elapsed" "$desc"
            fi
        done

        failed="$(grep -oE '/__failed__/[A-Za-z0-9_.-]+' "$HTTP_LOG" 2>/dev/null | head -n1 || true)"
        if [[ -n "$failed" ]]; then
            echo "[-] устройство сообщило об ошибке: ${failed#/__failed__/}" >&2
            return 1
        fi
        if grep -q '"GET /__done__ ' "$HTTP_LOG" 2>/dev/null; then
            echo "[+] устройство сообщило: установка завершена"
            return 0
        fi

        if (( elapsed > 0 && elapsed % 60 == 0 )); then
            note "установка идёт... ${elapsed}s / ${INSTALL_TIMEOUT}s"
        fi
        sleep 1
        elapsed=$((elapsed + 1))

        if [[ -n "${LINUX_PID:-}" ]] && ! kill -0 "$LINUX_PID" 2>/dev/null; then
            # linux.py exited (normal after kboot).  Keep waiting for device.
            :
        fi
    done
    echo "[-] таймаут ожидания установки (${INSTALL_TIMEOUT}s)" >&2
    return 2
}

confirm_erase() {
    (( ASSUME_YES == 1 )) && return 0
    if [[ ! -t 0 ]]; then
        die "нет TTY для подтверждения; используйте --yes для неинтерактивного запуска"
    fi
    cat <<'EOF'

!!! ВНИМАНИЕ !!!
Будут СТЁРТЫ ВСЕ данные на eMMC iPad mini 2:
  - GPT будет перезаписан (pmos_boot 512M + pmos_root ~29.3G)
  - rootfs, /boot, /swapfile и все пользовательские файлы будут удалены
  - откатить это без резервной копии SHSH/полного дампа невозможно

EOF
    local ans
    read -r -p "Введите ERASE (заглавными буквами) для продолжения: " ans
    [[ "$ans" == "ERASE" ]] || die "отменено пользователем (введено не ERASE)"
}

main() {
    parse_args "$@"
    trap cleanup EXIT

    echo "=== iPad mini 2 Arch Linux ARM installer ==="
    check_deps
    verify_payload
    print_plan

    if (( DRY_RUN )); then
        if firmware_status; then
            note "dry-run: firmware/ уже подготовлена"
        else
            note "dry-run: firmware/ ещё не подготовлена — install.sh запустит scripts/fetch-firmware.sh"
        fi
        note "dry-run успешно завершён; ничего не изменено."
        exit 0
    fi

    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        note "нужен root для USB/DFU; перезапускаю через sudo..."
        exec sudo -E -- "$SCRIPT_DIR/$(basename -- "${BASH_SOURCE[0]}")" "$@"
    fi

    mkdir -p "$LOG_DIR"

    # --- firmware -----------------------------------------------------------
    if (( NO_FETCH )); then
        note "пропускаю fetch-firmware (--no-fetch)"
        [[ -s "$ROOT_DIR/firmware/ipad4,4_10.3.3_14G60/im4m/0x8960.im4m" ]] || \
            die "firmware/ не подготовлена, а указан --no-fetch"
    else
        note "подготовка Apple iOS 10.3.3 (14G60) компонентов (fetch-firmware.sh)..."
        "$ROOT_DIR/scripts/fetch-firmware.sh"
    fi

    confirm_erase

    # --- DFU -> checkm8 -> m1n1 --------------------------------------------
    note "Шаг 1/5: DFU -> checkm8 -> m1n1 (boot_m1n1.sh --wait $WAIT_DFU)"
    "$ROOT_DIR/scripts/boot_m1n1.sh" --wait "$WAIT_DFU"

    note "Шаг 2/5: ожидание USB-прокси m1n1 (/dev/ttyACM*)"
    local dev
    dev="$(find_ttyacm)" || die "не найден /dev/ttyACM* после bootx. Смотрите logs/ и dmesg | tail."
    note "m1n1 proxy: $dev"

    note "Шаг 3/5: загрузка installer initramfs через m1n1"
    local linux_log="$LOG_DIR/install-linux.log"
    set +e
    timeout 300 env \
        PYTHONPATH="$ROOT_DIR/tools/pylibs:$ROOT_DIR/m1n1/proxyclient" \
        M1N1DEVICE="$dev" M1N1TIMEOUT=10 M1N1_SKIP_PMU_RESET=1 \
        python3 -u "$ROOT_DIR/m1n1/proxyclient/tools/linux.py" \
        -b "console=tty0 console=ttySAC0,115200 earlycon loglevel=7" \
        "$ROOT_DIR/kernel/Image.gz" \
        "$ROOT_DIR/kernel/s5l8960x-j85.dtb" \
        "$INITRAMFS" > "$linux_log" 2>&1 &
    LINUX_PID=$!
    set -e
    note "linux.py запущен (pid $LINUX_PID), лог: $linux_log"

    note "Шаг 4/5: ожидание USB gadget network (05ac:4142 / 0525:a4a2)"
    local iface="" i dead_ticks=0
    for i in $(seq 1 120); do
        iface="$(usb_net_if || true)"
        [[ -n "$iface" ]] && break
        if [[ -n "${LINUX_PID:-}" ]] && ! kill -0 "$LINUX_PID" 2>/dev/null; then
            dead_ticks=$((dead_ticks + 1))
            if (( dead_ticks > 8 )); then
                break
            fi
        fi
        sleep 1
    done
    if [[ -z "$iface" ]]; then
        echo "[-] USB gadget network не появился. Последние строки $linux_log:" >&2
        tail -n 30 "$linux_log" >&2 || true
        die "не удалось загрузить installer initramfs"
    fi
    note "USB gadget network: $iface"
    ip link set "$iface" up
    ip addr replace "${HTTP_BIND}/24" dev "$iface"
    note "назначен адрес ${HTTP_BIND}/24 на $iface"

    note "Шаг 5/5: HTTP-сервер с payload и мониторинг установки"
    start_http_server

    local mon_rc=0
    monitor_install || mon_rc=$?
    if (( mon_rc != 0 )); then
        echo "[-] установка не завершилась (код $mon_rc)." >&2
        echo "    Логи: $HTTP_LOG, $linux_log, $LOG_DIR/" >&2
        if [[ -n "${LINUX_PID:-}" ]] && ! kill -0 "$LINUX_PID" 2>/dev/null; then
            tail -n 20 "$linux_log" >&2 || true
        fi
        die "см. сообщения об ошибке выше. Исправьте причину и запустите install.sh снова (iPad снова в DFU)."
    fi

    # Stop HTTP server now; device is powering off.
    if [[ -n "${HTTP_PID:-}" ]]; then
        kill "$HTTP_PID" 2>/dev/null || true
        wait "$HTTP_PID" 2>/dev/null || true
        HTTP_PID=""
    fi

    note "жду выключения iPad (USB gadget network должен исчезнуть)..."
    for i in $(seq 1 20); do
        iface="$(usb_net_if || true)"
        [[ -z "$iface" ]] && break
        sleep 1
    done

    echo
    echo "[+] УСТАНОВКА ЗАВЕРШЕНА: Arch Linux ARM + LXQt/Openbox/Onboard + Firefox + GPU/звук/камеры."
    echo "    root / пароль 1234, пользователь user / пароль 1234."
    echo "    Для загрузки установленной системы нужен повторный вход в DFU (Power+Home ~10с, отпустить Power, держать Home ~10с)."
    echo "    Команда: $ROOT_DIR/scripts/boot_arch.sh"

    if (( NO_BOOT == 1 )); then
        return 0
    fi
    if (( AUTO_BOOT == 1 )); then
        note "запускаю boot_arch.sh (переведите iPad в DFU)..."
        exec "$ROOT_DIR/scripts/boot_arch.sh" --wait "$WAIT_DFU"
    fi
    if [[ -t 0 ]] && (( ASSUME_YES == 0 )); then
        local ans
        read -r -p "Загрузить установленную систему сейчас? Переведите iPad в DFU и нажмите Y (y/N): " ans
        if [[ "$ans" =~ ^[Yy]$ ]]; then
            "$ROOT_DIR/scripts/boot_arch.sh" --wait "$WAIT_DFU"
        fi
    fi
}

main "$@"
