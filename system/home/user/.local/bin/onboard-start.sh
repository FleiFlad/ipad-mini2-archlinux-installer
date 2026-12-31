#!/bin/sh
export DISPLAY="${DISPLAY:-:0}"
export XAUTHORITY="${XAUTHORITY:-/home/user/.Xauthority}"
unset QT_SCALE_FACTOR
unset GDK_DPI_SCALE
export QT_ACCESSIBILITY=1
export ACCESSIBILITY_ENABLED=1
LOCK="/home/user/.cache/onboard-start.lock"
exec 9>"$LOCK" || exit 0
if ! flock -n 9; then
    exit 0
fi
exec onboard "$@"
