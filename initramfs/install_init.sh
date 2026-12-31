#!/bin/busybox sh
# Installer initramfs for iPad mini 2 (iPad4,4 / j85ap / Apple A7 s5l8960x).
#
# The host PC serves the payload over HTTP on 172.16.42.2:8000 through the
# USB gadget network.  This script wipes the eMMC user data area, writes the
# GPT, formats boot/root, streams Arch Linux ARM rootfs, installs boot files
# and the clean overlay, creates /swapfile, verifies the result and powers off.
#
# Based on the proven HoolockLinux/postmarketOS initramfs (configfs USB
# gadget + unudhcpd), with e2fsprogs added as a small musl bundle.

set -a
LOG_PREFIX="[HL-inst]"

[ -e /etc/unudhcpd.conf ] && . /etc/unudhcpd.conf
. ./init_functions.sh
. ./payload-hashes.sh

BASE_URL="http://172.16.42.2:8000"
MOUNT_ROOT="/mnt"

export PATH=/usr/bin:/bin:/usr/sbin:/sbin

# Same bootstrap as the proven initramfs-pmos image.
/bin/busybox --install -s
cat /extract.cpio.lzma | lzma -dc | cpio -id
rm -f /extract.cpio.lzma
/bin/busybox-extras --install -s

mount_proc_sys_dev
setup_log

say() { echo "[install] $*"; }

notify() {
    # Marker GETs are shown by install.sh as progress; failures are harmless.
    wget -q -T 5 -O /dev/null "$BASE_URL/__stage__/$1" >/dev/null 2>&1 || true
    say ">>> stage: $1"
}

fail() {
    reason="$1"
    say "FAILED: $reason"
    wget -q -T 5 -O /dev/null "$BASE_URL/__failed__/$reason" >/dev/null 2>&1 || true
    sync
    umount "$MOUNT_ROOT/boot" 2>/dev/null || true
    umount "$MOUNT_ROOT" 2>/dev/null || true
    sync
    say "Powering off after failure; see messages above for the failed stage."
    sleep 3
    poweroff -f
}

fetch_verify() {
    # fetch_verify <url> <outfile> <expected_sha256> <label>
    url="$1"
    out="$2"
    expect="$3"
    label="$4"
    rm -f "$out"
    if ! wget -q -T 30 -O "$out" "$url"; then
        say "$label: download failed ($url)"
        return 1
    fi
    actual="$(sha256sum "$out" | awk '{print $1}')"
    if [ -n "$expect" ] && [ "$actual" != "$expect" ]; then
        say "$label: sha256 mismatch (got $actual, expected $expect)"
        return 2
    fi
    if [ -z "$expect" ]; then
        say "$label: WARNING: no embedded checksum, skipping verification"
    fi
    return 0
}

file_size() {
    wc -c < "$1" | tr -d ' \t\r\n'
}

say "iPad mini 2 Arch Linux ARM installer initramfs starting"

# ---------------------------------------------------------------------------
# USB gadget network: device 172.16.42.1, host 172.16.42.2, HTTP :8000
# ---------------------------------------------------------------------------
setup_usb_network
start_unudhcpd
setup_mdev

notify waiting-host
say "waiting for host HTTP server at $BASE_URL ..."
i=0
while [ "$i" -lt 180 ]; do
    if wget -q -T 3 -O /dev/null "$BASE_URL/__stage__/host-ready" >/dev/null 2>&1; then
        break
    fi
    i=$((i + 1))
    sleep 1
done
if [ "$i" -ge 180 ]; then
    fail no-host
fi
say "host HTTP server is reachable"

# ---------------------------------------------------------------------------
# Safety check: only touch the known 32 GB eMMC (iPad4,4 / j85ap)
# ---------------------------------------------------------------------------
if [ ! -b /dev/asp0n1 ]; then
    mdev -s 2>/dev/null || true
    sleep 1
fi
if [ ! -b /dev/asp0n1 ]; then
    say "block device /dev/asp0n1 not found; block devices:"
    ls -l /dev/asp* /dev/mmcblk* 2>/dev/null || true
    fail no-blockdev
fi
disk_size="$(blockdev --getsize64 /dev/asp0n1 2>/dev/null || echo 0)"
if [ "$disk_size" != "32000000000" ]; then
    say "/dev/asp0n1 size is '$disk_size' bytes, expected 32000000000 (32 GB iPad mini 2 eMMC). Refusing to write."
    fail wrong-device-size
fi
say "target /dev/asp0n1 confirmed: 32000000000 bytes"

# ---------------------------------------------------------------------------
# 1. GPT
# ---------------------------------------------------------------------------
notify gpt
fetch_verify "$BASE_URL/newgpt-head.bin" /tmp/newgpt-head.bin "$HASH_NEWGPT_HEAD" "GPT head" || fail gpt-head
[ "$(file_size /tmp/newgpt-head.bin)" = "16777216" ] || fail gpt-head-size
dd if=/tmp/newgpt-head.bin of=/dev/asp0n1 bs=4096 count=4096 conv=fsync 2>/dev/null || fail gpt-head-write
rm -f /tmp/newgpt-head.bin

fetch_verify "$BASE_URL/newgpt-tail.bin" /tmp/newgpt-tail.bin "$HASH_NEWGPT_TAIL" "GPT tail" || fail gpt-tail
[ "$(file_size /tmp/newgpt-tail.bin)" = "16777216" ] || fail gpt-tail-size
dd if=/tmp/newgpt-tail.bin of=/dev/asp0n1 bs=4096 seek=7808404 count=4096 conv=fsync 2>/dev/null || fail gpt-tail-write
rm -f /tmp/newgpt-tail.bin

sync
blockdev --rereadpt /dev/asp0n1 2>/dev/null || true
sleep 1
i=0
while [ ! -b /dev/asp0n1p1 ] || [ ! -b /dev/asp0n1p2 ]; do
    mdev -s 2>/dev/null || true
    i=$((i + 1))
    [ "$i" -gt 50 ] && break
    sleep 0.2
done
if [ ! -b /dev/asp0n1p1 ] || [ ! -b /dev/asp0n1p2 ]; then
    ls -l /dev/asp0n1p* 2>/dev/null || true
    fail gpt-partitions
fi
say "GPT written: /dev/asp0n1p1 (pmos_boot) and /dev/asp0n1p2 (pmos_root) ready"

# ---------------------------------------------------------------------------
# 2. mkfs.ext4 with the musl e2fsprogs bundle
# ---------------------------------------------------------------------------
notify mkfs
fetch_verify "$BASE_URL/e2fs-bundle.tar.gz" /tmp/e2fs-bundle.tar.gz "$HASH_E2FS_BUNDLE" "e2fs bundle" || fail e2fs-download
mkdir -p /tmp/e2fs
tar -xzf /tmp/e2fs-bundle.tar.gz -C /tmp/e2fs || fail e2fs-untar
chmod +x /tmp/e2fs/mke2fs /tmp/e2fs/ld-musl-aarch64.so.1
export MKE2FS_CONFIG=/tmp/e2fs/mke2fs.conf
say "formatting /dev/asp0n1p1 as ext4 (pmos_boot)..."
/tmp/e2fs/ld-musl-aarch64.so.1 --library-path /tmp/e2fs /tmp/e2fs/mke2fs \
    -t ext4 -L pmos_boot -F -q /dev/asp0n1p1 || fail mkfs-boot
say "formatting /dev/asp0n1p2 as ext4 (pmos_root)..."
/tmp/e2fs/ld-musl-aarch64.so.1 --library-path /tmp/e2fs /tmp/e2fs/mke2fs \
    -t ext4 -L pmos_root -m 1 -F -q /dev/asp0n1p2 || fail mkfs-root
sync
say "filesystems formatted"

# ---------------------------------------------------------------------------
# 3. Mount and stream rootfs
# ---------------------------------------------------------------------------
mkdir -p "$MOUNT_ROOT"
mount -t ext4 /dev/asp0n1p2 "$MOUNT_ROOT" || fail mount-root
mkdir -p "$MOUNT_ROOT/boot"
mount -t ext4 /dev/asp0n1p1 "$MOUNT_ROOT/boot" || fail mount-boot

notify rootfs
rm -f /tmp/rootfs.sha256
say "streaming rootfs.tar.gz -> $MOUNT_ROOT (1 GB gzip; this takes a few minutes)..."
wget -q -T 30 -O - "$BASE_URL/rootfs.tar.gz" | tee >(sha256sum > /tmp/rootfs.sha256) | gzip -dc | tar -xf - -C "$MOUNT_ROOT"
rc=$?
if [ "$rc" != "0" ]; then
    say "rootfs extraction pipeline failed (rc=$rc)"
    fail rootfs-extract
fi
i=0
while [ ! -s /tmp/rootfs.sha256 ] && [ "$i" -lt 100 ]; do
    sleep 0.2
    i=$((i + 1))
done
rootfs_sha="$(awk '{print $1}' /tmp/rootfs.sha256 2>/dev/null)"
if [ "$rootfs_sha" != "$HASH_ROOTFS" ]; then
    say "rootfs sha256 mismatch: got '$rootfs_sha', expected '$HASH_ROOTFS'"
    fail rootfs-sha
fi
rm -f /tmp/rootfs.sha256
say "rootfs extracted and verified"

# ---------------------------------------------------------------------------
# 4. Boot files + clean overlay (Firefox profile, usb0 NetworkManager config)
# ---------------------------------------------------------------------------
notify boot
fetch_verify "$BASE_URL/boot.tar.gz" /tmp/boot.tar.gz "$HASH_BOOT" "boot files" || fail boot-download
tar -xzf /tmp/boot.tar.gz -C "$MOUNT_ROOT/boot" || fail boot-extract
rm -f /tmp/boot.tar.gz

notify overlay
fetch_verify "$BASE_URL/overlay.tar.gz" /tmp/overlay.tar.gz "$HASH_OVERLAY" "overlay" || fail overlay-download
tar -xzf /tmp/overlay.tar.gz -C "$MOUNT_ROOT" || fail overlay-extract
rm -f /tmp/overlay.tar.gz

# Belt and braces: never keep device-specific leftovers even with an older archive.
rm -f "$MOUNT_ROOT/switch-debug.log" \
      "$MOUNT_ROOT/home/user/.config/pulse/cookie" \
      "$MOUNT_ROOT/home/user/.config/.xash_id" \
      "$MOUNT_ROOT/home/user/.config/pcmanfm-qt/lxqt/recent-files.conf"

# Generate a fresh unique machine-id for the installed system.  Without
# /etc/machine-id systemd considers this a first boot and runs
# systemd-firstboot.service on the console before sysinit/multi-user.target,
# which blocks boot (no SSH, no getty/desktop) until someone answers prompts.
machine_id="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
case "$machine_id" in
    *[!0-9a-f]*|'') fail machine-id ;;
esac
[ "${#machine_id}" -eq 32 ] || fail machine-id
printf '%s\n' "$machine_id" > "$MOUNT_ROOT/etc/machine-id" || fail machine-id-write
chmod 0444 "$MOUNT_ROOT/etc/machine-id" || fail machine-id-chmod
mkdir -p "$MOUNT_ROOT/var/lib/dbus" || fail dbus-machine-id
ln -sfn ../../../etc/machine-id "$MOUNT_ROOT/var/lib/dbus/machine-id" || fail dbus-machine-id
chmod 600 "$MOUNT_ROOT/etc/NetworkManager/system-connections/usb0.nmconnection" 2>/dev/null || fail nm-connection
say "boot files and overlay installed (fresh machine-id: $machine_id)"

# ---------------------------------------------------------------------------
# 5. /swapfile (sanitized rootfs does not ship one)
# ---------------------------------------------------------------------------
notify swap
rm -f "$MOUNT_ROOT/swapfile"
say "creating 2 GiB /swapfile..."
dd if=/dev/zero of="$MOUNT_ROOT/swapfile" bs=1M count=2048 conv=fsync 2>/dev/null || fail swapfile
chmod 600 "$MOUNT_ROOT/swapfile"
mkswap "$MOUNT_ROOT/swapfile" >/dev/null || fail mkswap
sync
say "/swapfile created and initialized"

# ---------------------------------------------------------------------------
# 6. Verify installed tree
# ---------------------------------------------------------------------------
notify verify
for f in \
    etc/fstab \
    etc/shadow \
    etc/passwd \
    etc/hostname \
    etc/machine-id \
    etc/NetworkManager/system-connections/usb0.nmconnection \
    usr/lib/systemd/system/default.target \
    etc/systemd/system/multi-user.target.wants/sshd.service \
    etc/systemd/system/multi-user.target.wants/ipad-usb0-net.service \
    etc/systemd/system/multi-user.target.wants/NetworkManager.service \
    boot/Image.gz \
    boot/s5l8960x-j85.dtb \
    boot/initramfs-arch.cpio.gz \
    usr/bin/Xorg \
    usr/bin/startx \
    usr/bin/startlxqt \
    usr/bin/lxqt-session \
    usr/bin/firefox \
    usr/lib/firefox/distribution/policies.json \
    usr/bin/onboard \
    home/user/.xinitrc \
    home/user/.mozilla/firefox/profiles.ini \
    swapfile; do
    # Some units are absolute symlinks (e.g. /etc/systemd/system/*.wants/
    # sshd.service -> /usr/lib/systemd/system/sshd.service).  `test -e` would
    # follow them into the initramfs root instead of the new root filesystem,
    # so accept a symlink itself here and verify its target separately below.
    if [ ! -e "$MOUNT_ROOT/$f" ] && [ ! -L "$MOUNT_ROOT/$f" ]; then
        say "verification missing: /$f"
        fail verify-missing-file
    fi
done

for f in \
    usr/lib/systemd/system/sshd.service \
    etc/systemd/system/ipad-usb0-net.service \
    usr/lib/systemd/system/NetworkManager.service; do
    if [ ! -e "$MOUNT_ROOT/$f" ]; then
        say "verification missing target: /$f"
        fail verify-missing-target
    fi
done

grep -q 'LABEL=pmos_root' "$MOUNT_ROOT/etc/fstab" || fail verify-fstab
grep -q '/swapfile' "$MOUNT_ROOT/etc/fstab" || fail verify-fstab-swap
grep -q 'PermitRootLogin yes' "$MOUNT_ROOT/etc/ssh/sshd_config.d/10-ipad-root.conf" || fail verify-sshd
[ "$(readlink "$MOUNT_ROOT/usr/lib/systemd/system/default.target")" = "graphical.target" ] || fail verify-default-target
grep -q 'Path=c9uodkqb.default-release-1' "$MOUNT_ROOT/home/user/.mozilla/firefox/profiles.ini" || fail verify-firefox-profile
machine_id="$(cat "$MOUNT_ROOT/etc/machine-id" 2>/dev/null)"
case "$machine_id" in
    *[!0-9a-f]*|'') fail verify-machine-id ;;
esac
[ "${#machine_id}" -eq 32 ] || fail verify-machine-id
[ "$(readlink "$MOUNT_ROOT/var/lib/dbus/machine-id")" = "../../../etc/machine-id" ] || fail verify-dbus-machine-id

root_hash="$(awk -F: '$1 == "root" { print $2 }' "$MOUNT_ROOT/etc/shadow")"
case "$root_hash" in
    '$y$j9T$gn/Yi1hnwx5fw6NOIQJad.'*) : ;;
    *)
        say "unexpected root password hash in /etc/shadow"
        fail verify-root-password
        ;;
esac
user_hash="$(awk -F: '$1 == "user" { print $2 }' "$MOUNT_ROOT/etc/shadow")"
case "$user_hash" in
    '$y$j9T$zR8p4OL4xDmepLo8NksWv.'*) : ;;
    *)
        say "unexpected user password hash in /etc/shadow"
        fail verify-user-password
        ;;
esac

df -h "$MOUNT_ROOT" "$MOUNT_ROOT/boot" 2>/dev/null || true
cp /HL_init.log "$MOUNT_ROOT/var/log/ipad-installer.log" 2>/dev/null || true
sync

umount "$MOUNT_ROOT/boot" || fail umount-boot
umount "$MOUNT_ROOT" || fail umount-root
sync

notify done
say "installation complete: archlinuxarm rootfs + boot + overlay + swapfile verified"
wget -q -T 5 -O /dev/null "$BASE_URL/__done__" >/dev/null 2>&1 || true
sleep 2
say "powering off; re-enter DFU on the iPad and run scripts/boot_arch.sh"
poweroff -f
