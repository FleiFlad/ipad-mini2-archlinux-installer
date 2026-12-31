#!/bin/sh
# Bring up the iPad mini 2 (J85) BCM43241 Wi-Fi radio on HSIC.
P=/sys/module/apple_a7_wlan/parameters
log() { echo "a7-wifi: $*"; }
modprobe apple_a7_wlan confirm_native=1 keep_active=1 || { log "transport did not load"; exit 1; }
i=0
while [ "$(cat $P/session_active 2>/dev/null)" != "Y" ]; do
  i=$((i + 1))
  [ "$i" -gt 50 ] && { log "transport refused: $(tr '\n' ' ' < $P/status 2>/dev/null)"; exit 1; }
  sleep 0.1
done
echo 1 > /sys/module/brcmfmac/parameters/hsic_bind 2>/dev/null || true
dev=
i=0
while [ "$i" -lt 100 ]; do
  for d in /sys/bus/usb/devices/*; do
    case "$(cat "$d/idVendor" 2>/dev/null):$(cat "$d/idProduct" 2>/dev/null)" in
      0a5c:bd1c|0a5c:bd21) dev=${d##*/} ;;
    esac
  done
  [ -n "$dev" ] && break
  i=$((i + 1))
  sleep 0.1
done
[ -n "$dev" ] || { log "radio did not enumerate"; exit 1; }
[ -e "/sys/bus/usb/drivers/brcmfmac/$dev:1.0" ] || echo "$dev:1.0" > /sys/bus/usb/drivers/brcmfmac/bind
log "radio $dev bound to brcmfmac"
