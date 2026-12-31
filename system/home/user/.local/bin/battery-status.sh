#!/bin/sh
cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null || echo "?")
status=$(cat /sys/class/power_supply/battery/status 2>/dev/null || true)
if [ "$status" = "Charging" ]; then
    printf '%s%%+' "$cap"
else
    printf '%s%%' "$cap"
fi
