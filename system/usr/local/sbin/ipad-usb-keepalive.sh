#!/bin/sh
echo on > /sys/bus/platform/devices/20c100000.usbdev/power/control 2>/dev/null || true
for d in /sys/bus/usb/devices/*; do
  echo -1 > "$d/power/autosuspend" 2>/dev/null || true
  echo on > "$d/power/control" 2>/dev/null || true
done
