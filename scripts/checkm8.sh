#!/usr/bin/env bash
# checkm8 (A7 / s5l8960x) wrapper for gaster-worker.
#
# gaster-worker already retries RESET/SETUP on its own (with ORCHARD_GASTER_*
# timing knobs).  This wrapper adds:
#   * a timing-profile table (the first profile is the proven 5/0/5 one),
#   * persistence of the winning profile in ~/.config/ipad-mini2-installer/timing.env,
#   * per-attempt logs and the USB port-reset watcher for every attempt,
#   * strict verification that the device really reports PWND:[gaster],
#   * safe stop on PATCH failure (rc=4) instead of hammering the device.
#
# Requires root for real USB access (the caller normally runs as root).

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"

GASTER_WORKER="${CHECKM8_GASTER_WORKER:-${GASTER_WORKER:-$ROOT_DIR/tools/bin/gaster-worker}}"
IRECOVERY="${CHECKM8_IRECOVERY:-${IRECOVERY:-$ROOT_DIR/tools/bin/irecovery}}"
USB_WATCH="${CHECKM8_USB_WATCH:-$ROOT_DIR/tools/usb_reset_watch.py}"
LOG_DIR="${CHECKM8_LOG_DIR:-$ROOT_DIR/logs}"
if [[ -n "${CHECKM8_TIMING_ENV:-}" ]]; then
    TIMING_ENV="$CHECKM8_TIMING_ENV"
else
    _cfg_home="${XDG_CONFIG_HOME:-}"
    if [[ -z "$_cfg_home" ]]; then
        _cfg_home="${HOME:-/root}/.config"
        if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
            _sudo_home="$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)"
            [[ -n "$_sudo_home" ]] && _cfg_home="$_sudo_home/.config"
        fi
    fi
    TIMING_ENV="$_cfg_home/ipad-mini2-installer/timing.env"
fi

ATTEMPT_TIMEOUT="${GASTER_PWN_TIMEOUT:-120}"
PWND_RECONNECT_TIMEOUT="${PWND_RECONNECT_TIMEOUT:-20}"
DRY_RUN=0
LIST_ONLY=0
ALERTS="${CHECKM8_ALERTS:-1}"
NO_SUDO="${CHECKM8_NO_SUDO:-0}"
TRACE="${CHECKM8_TRACE:-0}"

# label usb_timeout_ms abort_min_ms abort_max_ms abort_raise
# The first entry MUST stay the proven profile from the successful device boot.
PROFILES=(
    "proven-5-0-5 5 0 5 false"
    "usb-10 10 0 10 false"
    "usb-20 20 0 20 false"
    "raise-5 5 0 5 true"
    "usb-10-raise 10 0 10 true"
    "usb-20-raise 20 0 20 true"
    "abort-window-20-5 20 5 20 true"
    "usb-50 50 0 50 false"
)

die() {
    echo "[-] checkm8: $*" >&2
    exit 1
}

note() {
    echo "[*] checkm8: $*"
}

usage() {
    cat <<'EOF'
Usage: scripts/checkm8.sh [options]

Pwns an Apple A7 (CPID 0x8960, iPad mini 2 / iPad4,4) in DFU using
gaster-worker.  Tries the proven timing profile first, then a table of
adaptive timing variants.  The first profile that yields PWND:[gaster] is
saved to ~/.config/ipad-mini2-installer/timing.env and tried first later.

Options:
  --dry-run        print the profiles/commands without touching USB
  --list-profiles  print the timing table and exit
  --timeout N      per-attempt gaster-worker timeout in seconds (default 120)
  -h, --help       this help

Environment:
  GASTER_PWN_TIMEOUT   same as --timeout
  CHECKM8_TIMING_ENV   override timing.env path (useful for testing)
  CHECKM8_LOG_DIR      override log directory
  CHECKM8_NO_SUDO=1    do not re-exec through sudo (used by tests)
  CHECKM8_ALERTS=0     disable desktop notification/sound alerts
  CHECKM8_TRACE=1      write ORCHARD_GASTER_TRACE files per attempt

Exit codes:
  0  device is pwned (PWND:[gaster])
  3  device left DFU / disappeared and needs to be put into DFU again
  4  PATCH failed after 3 RESET attempts; re-enter DFU before retrying
  1  other error / all timing profiles failed
EOF
}

parse_args() {
    while (($#)); do
        case "$1" in
            --dry-run) DRY_RUN=1; shift ;;
            --list-profiles) LIST_ONLY=1; shift ;;
            --timeout)
                [[ $# -ge 2 ]] || die "--timeout requires a number"
                ATTEMPT_TIMEOUT="$2"
                shift 2
                ;;
            -h|--help) usage; exit 0 ;;
            *) die "unknown argument: $1 (see --help)" ;;
        esac
    done
    [[ "$ATTEMPT_TIMEOUT" =~ ^[0-9]+$ ]] && (( ATTEMPT_TIMEOUT >= 1 )) || die "timeout must be a positive integer"
}

validate_profile() {
    local label="$1" usb="$2" amin="$3" amax="$4" raise="$5"
    [[ "$usb" =~ ^[0-9]+$ && "$amin" =~ ^[0-9]+$ && "$amax" =~ ^[0-9]+$ ]] || return 1
    (( usb >= 1 && usb <= 1000 )) || return 1
    (( amin <= amax && amax <= usb )) || return 1
    [[ "$raise" == "true" || "$raise" == "false" ]] || return 1
}

# Print the ordered candidate list.  A saved profile goes first; duplicates
# from the built-in table are skipped.
candidate_profiles() {
    local saved=""
    if [[ -f "$TIMING_ENV" ]]; then
        saved="$(awk -F= '
            /^[A-Z_]+=/ {
                k=$1; v=substr($0, index($0, "=") + 1);
                gsub(/^[ \t]+|[ \t\r]+$/, "", v);
                val[k]=v
            }
            END {
                if (val["USB_TIMEOUT"] != "" && val["ABORT_MIN"] != "" && val["ABORT_MAX"] != "" && val["ABORT_RAISE"] != "") {
                    lbl = (val["LABEL"] != "" ? val["LABEL"] : "saved")
                    printf "%s %s %s %s %s\n", lbl, val["USB_TIMEOUT"], val["ABORT_MIN"], val["ABORT_MAX"], val["ABORT_RAISE"]
                }
            }' "$TIMING_ENV")"
    fi

    local label usb amin amax raise saved_ok=0 sl="" su="" sa="" sx="" entry
    if [[ -n "$saved" ]]; then
        read -r label usb amin amax raise <<<"$saved"
        if validate_profile "$label" "$usb" "$amin" "$amax" "$raise"; then
            saved_ok=1
            printf '%s %s %s %s %s\n' "$label" "$usb" "$amin" "$amax" "$raise"
            sl="$usb"; su="$amin"; sa="$amax"; sx="$raise"
        fi
    fi
    for entry in "${PROFILES[@]}"; do
        [[ -n "$entry" ]] || continue
        read -r label usb amin amax raise <<<"$entry"
        if (( saved_ok )) && [[ "$usb $amin $amax $raise" == "$sl $su $sa $sx" ]]; then
            continue
        fi
        printf '%s %s %s %s %s\n' "$label" "$usb" "$amin" "$amax" "$raise"
    done
}

save_profile() {
    local label="$1" usb="$2" amin="$3" amax="$4" raise="$5"
    local dir
    dir="$(dirname -- "$TIMING_ENV")"
    mkdir -p "$dir"
    local tmp="$TIMING_ENV.tmp.$$"
    cat > "$tmp" <<EOF
# Saved by ipad-mini2-archlinux-installer/scripts/checkm8.sh
# Winning gaster-worker timing profile: $label
LABEL=$label
USB_TIMEOUT=$usb
ABORT_MIN=$amin
ABORT_MAX=$amax
ABORT_RAISE=$raise
EOF
    mv -f "$tmp" "$TIMING_ENV"
    note "saved winning timing profile '$label' to $TIMING_ENV"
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

device_is_pwned() {
    [[ "$DRY_RUN" -eq 0 ]] || return 1
    timeout 2 "$IRECOVERY" -q 2>/dev/null | grep -qE 'PWND:.*(gaster|checkm8)'
}

wait_for_pwned() {
    local tries="${1:-20}" i=0
    while (( i < tries )); do
        if device_is_pwned; then
            return 0
        fi
        sleep 0.5
        i=$((i + 1))
    done
    return 1
}

dfu_instructions() {
    cat >&2 <<'EOF'

Переведите iPad в DFU заново:
  1. Отключите кабель USB.
  2. Зажмите Power + Home и держите 10 секунд.
  3. Отпустите Power, Home держите ещё ~10 секунд.
  4. Подключите кабель к компьютеру (устройство должно быть 05ac:1227).
  5. Запустите установку/загрузку снова.

Не отключайте кабель во время SPRAY/PATCH — USB-порт перезагрузится сам.
EOF
}

alert_pre_patch() {
    (( ALERTS )) || return 0
    local sound="/usr/share/sounds/freedesktop/stereo/bell.oga"
    echo "[!] Stage: SPRAY — сейчас будет PATCH, кабель не отключайте." >&2
    (
        if command -v notify-send >/dev/null 2>&1; then
            notify-send -u normal -t 5000 "checkm8: готовься" \
                "Сейчас будет PATCH — кабель не отключайте." 2>/dev/null || true
        fi
        if command -v pw-play >/dev/null 2>&1 && [[ -f "$sound" ]]; then
            pw-play "$sound" 2>/dev/null || true
        fi
    ) >/dev/null 2>&1 &
}

alert_patched() {
    (( ALERTS )) || return 0
    local sound="/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga"
    echo "[!!!] PATCH ПРИМЕНЁН — кабель не вынимайте: жду автоматический USB port reset." >&2
    (
        local old_vol=""
        if command -v notify-send >/dev/null 2>&1; then
            notify-send -u critical -t 15000 "checkm8: PATCH выполнен" \
                "Кабель не отключайте. USB watcher сам восстановит порт." 2>/dev/null || true
        fi
        if command -v pw-play >/dev/null 2>&1 && [[ -f "$sound" ]]; then
            if command -v wpctl >/dev/null 2>&1; then
                old_vol="$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null | awk '{print $2}' || true)"
                wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.90 2>/dev/null || true
            fi
            pw-play --volume=1.0 "$sound" 2>/dev/null || true
            sleep 7
            if [[ -n "$old_vol" ]]; then
                wpctl set-volume @DEFAULT_AUDIO_SINK@ "$old_vol" 2>/dev/null || true
            fi
        elif command -v paplay >/dev/null 2>&1 && [[ -f "$sound" ]]; then
            paplay "$sound" 2>/dev/null || true
        fi
    ) >/dev/null 2>&1 &
}

run_attempt() {
    local n="$1" label="$2" usb="$3" amin="$4" amax="$5" raise="$6"
    local ecid="$7" cpid="$8" bdid="$9"
    local log="$LOG_DIR/checkm8-attempt-$n.log"
    local trace_file=""
    local summary="$LOG_DIR/checkm8-summary.log"

    : > "$log"
    {
        echo "attempt=$n profile=$label usb_timeout=$usb abort_min=$amin abort_max=$amax abort_raise=$raise timeout=${ATTEMPT_TIMEOUT}s"
    } >> "$summary"

    local -a worker_cmd=(timeout --foreground $((ATTEMPT_TIMEOUT + 5)))
    if command -v stdbuf >/dev/null 2>&1; then
        worker_cmd+=(stdbuf -oL -eL)
    fi
    worker_cmd+=("$GASTER_WORKER" pwn "$ecid" "$cpid" "$bdid" "$ATTEMPT_TIMEOUT" -)

    export ORCHARD_GASTER_USB_TIMEOUT="$usb"
    export ORCHARD_GASTER_ABORT_MIN="$amin"
    export ORCHARD_GASTER_ABORT_MAX="$amax"
    if [[ "$raise" == "true" ]]; then
        export ORCHARD_GASTER_ABORT_RAISE=true
    else
        unset ORCHARD_GASTER_ABORT_RAISE || true
    fi
    if (( TRACE )); then
        trace_file="$LOG_DIR/checkm8-attempt-$n.trace"
        export ORCHARD_GASTER_TRACE="$trace_file"
    else
        unset ORCHARD_GASTER_TRACE || true
    fi

    "${worker_cmd[@]}" > "$log" 2>&1 &
    local wpid=$!
    python3 "$USB_WATCH" --log "$log" --pid "$wpid" >/dev/null 2>&1 &
    local watch_pid=$!

    local line
    while IFS= read -r line; do
        printf '%s\n' "$line"
        if [[ "$line" == *"Stage: SPRAY"* ]]; then
            alert_pre_patch
        fi
        if [[ "$line" == *"Stage: PATCH"* ]]; then
            alert_patched
        fi
    done < <(tail -n +1 -f --pid="$wpid" "$log" 2>/dev/null || true)

    local rc=0
    wait "$wpid" || rc=$?
    kill "$watch_pid" 2>/dev/null || true
    wait "$watch_pid" 2>/dev/null || true

    echo "attempt=$n profile=$label rc=$rc log=$log${trace_file:+ trace=$trace_file}" >> "$summary"
    return "$rc"
}

main() {
    parse_args "$@"

    if (( LIST_ONLY )); then
        echo "Timing profiles (label usb_timeout_ms abort_min_ms abort_max_ms abort_raise):"
        candidate_profiles
        exit 0
    fi

    if (( DRY_RUN )); then
        note "dry-run: profiles that would be tried:"
        local l u a b r
        while read -r l u a b r; do
            printf '  - profile=%s ORCHARD_GASTER_USB_TIMEOUT=%s ORCHARD_GASTER_ABORT_MIN=%s ORCHARD_GASTER_ABORT_MAX=%s ORCHARD_GASTER_ABORT_RAISE=%s\n' \
                "$l" "$u" "$a" "$b" "$r"
        done < <(candidate_profiles)
        note "timeout per attempt: ${ATTEMPT_TIMEOUT}s; timing.env: $TIMING_ENV"
        exit 0
    fi

    if (( EUID != 0 )) && [[ "$NO_SUDO" != "1" ]]; then
        if command -v sudo >/dev/null 2>&1; then
            note "root is required for USB DFU; re-executing through sudo..."
            exec sudo -E -- "$0" "$@"
        fi
        die "root is required for USB DFU (or set CHECKM8_NO_SUDO=1 only for mock tests)"
    fi

    [[ -x "$GASTER_WORKER" ]] || die "gaster-worker not found/executable: $GASTER_WORKER"
    [[ -x "$IRECOVERY" ]] || die "irecovery not found/executable: $IRECOVERY"
    [[ -f "$USB_WATCH" ]] || die "USB reset watcher not found: $USB_WATCH"
    command -v python3 >/dev/null 2>&1 || die "python3 not found (needed for usb_reset_watch.py)"

    mkdir -p "$LOG_DIR"
    local summary="$LOG_DIR/checkm8-summary.log"
    {
        echo "===== checkm8 run $(date -u '+%Y-%m-%dT%H:%M:%SZ') ====="
    } >> "$summary"

    if device_is_pwned; then
        note "device is already pwned (PWND:[gaster]); nothing to do"
        exit 0
    fi

    local identity ecid cpid bdid cpid_norm
    identity="$(device_identity)" || {
        echo "[-] irecovery -q did not return ECID/CPID/BDID." >&2
        dfu_instructions
        exit 3
    }
    read -r ecid cpid bdid <<<"$identity"
    cpid_norm="${cpid#0x}"; cpid_norm="${cpid_norm#0X}"
    cpid_norm="$(tr '[:upper:]' '[:lower:]' <<<"$cpid_norm")"
    [[ "$cpid_norm" == "8960" ]] || die "wrong CPID: $cpid (expected 0x8960, Apple A7). Stopped."
    note "device: ECID=$ecid CPID=$cpid BDID=$bdid"

    local -a candidates=()
    while IFS= read -r line; do
        [[ -n "$line" ]] && candidates+=("$line")
    done < <(candidate_profiles)
    (( ${#candidates[@]} > 0 )) || die "no timing profiles configured"

    local n=0 line label usb amin amax raise rc
    for line in "${candidates[@]}"; do
        n=$((n + 1))
        read -r label usb amin amax raise <<<"$line"
        note "attempt $n/${#candidates[@]}: profile '$label' (usb_timeout=${usb}ms, abort=${amin}..${amax}ms, raise=$raise), timeout=${ATTEMPT_TIMEOUT}s"

        if ! timeout 2 "$IRECOVERY" -q >/dev/null 2>&1; then
            note "device is no longer visible in DFU"
            dfu_instructions
            exit 3
        fi

        rc=0
        run_attempt "$n" "$label" "$usb" "$amin" "$amax" "$raise" "$ecid" "$cpid" "$bdid" || rc=$?
        note "attempt $n finished with rc=$rc (log: $LOG_DIR/checkm8-attempt-$n.log)"

        if (( rc == 0 )); then
            if wait_for_pwned "$PWND_RECONNECT_TIMEOUT"; then
                save_profile "$label" "$usb" "$amin" "$amax" "$raise"
                note "SUCCESS: PWND:[gaster] confirmed (profile '$label')"
                exit 0
            fi
            note "worker returned 0 but PWND:[gaster] was not confirmed"
        fi

        case "$rc" in
            4)
                echo "[-] PATCH failed after 3 RESET attempts (rc=4)." >&2
                echo "[-] Stopping instead of hammering the device with more profiles." >&2
                dfu_instructions
                exit 4
                ;;
            3)
                echo "[-] Device left DFU (rc=3)." >&2
                dfu_instructions
                exit 3
                ;;
            124|142)
                note "gaster-worker timed out (rc=$rc)"
                if ! timeout 2 "$IRECOVERY" -q >/dev/null 2>&1; then
                    dfu_instructions
                    exit 3
                fi
                ;;
        esac
        if device_is_pwned; then
            save_profile "$label" "$usb" "$amin" "$amax" "$raise"
            note "SUCCESS: device is pwned (profile '$label')"
            exit 0
        fi
    done

    echo "[-] All ${#candidates[@]} timing profiles failed; see $summary and $LOG_DIR/checkm8-attempt-*.log" >&2
    dfu_instructions
    exit 1
}

main "$@"
