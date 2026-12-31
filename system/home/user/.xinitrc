#!/bin/sh
export XDG_CURRENT_DESKTOP=LXQt
export QT_QPA_PLATFORM=xcb
export XAUTHORITY="${XAUTHORITY:-/home/user/.Xauthority}"
export QT_SCALE_FACTOR=1.5
export GDK_DPI_SCALE=1.5
export XCURSOR_SIZE=48
OUT=$(xrandr 2>/dev/null | awk '/ connected/{print $1; exit}')
[ -n "$OUT" ] && xrandr --output "$OUT" --rotate left 2>/dev/null
exec dbus-run-session -- sh -c '
    export XDG_CURRENT_DESKTOP=LXQt QT_QPA_PLATFORM=xcb
    export QT_SCALE_FACTOR=1.5 GDK_DPI_SCALE=1.5 XCURSOR_SIZE=48
    dbus-update-activation-environment DISPLAY XAUTHORITY XDG_CURRENT_DESKTOP QT_SCALE_FACTOR GDK_DPI_SCALE XCURSOR_SIZE 2>/dev/null || true
    nm-applet &
    /home/user/.local/bin/onboard-start.sh &
    exec startlxqt
'
