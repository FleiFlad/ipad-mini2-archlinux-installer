#!/bin/sh
# Auto-rotate iPad display and touchscreen only (external pointer/mouse is never touched).
export DISPLAY="${DISPLAY:-:0}"
export XAUTHORITY="${XAUTHORITY:-/home/user/.Xauthority}"
LOCK="/home/user/.cache/ipad-autorotate.lock"
mkdir -p /home/user/.cache

OUT=""
get_out() {
    OUT=$(xrandr 2>/dev/null | awk '/ connected/{print $1; exit}')
}
wait_for_x() {
    i=0
    while [ "$i" -lt 120 ]; do
        get_out
        [ -n "$OUT" ] && return 0
        i=$((i + 1))
        sleep 1
    done
    return 1
}
touch_name() {
    xinput list --name-only 2>/dev/null | grep -i 'Touchscreen' | head -1
}
apply_rotation() {
    orient="$1"
    case "$orient" in
        normal)    rot=normal;   mat="1 0 0 0 1 0 0 0 1" ;;
        left-up)   rot=left;     mat="0 -1 1 1 0 0 0 0 1" ;;
        right-up)  rot=right;    mat="0 1 0 -1 0 1 0 0 1" ;;
        bottom-up) rot=inverted; mat="-1 0 1 0 -1 1 0 0 1" ;;
        *) return 0 ;;
    esac
    [ -n "$OUT" ] || get_out
    [ -n "$OUT" ] || wait_for_x || return 0
    xrandr --output "$OUT" --rotate "$rot" 2>/dev/null || return 0
    T=$(touch_name)
    if [ -n "$T" ]; then
        # Only the touchscreen gets a calibration matrix; mouse/XTEST pointer stays untouched.
        xinput set-prop "$T" "libinput Calibration Matrix" $mat 2>/dev/null || true
    fi
    logger -t ipad-autorotate "orientation=$orient rot=$rot touch=${T:-none}" 2>/dev/null || true
    [ "${AUTOROTATE_VERBOSE:-0}" = "1" ] && echo "applied orient=$orient rot=$rot touch=${T:-none} matrix=$mat"
}

if [ "${1:-}" = "--set" ]; then
    get_out
    apply_rotation "${2:-}"
    exit 0
fi

exec 9>"$LOCK" || exit 0
flock -n 9 || exit 0

wait_for_x || exit 1

# initial state from iio-sensor-proxy (wait up to ~5s for it)
init=""
i=0
while [ "$i" -lt 25 ]; do
    init=$(gdbus call --system --dest net.hadess.SensorProxy --object-path /net/hadess/SensorProxy \
        --method org.freedesktop.DBus.Properties.Get net.hadess.SensorProxy AccelerometerOrientation 2>/dev/null \
        | sed -n "s/.*<'\([^']*\)'>.*/\1/p")
    case "$init" in normal|left-up|right-up|bottom-up) break ;; esac
    i=$((i + 1))
    sleep 0.2
done
[ -n "$init" ] && apply_rotation "$init"

last="$init"
# monitor-sensor runs as root (sensor claim requires active session/polkit)
while :; do
    monitor-sensor 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            *"Accelerometer orientation changed:"*)
                o=${line##*: }
                o=$(printf '%s' "$o" | tr -d '[:space:]')
                if [ -n "$o" ] && [ "$o" != "$last" ]; then
                    last="$o"
                    apply_rotation "$o"
                fi
                ;;
        esac
    done
    sleep 2
done
