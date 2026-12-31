#!/bin/sh
# Configure the USB gadget network so the host can SSH in on 172.16.42.1.
i=0
while [ ! -d /sys/class/net/usb0 ] && [ "$i" -lt 100 ]; do
  i=$((i + 1))
  sleep 0.1
done
ip link set usb0 up 2>/dev/null || true
ip addr replace 172.16.42.1/24 dev usb0 2>/dev/null || true
ip route del default via 172.16.42.2 dev usb0 2>/dev/null || true
