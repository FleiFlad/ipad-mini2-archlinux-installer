#!/usr/bin/env bash
# Offline mock tests for scripts/checkm8.sh (no USB device required).
# Used locally and in GitHub Actions CI.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
CHECKM8="$ROOT_DIR/scripts/checkm8.sh"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/checkm8-mock.XXXXXX")"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

fail() { echo "[-] TEST FAILED: $*" >&2; exit 1; }
pass() { echo "[+] $*"; }

cat > "$TMP/irecovery" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-q" ]]; then
    echo "ECID: 0x1234567890"
    echo "CPID: 0x8960"
    echo "BDID: 0x0a"
    echo "MODEL: iPad4,4"
    [[ -f "${MOCK_STATE:?}.pwned" ]] && echo "PWND:[gaster]"
fi
exit 0
EOF

cat > "$TMP/gaster-worker" <<'EOF'
#!/usr/bin/env bash
echo "mock worker: usb_timeout=$ORCHARD_GASTER_USB_TIMEOUT abort_min=$ORCHARD_GASTER_ABORT_MIN abort_max=$ORCHARD_GASTER_ABORT_MAX raise=${ORCHARD_GASTER_ABORT_RAISE:-unset}"
if [[ -n "${MOCK_PATCH_FAIL:-}" ]]; then
    echo "Stage: PATCH"
    echo "PATCH failed after 3 RESET attempts"
    exit 4
fi
echo "Stage: SPRAY"
echo "Stage: PATCH"
if [[ "$ORCHARD_GASTER_USB_TIMEOUT" == "${MOCK_SUCCESS_USB:-10}" && "${ORCHARD_GASTER_ABORT_RAISE:-false}" == "${MOCK_SUCCESS_RAISE:-false}" ]]; then
    echo "Now you can boot untrusted images."
    : > "${MOCK_STATE:?}.pwned"
    exit 0
fi
exit 1
EOF
chmod +x "$TMP/irecovery" "$TMP/gaster-worker"

run_checkm8() {
    env \
        MOCK_STATE="$TMP/state" \
        CHECKM8_GASTER_WORKER="$TMP/gaster-worker" \
        CHECKM8_IRECOVERY="$TMP/irecovery" \
        CHECKM8_LOG_DIR="$TMP/logs" \
        CHECKM8_TIMING_ENV="$TMP/timing.env" \
        CHECKM8_NO_SUDO=1 \
        CHECKM8_ALERTS=0 \
        timeout 60 "$CHECKM8" --timeout 5 "$@"
}

# --- Test 1: first profile fails, second profile (usb-10) wins and is saved ---
rm -f "$TMP/state.pwned" "$TMP/timing.env"; rm -rf "$TMP/logs"
run_checkm8 > "$TMP/test1.out" 2>&1 || fail "test1: checkm8 returned non-zero"
grep -q "attempt 1/8: profile 'proven-5-0-5'" "$TMP/test1.out" || fail "test1: proven profile was not tried first"
grep -q "profile 'usb-10'" "$TMP/test1.out" || fail "test1: usb-10 fallback was not tried"
grep -q "SUCCESS: PWND:\[gaster\] confirmed (profile 'usb-10')" "$TMP/test1.out" || fail "test1: success not confirmed"
grep -q '^LABEL=usb-10$' "$TMP/timing.env" || fail "test1: timing.env missing LABEL=usb-10"
grep -q '^USB_TIMEOUT=10$' "$TMP/timing.env" || fail "test1: timing.env missing USB_TIMEOUT=10"
pass "failover selects and persists usb-10"

# --- Test 2: saved profile is tried first on the next run ---
rm -f "$TMP/state.pwned"; rm -rf "$TMP/logs"
run_checkm8 > "$TMP/test2.out" 2>&1 || fail "test2: checkm8 returned non-zero"
grep -q "attempt 1/8: profile 'usb-10'" "$TMP/test2.out" || fail "test2: saved profile was not tried first"
if grep -q "proven-5-0-5" "$TMP/test2.out"; then fail "test2: proven profile should not be tried after saved success"; fi
pass "saved timing profile is reused first"

# --- Test 3: rc=4 (PATCH failed) stops immediately without trying more profiles ---
rm -f "$TMP/state.pwned" "$TMP/timing.env"; rm -rf "$TMP/logs"
set +e
MOCK_PATCH_FAIL=1 run_checkm8 > "$TMP/test3.out" 2>&1
rc=$?
set -e
[[ "$rc" -eq 4 ]] || fail "test3: expected exit code 4, got $rc"
[[ "$(grep -c 'attempt=' "$TMP/logs/checkm8-summary.log")" -eq 2 ]] || fail "test3: expected exactly one attempt in summary"
if grep -q "attempt 2/" "$TMP/test3.out"; then fail "test3: tried another profile after rc=4"; fi
pass "rc=4 stops immediately"

# --- Test 4: dry-run/list-profiles work ---
list_out="$(CHECKM8_TIMING_ENV="$TMP/nonexistent" "$CHECKM8" --list-profiles)"
grep -q '^proven-5-0-5 5 0 5 false$' <<<"$list_out" || fail "test4: list-profiles output wrong"
CHECKM8_TIMING_ENV="$TMP/nonexistent" "$CHECKM8" --dry-run > "$TMP/test4.out" 2>&1 || fail "test4: dry-run failed"
pass "list-profiles and dry-run work"

echo "[+] all checkm8 mock tests passed"
