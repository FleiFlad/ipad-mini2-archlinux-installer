#!/usr/bin/env bash
# Maintainer script: assemble payload/ assets and payload/SHA256SUMS, then
# rebuild initramfs/installer-initramfs.cpio.gz.
#
# Sources are taken from the parent working tree by default:
#   ../kernel/{Image.gz,s5l8960x-j85.dtb,initramfs-pmos.cpio.gz}
#   ../work/e2fs-bundle/                  musl mke2fs bundle
#   ../work/clean-overlay/                Firefox profile + usb0 NM config
#   ../work/newgpt-head.bin, newgpt-tail.bin
#   ../work/rootfs-clean.tar.gz           sanitized Arch rootfs source
#
# Environment overrides:
#   SRC_ROOT=...      root containing kernel/ and work/
#   ROOTFS_SRC=...    alternative rootfs .tar.gz source
#   FORCE_ROOTFS=1    re-sanitize/rebuild payload/rootfs.tar.gz (~1 min)
#
# Nothing Apple-owned and no firmware/ directory is touched or packaged here.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
SRC_ROOT="${SRC_ROOT:-$(cd -- "$ROOT_DIR/.." && pwd -P)}"
KERNEL_DIR="${KERNEL_DIR:-$SRC_ROOT/kernel}"
WORK_DIR="${WORK_DIR:-$SRC_ROOT/work}"
PAYLOAD_DIR="$ROOT_DIR/payload"
FORCE_ROOTFS="${FORCE_ROOTFS:-0}"
ROOTFS_SRC="${ROOTFS_SRC:-$WORK_DIR/rootfs-clean.tar.gz}"

die() { echo "[-] build-payload: $*" >&2; exit 1; }
note() { echo "[*] build-payload: $*"; }

command -v tar >/dev/null 2>&1 || die "tar is required"
command -v gzip >/dev/null 2>&1 || die "gzip is required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required"
mkdir -p "$PAYLOAD_DIR"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/ipad-build-payload.XXXXXX")"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Kernel boot files -> payload/boot.tar.gz and repo kernel/
# ---------------------------------------------------------------------------
for f in Image.gz s5l8960x-j85.dtb initramfs-pmos.cpio.gz; do
    [[ -f "$KERNEL_DIR/$f" ]] || die "missing $KERNEL_DIR/$f"
done
note "building boot.tar.gz and refreshing kernel/ ..."
mkdir -p "$TMP/boot" "$ROOT_DIR/kernel"
cp -f "$KERNEL_DIR/Image.gz" "$KERNEL_DIR/s5l8960x-j85.dtb" "$TMP/boot/"
cp -f "$KERNEL_DIR/initramfs-pmos.cpio.gz" "$TMP/boot/initramfs-pmos.cpio.gz"
cp -f "$KERNEL_DIR/initramfs-pmos.cpio.gz" "$TMP/boot/initramfs-arch.cpio.gz"
cp -f "$KERNEL_DIR/Image.gz" "$KERNEL_DIR/s5l8960x-j85.dtb" "$ROOT_DIR/kernel/"
cp -f "$KERNEL_DIR/initramfs-pmos.cpio.gz" "$ROOT_DIR/kernel/initramfs-arch.cpio.gz"
tar -C "$TMP/boot" --owner=0 --group=0 -czf "$PAYLOAD_DIR/boot.tar.gz" .

# ---------------------------------------------------------------------------
# e2fs-bundle.tar.gz
# ---------------------------------------------------------------------------
[[ -d "$WORK_DIR/e2fs-bundle" ]] || die "missing $WORK_DIR/e2fs-bundle"
note "building e2fs-bundle.tar.gz ..."
tar -C "$WORK_DIR/e2fs-bundle" --owner=0 --group=0 -czf "$PAYLOAD_DIR/e2fs-bundle.tar.gz" .

# ---------------------------------------------------------------------------
# GPT head/tail images (proven 16 MiB + 16 MiB layout for 32 GB eMMC)
# ---------------------------------------------------------------------------
for f in newgpt-head.bin newgpt-tail.bin; do
    [[ -f "$WORK_DIR/$f" ]] || die "missing $WORK_DIR/$f"
    cp -f "$WORK_DIR/$f" "$PAYLOAD_DIR/$f"
    [[ "$(stat -c '%s' "$PAYLOAD_DIR/$f")" == "16777216" ]] || die "$f is not 16 MiB"
done

# ---------------------------------------------------------------------------
# overlay.tar.gz: clean Firefox profile + usb0 NetworkManager config
# etc/ files stay root:root (NM rejects non-root-owned connections);
# home/user files stay 1000:1000.
# ---------------------------------------------------------------------------
OVERLAY_SRC="$WORK_DIR/clean-overlay"
[[ -d "$OVERLAY_SRC" ]] || die "missing $OVERLAY_SRC"
for f in \
    etc/NetworkManager/system-connections/usb0.nmconnection \
    etc/NetworkManager/conf.d/unmanaged-usb0.conf \
    etc/X11/xorg.conf.d/20-modesetting.conf \
    home/user/.mozilla/firefox/profiles.ini \
    home/user/.mozilla/firefox/installs.ini \
    home/user/.mozilla/firefox/c9uodkqb.default-release-1/user.js; do
    [[ -f "$OVERLAY_SRC/$f" ]] || die "missing $OVERLAY_SRC/$f"
done
note "building overlay.tar.gz ..."
chmod 600 "$OVERLAY_SRC/etc/NetworkManager/system-connections/usb0.nmconnection"
chmod 644 "$OVERLAY_SRC/etc/NetworkManager/conf.d/unmanaged-usb0.conf"
chmod 644 "$OVERLAY_SRC/etc/X11/xorg.conf.d/20-modesetting.conf"
chmod 700 "$OVERLAY_SRC/home/user/.mozilla/firefox/c9uodkqb.default-release-1"
rm -f "$TMP/overlay.tar" "$PAYLOAD_DIR/overlay.tar.gz"
tar -C "$OVERLAY_SRC" --owner=0 --group=0 -cf "$TMP/overlay.tar" \
    ./etc/NetworkManager/system-connections/usb0.nmconnection \
    ./etc/NetworkManager/conf.d/unmanaged-usb0.conf \
    ./etc/X11/xorg.conf.d/20-modesetting.conf
tar -C "$OVERLAY_SRC" --owner=1000 --group=1000 -rf "$TMP/overlay.tar" \
    ./home/user/.mozilla
gzip -9n -c "$TMP/overlay.tar" > "$PAYLOAD_DIR/overlay.tar.gz"

# ---------------------------------------------------------------------------
# rootfs.tar.gz: sanitize device-specific leftovers while streaming
# ---------------------------------------------------------------------------
if [[ "$FORCE_ROOTFS" == "1" || ! -f "$PAYLOAD_DIR/rootfs.tar.gz" ]]; then
    [[ -f "$ROOTFS_SRC" ]] || die "missing rootfs source $ROOTFS_SRC (set ROOTFS_SRC=...)"
    command -v bsdtar >/dev/null 2>&1 || die "bsdtar (libarchive-tools) is required to sanitize rootfs"
    note "rebuilding sanitized payload/rootfs.tar.gz from $ROOTFS_SRC ..."
    set -o pipefail
    gzip -dc "$ROOTFS_SRC" | bsdtar -cf - --no-xattrs --no-acls \
        --exclude='./switch-debug.log' \
        --exclude='./home/user/.config/pulse/cookie' \
        --exclude='./home/user/.config/.xash_id' \
        --exclude='./home/user/.config/pcmanfm-qt/lxqt/recent-files.conf' \
        --exclude='./var/lib/dbus/machine-id' \
        @- | gzip -1 > "$PAYLOAD_DIR/rootfs.tar.gz.tmp.$$"
    mv -f "$PAYLOAD_DIR/rootfs.tar.gz.tmp.$$" "$PAYLOAD_DIR/rootfs.tar.gz"
else
    note "keeping existing payload/rootfs.tar.gz (set FORCE_ROOTFS=1 to rebuild)"
fi

# ---------------------------------------------------------------------------
# Checksums + installer initramfs
# ---------------------------------------------------------------------------
note "writing payload/SHA256SUMS ..."
(
    cd "$PAYLOAD_DIR"
    sha256sum boot.tar.gz e2fs-bundle.tar.gz newgpt-head.bin newgpt-tail.bin overlay.tar.gz rootfs.tar.gz > SHA256SUMS
)

note "building installer initramfs ..."
"$SCRIPT_DIR/make-installer-initramfs.sh"

note "payload ready:"
ls -lh "$PAYLOAD_DIR"
cat "$PAYLOAD_DIR/SHA256SUMS"
