#!/usr/bin/env bash
# Launch m1n1 on iPad mini 2 Wi-Fi (iPad4,4 / j85ap / Apple A7 s5l8960x).
#
# Flow: DFU -> checkm8.sh (gaster-worker + USB watcher + timing profiles)
#       -> patched iBSS/iBEC -> RestoreDeviceTree/TrustCache/KernelCache
#       (m1n1-idevice.macho + monitor-stub.macho) -> irecovery bootx.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"

FW_DIR="${M1N1_FW_DIR:-$ROOT_DIR/firmware/ipad4,4_10.3.3_14G60}"
FW_PKG="$FW_DIR/14G60__iPad4,1_2_3_4_5_6"
FW_DEC="$FW_PKG/decrypted"
CACHE_DIR="$FW_DIR/cache"
IM4M="$FW_DIR/im4m/0x8960.im4m"
TRUSTCACHE="${M1N1_TRUSTCACHE:-$FW_DIR/empty_trustcache.bin}"

GASTER="$ROOT_DIR/tools/bin/gaster"
IRECOVERY="${M1N1_IRECOVERY:-$ROOT_DIR/tools/bin/irecovery}"
IPSW="${M1N1_IPSW:-$ROOT_DIR/tools/bin/ipsw}"
HBOOTPATCHER="$ROOT_DIR/tools/bin/hBootPatcher"
M1N1="${M1N1_PAYLOAD:-$ROOT_DIR/m1n1/build/m1n1-idevice.macho}"
MONITOR="${M1N1_MONITOR:-$ROOT_DIR/m1n1/build/monitor-stub.macho}"
LOG_DIR="${M1N1_LOG_DIR:-$ROOT_DIR/logs}"

IBSS_SRC="$FW_DEC/iBSS.ipad4b.RELEASE.bin"
IBEC_SRC="$FW_DEC/iBEC.ipad4b.RELEASE.bin"
DT_SRC="$FW_PKG/Firmware/all_flash/DeviceTree.j85ap.im4p"

IBSS_PATCHED="$CACHE_DIR/iBSS_iPad4,4.patched.bin"
IBEC_PATCHED="$CACHE_DIR/iBEC_iPad4,4.patched.bin"
IBSS_IMG4="$CACHE_DIR/iBSS_iPad4,4.img4"
IBEC_IMG4="$CACHE_DIR/iBEC_iPad4,4.img4"
DT_RAW="$CACHE_DIR/DeviceTree_j85ap.bin"
DT_IMG4="$CACHE_DIR/RestoreDeviceTree_iPad4,4.img4"
TC_IMG4="$CACHE_DIR/RestoreTrustCache_iPad4,4.img4"
RKC_IMG4="$CACHE_DIR/RestoreKernelCache_iPad4,4.img4"

MODE="boot"
DRY_RUN=0
WAIT_DFU=30
DO_PWN=1
FORCE_PREP=0
GASTER_PWN_TIMEOUT="${GASTER_PWN_TIMEOUT:-120}"

usage() {
    cat <<'EOF'
Usage: scripts/boot_m1n1.sh [options]

Запускает m1n1 (HoolockLinux, idevice) на iPad mini 2 Wi-Fi (iPad4,4 / j85ap, CPID 0x8960).

Options:
  --prep        только собрать/пересобрать firmware/cache/*.img4 и выйти
  --dry-run     проверить файлы и показать команды, не трогая USB-устройство
  --wait N      ждать DFU до N секунд (по умолчанию 30)
  --no-pwn      не запускать checkm8 (устройство уже в pwned DFU)
  -h, --help    показать эту справку

По умолчанию скрипт перезапускается через sudo, если не запущен от root
(для доступа к USB DFU). Для отключения: M1N1_NO_SUDO=1 scripts/boot_m1n1.sh ...
Таймаут checkm8 на один профиль: GASTER_PWN_TIMEOUT=120 scripts/boot_m1n1.sh.

Перед запуском переведите iPad в DFU: подключите USB-кабель, зажмите
Power+Home на 10 секунд, отпустите Power, продолжайте держать Home ещё ~10 секунд.
EOF
}

die() {
    echo "[-] $*" >&2
    exit 1
}

note() {
    echo "[*] $*"
}

run() {
    if (( DRY_RUN )); then
        printf '  +'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

device_identity() {
    local info="" i ecid cpid bdid
    for i in 1 2 3 4 5 6 7 8 9 10; do
        info="$(timeout 2 "$IRECOVERY" -q 2>/dev/null || true)"
        if [[ "$info" == *"ECID:"* && "$info" == *"CPID:"* && "$info" == *"BDID:"* ]]; then
            break
        fi
        sleep 0.2
    done
    ecid="$(sed -n 's/^ECID: *//p' <<<"$info" | tr -d '\r' | head -n1)"
    cpid="$(sed -n 's/^CPID: *//p' <<<"$info" | tr -d '\r' | head -n1)"
    bdid="$(sed -n 's/^BDID: *//p' <<<"$info" | tr -d '\r' | head -n1)"
    [[ "$ecid" =~ ^(0x)?[0-9A-Fa-f]+$ ]] || return 1
    [[ "$cpid" =~ ^(0x)?[0-9A-Fa-f]+$ ]] || return 1
    [[ "$bdid" =~ ^(0x)?[0-9A-Fa-f]+$ ]] || return 1
    printf '%s %s %s\n' "$ecid" "$cpid" "$bdid"
}

run_pwn() {
    if (( DRY_RUN )); then
        printf '  + %q --timeout %q\n' "$SCRIPT_DIR/checkm8.sh" "$GASTER_PWN_TIMEOUT"
        return 0
    fi

    local identity ecid cpid bdid cpid_norm
    identity="$(device_identity)" || die "irecovery -q не вернул ECID/CPID/BDID (нужен DFU 05ac:1227)"
    read -r ecid cpid bdid <<<"$identity"
    cpid_norm="${cpid#0x}"; cpid_norm="${cpid_norm#0X}"
    cpid_norm="$(tr '[:upper:]' '[:lower:]' <<<"$cpid_norm")"
    [[ "$cpid_norm" == "8960" ]] || die "Неверный CPID: $cpid (ожидается 0x8960, Apple A7). Остановлено."
    note "checkm8: ECID=$ecid CPID=$cpid BDID=$bdid"

    local rc=0
    "$SCRIPT_DIR/checkm8.sh" --timeout "$GASTER_PWN_TIMEOUT" || rc=$?
    if (( rc != 0 )); then
        echo "[-] checkm8 завершился с ошибкой (код $rc)." >&2
        if command -v lsusb >/dev/null 2>&1; then
            echo "[-] Устройства Apple на USB сейчас:" >&2
            lsusb 2>/dev/null | grep '05ac:' >&2 || echo "    (нет устройств 05ac:*)" >&2
        fi
        exit "$rc"
    fi
}

device_is_pwned() {
    timeout 2 "$IRECOVERY" -q 2>/dev/null | grep -qE 'PWND:.*(gaster|checkm8)'
}

require_file() {
    [[ -f "$1" ]] || die "Не найден файл: $1"
}

require_exec() {
    [[ -x "$1" ]] || die "Не найден исполняемый файл: $1"
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --prep)
                MODE="prep"
                FORCE_PREP=1
                shift
                ;;
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            --wait)
                [[ $# -ge 2 ]] || die "--wait требует число секунд"
                WAIT_DFU="$2"
                [[ "$WAIT_DFU" =~ ^[0-9]+$ ]] || die "--wait: ожидается целое число"
                shift 2
                ;;
            --no-pwn)
                DO_PWN=0
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "Неизвестный параметр: $1 (см. --help)"
                ;;
        esac
    done
}

check_tools() {
    require_exec "$GASTER"
    require_exec "$IRECOVERY"
    require_file "$SCRIPT_DIR/checkm8.sh"
    if [[ "$MODE" == "prep" || ! -f "$RKC_IMG4" || ! -f "$IBSS_IMG4" || ! -f "$IBEC_IMG4" || ! -f "$DT_IMG4" || ! -f "$TC_IMG4" ]]; then
        require_exec "$IPSW"
    fi
    if [[ "$MODE" == "prep" || "$FORCE_PREP" -eq 1 || ! -f "$IBSS_IMG4" || ! -f "$IBEC_IMG4" ]]; then
        require_exec "$HBOOTPATCHER"
    fi
    require_file "$M1N1"
    require_file "$MONITOR"
}

check_sources() {
    require_file "$IM4M"
    require_file "$TRUSTCACHE"
    require_file "$IBSS_SRC"
    require_file "$IBEC_SRC"
    require_file "$DT_SRC"
}

build_ibss_ibec() {
    note "Патчу iBSS/iBEC (hBootPatcher -airs) и упаковываю в IMG4"
    run "$HBOOTPATCHER" -airs "$IBSS_SRC" "$IBSS_PATCHED"
    run "$IPSW" img4 create --input "$IBSS_PATCHED" --type ibss --im4m "$IM4M" --output "$IBSS_IMG4"
    run "$HBOOTPATCHER" -airs "$IBEC_SRC" "$IBEC_PATCHED"
    run "$IPSW" img4 create --input "$IBEC_PATCHED" --type ibec --im4m "$IM4M" --output "$IBEC_IMG4"
}

build_dt() {
    note "Извлекаю DeviceTree.j85ap и упаковываю как RestoreDeviceTree"
    run "$IPSW" img4 im4p extract -o "$DT_RAW" "$DT_SRC"
    run "$IPSW" img4 create --input "$DT_RAW" --type rdtr --im4m "$IM4M" --output "$DT_IMG4"
}

build_trustcache() {
    note "Упаковываю пустой RestoreTrustCache"
    run "$IPSW" img4 create --input "$TRUSTCACHE" --type rtsc --im4m "$IM4M" --output "$TC_IMG4"
}

build_kernelcache() {
    note "Упаковываю m1n1-idevice.macho + monitor-stub.macho как RestoreKernelCache (LZSS)"
    run "$IPSW" img4 create --input "$M1N1" --type rkrn --extra "$MONITOR" --compress lzss \
        --im4m "$IM4M" --output "$RKC_IMG4"
}

prepare_all() {
    mkdir -p "$CACHE_DIR"
    build_ibss_ibec
    build_dt
    build_trustcache
    build_kernelcache
    if (( ! DRY_RUN )); then
        require_file "$IBSS_IMG4"
        require_file "$IBEC_IMG4"
        require_file "$DT_IMG4"
        require_file "$TC_IMG4"
        require_file "$RKC_IMG4"
    fi
}

ensure_artifacts() {
    check_sources
    mkdir -p "$CACHE_DIR"

    if (( FORCE_PREP )); then
        build_ibss_ibec
    else
        if [[ ! -f "$IBSS_IMG4" || ! -f "$IBEC_IMG4" ]]; then
            build_ibss_ibec
        else
            note "Использую готовые iBSS/iBEC: $IBSS_IMG4, $IBEC_IMG4"
        fi
    fi

    if (( FORCE_PREP )) || [[ ! -f "$DT_IMG4" ]]; then
        build_dt
    else
        note "Использую готовый RestoreDeviceTree: $DT_IMG4"
    fi

    if (( FORCE_PREP )) || [[ ! -f "$TC_IMG4" ]]; then
        build_trustcache
    else
        note "Использую готовый RestoreTrustCache: $TC_IMG4"
    fi

    # Always rebuild rkrn so the current m1n1-idevice.macho gets packed.
    build_kernelcache

    if (( ! DRY_RUN )); then
        require_file "$IBSS_IMG4"
        require_file "$IBEC_IMG4"
        require_file "$DT_IMG4"
        require_file "$TC_IMG4"
        require_file "$RKC_IMG4"
    fi
}

dfu_present() {
    if command -v lsusb >/dev/null 2>&1; then
        lsusb 2>/dev/null | grep -qE '05ac:1227'
    else
        "$IRECOVERY" -m 2>/dev/null | grep -qi 'DFU'
    fi
}

wait_for_dfu() {
    local elapsed=0
    if dfu_present; then
        note "DFU-устройство 05ac:1227 обнаружено"
        return 0
    fi

    if (( WAIT_DFU == 0 )); then
        die "iPad не в DFU. Переведите устройство в DFU (Power+Home) и повторите."
    fi

    note "Жду iPad в DFU (05ac:1227) до ${WAIT_DFU}s... Переведите iPad в DFU."
    while (( elapsed < WAIT_DFU )); do
        sleep 1
        elapsed=$((elapsed + 1))
        if dfu_present; then
            note "DFU-устройство 05ac:1227 обнаружено"
            return 0
        fi
    done

    if command -v lsusb >/dev/null 2>&1; then
        echo "[-] Текущие устройства Apple на USB:" >&2
        lsusb 2>/dev/null | grep '05ac:' >&2 || echo "    (нет устройств 05ac:*)" >&2
    fi
    die "DFU не найден за ${WAIT_DFU}s. Нужен режим DFU (05ac:1227), а не обычный режим (05ac:12ab)."
}

check_device() {
    local info cpid model i
    info=""
    for i in 1 2 3 4 5 6 7 8 9 10; do
        info="$(timeout 2 "$IRECOVERY" -q 2>/dev/null || true)"
        if grep -q '^CPID:' <<<"$info"; then
            break
        fi
        sleep 0.2
    done

    cpid="$(sed -n 's/^CPID: *//p' <<<"$info" | tr -d '\r' | head -n1)"
    model="$(sed -n 's/^MODEL: *//p' <<<"$info" | tr -d '\r' | head -n1)"

    if [[ -z "$cpid" ]]; then
        echo "$info" >&2
        die "irecovery -q не вернул CPID. Устройство не в pwned DFU или нет доступа к USB."
    fi
    if [[ ! "$cpid" =~ ^(0x)?8960$ ]]; then
        die "Неверный CPID: $cpid (ожидается 0x8960, Apple A7). Остановлено для безопасности."
    fi
    note "Устройство: CPID=$cpid MODEL=${model:-unknown}"
    if [[ -n "$model" && "$model" != "iPad4,4" && "$model" != "j85ap" ]]; then
        echo "[!] MODEL=$model не совпадает с iPad4,4/j85ap; образы собраны для j85ap." >&2
    fi
}

wait_for_pwned_reconnect() {
    local elapsed=0 reconnect_timeout="${PWND_RECONNECT_TIMEOUT:-30}"
    echo "[*] Жду pwned DFU (PWND:[gaster]) до ${reconnect_timeout}s..." >&2
    while (( elapsed < reconnect_timeout )); do
        if device_is_pwned; then
            note "Устройство снова на USB в pwned DFU"
            return 0
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    return 1
}

boot_device() {
    if (( DRY_RUN )); then
        note "Dry-run: пропускаю ожидание DFU (реальный запуск ждёт 05ac:1227)"
    else
        wait_for_dfu
    fi

    if (( DO_PWN )); then
        if (( ! DRY_RUN )) && device_is_pwned; then
            note "Устройство уже в pwned DFU (PWND:[gaster]); пропускаю checkm8"
        else
            local rc=0
            note "Pwn DFU через checkm8.sh (A7 CPID 0x8960, таймаут ${GASTER_PWN_TIMEOUT}s на профиль)"
            note "A7: после PATCH кабель не вынимайте; USB port reset выполняется автоматически."
            run_pwn || rc=$?
            if (( rc != 0 )); then
                exit "$rc"
            fi
            if (( ! DRY_RUN )); then
                if ! device_is_pwned; then
                    if ! wait_for_pwned_reconnect; then
                        die "checkm8 завершился, но pwned DFU (PWND:[gaster]) не появился. Проверьте logs/checkm8-*.log и lsusb."
                    fi
                fi
            fi
        fi
    else
        note "Пропускаю checkm8 (--no-pwn)"
    fi

    note "Проверяю CPID через irecovery -q"
    if (( DRY_RUN )); then
        printf '  + %q -q  # ожидается CPID: 0x8960, MODEL: iPad4,4/j85ap\n' "$IRECOVERY"
    else
        check_device
    fi

    note "Сбрасываю DFU-состояние (gaster reset)"
    run "$GASTER" reset
    run sleep 1

    note "Отправляю iBSS"
    run "$IRECOVERY" -f "$IBSS_IMG4"
    note "iBSS отправлен; жду переподключения"
    run sleep 2

    note "Отправляю iBEC"
    run "$IRECOVERY" -f "$IBEC_IMG4"
    note "iBEC отправлен; жду переподключения"
    run sleep 2

    note "Отправляю RestoreDeviceTree и активирую devicetree"
    run "$IRECOVERY" -f "$DT_IMG4"
    run "$IRECOVERY" -c devicetree

    note "Отправляю RestoreTrustCache и включаю firmware"
    run "$IRECOVERY" -f "$TC_IMG4"
    run "$IRECOVERY" -c firmware

    note "Отправляю RestoreKernelCache (m1n1 + monitor-stub) и запускаю bootx"
    run "$IRECOVERY" -f "$RKC_IMG4"
    run "$IRECOVERY" -c bootx

    if (( DRY_RUN )); then
        note "Dry-run завершён; устройство не изменялось."
        return 0
    fi

    echo
    note "bootx отправлен. m1n1 должен запуститься и перейти в USB proxy (CDC ACM)."
    echo "    Проверьте устройство: ls -l /dev/ttyACM*"
    echo "    Если порт ещё не появился, подождите 1-2 секунды и проверьте dmesg | tail."
    echo "    Для повторного запуска после сбоя снова переведите iPad в DFU."
}

main() {
    parse_args "$@"
    check_tools

    if [[ "$MODE" == "prep" ]]; then
        check_sources
        prepare_all
        note "Готово. Артефакты в $CACHE_DIR"
        exit 0
    fi

    if (( DRY_RUN == 0 )) && [[ "${EUID:-$(id -u)}" -ne 0 && "${M1N1_NO_SUDO:-0}" != "1" ]]; then
        if command -v sudo >/dev/null 2>&1; then
            note "Для USB DFU нужен root; перезапускаю скрипт через sudo..."
            exec sudo -E -- "$SCRIPT_DIR/$(basename -- "${BASH_SOURCE[0]}")" "$@"
        else
            die "Нет sudo и нет root. Запустите скрипт от root."
        fi
    fi

    if [[ "$MODE" != "prep" && "$DRY_RUN" -eq 0 ]]; then
        mkdir -p "$LOG_DIR"
    fi

    ensure_artifacts
    boot_device
}

main "$@"
