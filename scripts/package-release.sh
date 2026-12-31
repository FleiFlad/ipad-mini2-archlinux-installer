#!/usr/bin/env bash
# Build dist/ipad-mini2-archlinux-installer-<version>.tar.gz + .sha256.
#
# The archive contains the installer code, kernel/initramfs, tools, docs,
# payload/SHA256SUMS and payload/README.md — but NOT the big release assets
# (payload/*.tar.gz, payload/*.bin), not Apple firmware, not logs, not the
# downloaded ipsw binary, not dist/ itself.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
VERSION="${VERSION:-1.0.0}"
NAME="ipad-mini2-archlinux-installer"
DIST_DIR="$ROOT_DIR/dist"
OUT="$DIST_DIR/${NAME}-v${VERSION}.tar.gz"

die() { echo "[-] package-release: $*" >&2; exit 1; }
note() { echo "[*] package-release: $*"; }

[[ -f "$ROOT_DIR/README.md" ]] || die "README.md missing"
[[ -f "$ROOT_DIR/payload/SHA256SUMS" ]] || die "payload/SHA256SUMS missing (run scripts/build-payload.sh)"
[[ -f "$ROOT_DIR/initramfs/installer-initramfs.cpio.gz" ]] || die "initramfs/installer-initramfs.cpio.gz missing"
[[ -f "$ROOT_DIR/initramfs/installer-initramfs.cpio.gz.sha256" ]] || die "installer initramfs .sha256 missing"

# Sanity: do not package stray Apple firmware or generated pycache.
if [[ -d "$ROOT_DIR/firmware" ]]; then
    note "excluding local firmware/ (not part of release archive)"
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/ipad-package-release.XXXXXX")"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

mkdir -p "$TMP/$NAME" "$DIST_DIR"

# Copy the tree while excluding large/generated/local-only content.
tar -C "$ROOT_DIR" \
    --exclude='./firmware' \
    --exclude='./logs' \
    --exclude='./dist' \
    --exclude='./tools/bin/ipsw' \
    --exclude='./payload/*.tar.gz' \
    --exclude='./payload/*.bin' \
    --exclude='./payload/*.tmp.*' \
    --exclude='__pycache__' \
    --exclude='*.pyc' \
    --exclude='.git' \
    -cf - . | tar -C "$TMP/$NAME" -xf -

# Verify the staging tree really has no release assets / firmware.
if find "$TMP/$NAME" -maxdepth 3 \( -name 'rootfs.tar.gz' -o -name 'boot.tar.gz' -o -name 'overlay.tar.gz' -o -name 'e2fs-bundle.tar.gz' -o -name 'newgpt-*.bin' -o -path '*/firmware/*' \) | grep -q .; then
    die "staging tree unexpectedly contains release assets or firmware"
fi
[[ -f "$TMP/$NAME/payload/SHA256SUMS" ]] || die "staging tree lost payload/SHA256SUMS"
[[ -f "$TMP/$NAME/payload/README.md" ]] || die "staging tree lost payload/README.md"
[[ -f "$TMP/$NAME/initramfs/installer-initramfs.cpio.gz" ]] || die "staging tree lost installer initramfs"

note "creating $OUT ..."
tar -C "$TMP" --owner=0 --group=0 -czf "$OUT" "$NAME"
(
    cd "$DIST_DIR"
    sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256"
)

note "archive: $(stat -c '%s' "$OUT") bytes"
note "sha256:  $(awk '{print $1}' "$OUT.sha256")"
note "contents summary:"
tar -tzf "$OUT" | awk -F/ '{print $2}' | sort | uniq -c | sort -k2 | head -30
