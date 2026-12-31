#!/usr/bin/env bash
# Fetch and decrypt the Apple iOS 10.3.3 (14G60) components required by
# boot_m1n1.sh for iPad mini 2 Wi-Fi (iPad4,4 / j85ap / Apple A7 0x8960).
#
# Nothing Apple-owned is stored in this repository.  The script:
#   1. downloads the pinned `ipsw` tool from blacktop/ipsw (x86_64 Linux),
#   2. uses HTTP Range requests to extract only iBSS, iBEC, DeviceTree.j85ap
#      and BuildManifest.plist from Apple's public IPSW CDN (no full IPSW),
#   3. decrypts iBSS/iBEC with the public 14G60 iPad4,4 keys,
#   4. downloads the HoolockLinux remote_boot IM4M + empty trustcache
#      (pinned commit, checksum-verified),
#   5. builds firmware/cache/*.img4 via boot_m1n1.sh --prep.
#
# The resulting firmware/ directory is local-only and must not be committed.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"

FW_DIR="${M1N1_FW_DIR:-$ROOT_DIR/firmware/ipad4,4_10.3.3_14G60}"
FW_PKG="$FW_DIR/14G60__iPad4,1_2_3_4_5_6"
FW_DEC="$FW_PKG/decrypted"
CACHE_DIR="$FW_DIR/cache"
IPS="$ROOT_DIR/tools/bin/ipsw"
LOG_DIR="$ROOT_DIR/logs"

IPSW_URL="http://appldnld.apple.com/ios10.3.3/091-23378-20170719-CA983C78-6977-11E7-8922-3D9100BA0AE3/iPad_64bit_10.3.3_14G60_Restore.ipsw"
IPSW_TOOL_VERSION="3.1.763"
IPSW_TOOL_URL="https://github.com/blacktop/ipsw/releases/download/v${IPSW_TOOL_VERSION}/ipsw_${IPSW_TOOL_VERSION}_linux_x86_64.tar.gz"
IPSW_TOOL_SHA256="9276aae126aecb53bbcb30c66c893dde2f796e39e1a8d2ad4aee22b9ef8acea2"

REMOTE_BOOT_COMMIT="e254a58"
REMOTE_BOOT_BASE="https://raw.githubusercontent.com/HoolockLinux/remote_boot/${REMOTE_BOOT_COMMIT}"
IM4M_URL="${IM4M_URL:-$REMOTE_BOOT_BASE/im4m/0x8960.im4m}"
TRUSTCACHE_URL="${TRUSTCACHE_URL:-$REMOTE_BOOT_BASE/empty_trustcache.bin}"
IM4M_SHA256="ccc6974b5e61e5c54159feed8f1fee2119958232bad457c5e74694de46e58e0a"
TRUSTCACHE_SHA256="15593aa1de2f3dedd0b4c4bf26b630ff66c760b7ef8dd0bf16d03aff2e7c899e"

# Public iOS 10.3.3 (14G60) iPad4,4 firmware keys (iv/key hex).
IBSS_IV="b3aafc6e758290c3aeec057105d16b36"
IBSS_KEY="77659e333d13ebb5ad804daf4fbbaf4a9c86bc6065e88ac0190df8c119a916f3"
IBEC_IV="3067a2585100890afd3b266926ac254b"
IBEC_KEY="dcdf5a9eb3ae0464e984333e15876faa116525ca4b61f361283a808ca09c7480"

DO_PREP=1
TMP_DIR=""

note() { echo "[*] fetch-firmware: $*"; }
die() { echo "[-] fetch-firmware: $*" >&2; exit 1; }
cleanup() {
    if [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]]; then
        rm -rf "$TMP_DIR"
    fi
}
trap cleanup EXIT

usage() {
    cat <<'EOF'
Usage: scripts/fetch-firmware.sh [--no-prep]

Downloads the iOS 10.3.3 14G60 files needed for checkm8/m1n1 boot into
  firmware/ipad4,4_10.3.3_14G60/
and (unless --no-prep) builds firmware/cache/*.img4.

Requires: bash, curl or wget, python3, sha256sum, tar, x86_64 Linux.
Network access to Apple's IPSW CDN, github.com/blacktop/ipsw and
raw.githubusercontent.com/HoolockLinux/remote_boot is required.

Options:
  --no-prep   only fetch/decrypt files, do not build cache/*.img4
  -h, --help  this help
EOF
}

parse_args() {
    while (($#)); do
        case "$1" in
            --no-prep) DO_PREP=0; shift ;;
            -h|--help) usage; exit 0 ;;
            *) die "unknown argument: $1 (see --help)" ;;
        esac
    done
}

download() {
    local url="$1" out="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 --connect-timeout 20 -o "$out" "$url"
    elif command -v wget >/dev/null 2>&1; then
        wget -O "$out" "$url"
    else
        die "curl or wget is required"
    fi
}

sha256_matches() {
    local file="$1" expected="$2" actual
    actual="$(sha256sum "$file" | awk '{print $1}')"
    [[ "$actual" == "$expected" ]]
}

ensure_tool() {
    if [[ -x "$IPS" ]] && "$IPS" version >/dev/null 2>&1; then
        note "using ipsw: $("$IPS" version 2>/dev/null | head -n1)"
        return 0
    fi

    [[ "$(uname -m)" == "x86_64" ]] || die "the pinned ipsw binary is for x86_64 Linux; install a newer ipsw >=3.1.719 in tools/bin/ipsw manually on $(uname -m)"
    command -v tar >/dev/null 2>&1 || die "tar is required"
    command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required"

    local tmp bin
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/ipsw-tool.XXXXXX")"
    TMP_DIR="$tmp"
    note "downloading ipsw v${IPSW_TOOL_VERSION} (x86_64, ~49 MB)..."
    download "$IPSW_TOOL_URL" "$tmp/ipsw.tar.gz"
    if ! sha256_matches "$tmp/ipsw.tar.gz" "$IPSW_TOOL_SHA256"; then
        die "ipsw archive checksum mismatch; download the release manually from https://github.com/blacktop/ipsw/releases/tag/v${IPSW_TOOL_VERSION}"
    fi
    tar -xzf "$tmp/ipsw.tar.gz" -C "$tmp"
    bin="$(find "$tmp" -type f -name ipsw -perm -u+x | head -n1 || true)"
    [[ -n "$bin" ]] || die "could not find ipsw binary inside the downloaded archive"
    mkdir -p "$(dirname -- "$IPS")"
    install -m 0755 "$bin" "$IPS"
    rm -rf "$tmp"
    TMP_DIR=""
    if ! "$IPS" version >/dev/null 2>&1; then
        rm -f "$IPS"
        die "downloaded ipsw binary does not run on this host"
    fi
    note "installed $("$IPS" version 2>/dev/null | head -n1) -> $IPS"
}

ensure_firmware_archive() {
    local need=0
    local f
    for f in \
        "$FW_PKG/Firmware/dfu/iBSS.ipad4b.RELEASE.im4p" \
        "$FW_PKG/Firmware/dfu/iBEC.ipad4b.RELEASE.im4p" \
        "$FW_PKG/Firmware/all_flash/DeviceTree.j85ap.im4p" \
        "$FW_PKG/BuildManifest.plist" \
        "$FW_PKG/Restore.plist"; do
        [[ -s "$f" ]] || need=1
    done
    if (( ! need )); then
        note "Apple IPSW components already present in $FW_PKG"
        return 0
    fi

    command -v python3 >/dev/null 2>&1 || die "python3 is required by ipsw extract --remote"
    note "extracting iBSS/iBEC/DeviceTree/BuildManifest from Apple's 14G60 IPSW (HTTP Range, no full IPSW)..."
    local tmp="$FW_DIR/.remote-extract.$$"
    rm -rf "$tmp"
    mkdir -p "$tmp"
    if ! "$IPS" extract --remote \
        --pattern '(Firmware/dfu/(iBSS|iBEC)\.ipad4b\.RELEASE\.im4p|Firmware/all_flash/DeviceTree\.j85ap\.im4p|BuildManifest\.plist|Restore\.plist)$' \
        -o "$tmp" "$IPSW_URL"; then
        rm -rf "$tmp"
        die "ipsw extract --remote failed (Apple CDN unavailable or ipsw version incompatible)"
    fi
    local base
    base="$(find "$tmp" -type f -name 'BuildManifest.plist' -printf '%h\n' | head -n1 || true)"
    [[ -n "$base" ]] || { rm -rf "$tmp"; die "extracted archive does not contain BuildManifest.plist"; }

    mkdir -p "$FW_PKG/Firmware/dfu" "$FW_PKG/Firmware/all_flash"
    cp -f "$base/Firmware/dfu/iBSS.ipad4b.RELEASE.im4p" "$FW_PKG/Firmware/dfu/"
    cp -f "$base/Firmware/dfu/iBEC.ipad4b.RELEASE.im4p" "$FW_PKG/Firmware/dfu/"
    cp -f "$base/Firmware/all_flash/DeviceTree.j85ap.im4p" "$FW_PKG/Firmware/all_flash/"
    cp -f "$base/BuildManifest.plist" "$FW_PKG/"
    [[ -f "$base/Restore.plist" ]] && cp -f "$base/Restore.plist" "$FW_PKG/" || true
    rm -rf "$tmp"

    for f in \
        "$FW_PKG/Firmware/dfu/iBSS.ipad4b.RELEASE.im4p" \
        "$FW_PKG/Firmware/dfu/iBEC.ipad4b.RELEASE.im4p" \
        "$FW_PKG/Firmware/all_flash/DeviceTree.j85ap.im4p"; do
        [[ -s "$f" ]] || die "missing extracted file: $f"
    done
    note "extracted Apple components to $FW_PKG"
}

decrypt_iboot() {
    local name="$1" src="$2" dst="$3" iv="$4" key="$5"
    if [[ -s "$dst" ]]; then
        note "$name already decrypted: $dst"
        return 0
    fi
    mkdir -p "$(dirname -- "$dst")"
    note "decrypting $name..."
    "$IPS" img4 im4p extract --iv "$iv" --key "$key" -o "$dst" "$src"
    [[ -s "$dst" ]] || die "decryption produced no output for $name"
}

ensure_im4m_and_trustcache() {
    mkdir -p "$FW_DIR/im4m"
    local im4m="$FW_DIR/im4m/0x8960.im4m"
    local tc="$FW_DIR/empty_trustcache.bin"
    if [[ ! -s "$im4m" ]]; then
        note "downloading HoolockLinux remote_boot IM4M (pinned commit ${REMOTE_BOOT_COMMIT})..."
        download "$IM4M_URL" "$im4m.tmp.$$"
        mv -f "$im4m.tmp.$$" "$im4m"
    fi
    sha256_matches "$im4m" "$IM4M_SHA256" || die "unexpected SHA256 of $im4m (expected HoolockLinux remote_boot ${REMOTE_BOOT_COMMIT})"

    if [[ ! -s "$tc" ]]; then
        note "downloading empty trustcache (HoolockLinux remote_boot)..."
        download "$TRUSTCACHE_URL" "$tc.tmp.$$"
        mv -f "$tc.tmp.$$" "$tc"
    fi
    sha256_matches "$tc" "$TRUSTCACHE_SHA256" || die "unexpected SHA256 of $tc (expected HoolockLinux remote_boot ${REMOTE_BOOT_COMMIT})"
}

main() {
    parse_args "$@"
    mkdir -p "$FW_DIR" "$LOG_DIR"
    ensure_tool
    ensure_firmware_archive
    decrypt_iboot "iBSS" "$FW_PKG/Firmware/dfu/iBSS.ipad4b.RELEASE.im4p" "$FW_DEC/iBSS.ipad4b.RELEASE.bin" "$IBSS_IV" "$IBSS_KEY"
    decrypt_iboot "iBEC" "$FW_PKG/Firmware/dfu/iBEC.ipad4b.RELEASE.im4p" "$FW_DEC/iBEC.ipad4b.RELEASE.bin" "$IBEC_IV" "$IBEC_KEY"
    ensure_im4m_and_trustcache

    cat > "$FW_DIR/SOURCE.txt" <<EOF
Device: iPad4,4 (iPad mini 2 Wi-Fi, j85ap, Apple A7 / s5l8960x)
Firmware: iOS 10.3.3 (14G60)
IPSW URL: $IPSW_URL
IM4M/trustcache source: https://github.com/HoolockLinux/remote_boot (commit $REMOTE_BOOT_COMMIT)
ipsw tool: v${IPSW_TOOL_VERSION} (https://github.com/blacktop/ipsw)
This directory contains Apple firmware components and must NOT be committed or redistributed.
EOF

    if (( DO_PREP )); then
        note "building IMG4 boot artifacts..."
        M1N1_FW_DIR="$FW_DIR" "$SCRIPT_DIR/boot_m1n1.sh" --prep
    fi
    note "firmware ready in $FW_DIR"
}

main "$@"
