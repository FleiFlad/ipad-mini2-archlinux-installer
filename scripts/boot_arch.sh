#!/usr/bin/env bash
# Boot an already-installed Arch Linux ARM system on iPad mini 2 Wi-Fi
# (iPad4,4 / j85ap / Apple A7 s5l8960x).
#
# Flow: DFU -> boot_m1n1.sh (checkm8 + m1n1) -> wait for /dev/ttyACM*
#       -> linux.py (kernel/Image.gz + s5l8960x-j85.dtb + initramfs-arch.cpio.gz)
#       -> wait for USB gadget network -> configure host 172.16.42.2/24
#       -> wait for SSH on root@172.16.42.1 (password 1234) and verify services.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"

WAIT_DFU="${WAIT_DFU:-120}"
DRY_RUN=0
NO_SUDO="${NO_SUDO:-0}"
M1N1_ARGS=()
BOOTARGS="console=tty0 console=ttySAC0,115200 earlycon loglevel=7 root=LABEL=pmos_root rw"
IPAD_USER="${IPAD_USER:-root}"
IPAD_PASS="${IPAD_PASS:-1234}"
IPAD_HOST="172.16.42.1"
HOST_USB_IP="172.16.42.2"
LOG_DIR="${BOOT_ARCH_LOG_DIR:-$ROOT_DIR/logs}"

die() { echo "[-] boot_arch: $*" >&2; exit 1; }
note() { echo "[*] boot_arch: $*"; }

usage() {
    cat <<'EOF'
Usage: scripts/boot_arch.sh [options]

Загружает установленную на iPad mini 2 Arch Linux ARM (пользователь root,
пароль 1234).  Требует, чтобы установка уже была выполнена (scripts/boot_arch.sh
можно запускать повторно сколько угодно раз — eMMC не изменяется).

Options:
  --wait N      ждать iPad в DFU до N секунд (по умолчанию 120)
  --no-pwn      не запускать checkm8 (iPad уже в pwned DFU)
  --dry-run     проверить файлы и показать план, не трогая USB
  -h, --help    эта справка

Этапы:
  1) boot_m1n1.sh: DFU -> checkm8 -> m1n1
  2) /dev/ttyACM* (USB-прокси m1n1)
  3) linux.py: Image.gz + s5l8960x-j85.dtb + initramfs-arch.cpio.gz
  4) USB gadget network (NCM 05ac:4142 / RNDIS 0525:a4a2), хост 172.16.42.2/24
  5) ожидание SSH 172.16.42.1:22 и проверка системы (best-effort)
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --wait)
                [[ $# -ge 2 ]] || die "--wait требует число секунд"
                WAIT_DFU="$2"
                [[ "$WAIT_DFU" =~ ^[0-9]+$ ]] || die "--wait: ожидается целое число"
                shift 2
                ;;
            --no-pwn)
                M1N1_ARGS+=(--no-pwn)
                shift
                ;;
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "неизвестный параметр: $1 (см. --help)"
                ;;
        esac
    done
}

usb_net_if() {
    local n dev v p
    for n in /sys/class/net/*; do
        [[ -e "$n" ]] || continue
        dev="${n##*/}"
        v="$(cat "$n/device/../idVendor" 2>/dev/null || true)"
        p="$(cat "$n/device/../idProduct" 2>/dev/null || true)"
        case "$v:$p" in
            05ac:4142|0525:a4a2) echo "$dev"; return 0 ;;
        esac
    done
    return 1
}

find_ttyacm() {
    local i dev
    for i in $(seq 1 120); do
        if [[ -c /dev/ttyACM0 ]]; then echo /dev/ttyACM0; return 0; fi
        dev="$(compgen -G '/dev/ttyACM*' 2>/dev/null | head -n1 || true)"
        if [[ -n "$dev" && -c "$dev" ]]; then echo "$dev"; return 0; fi
        sleep 0.5
    done
    return 1
}

verify_ssh() {
    local askdir rc output
    command -v ssh >/dev/null 2>&1 || { note "ssh-клиент не найден; проверьте вход вручную"; return 0; }
    askdir="$(mktemp -d "${TMPDIR:-/tmp}/ipad-boot-arch-askpass.XXXXXX")"
    cat > "$askdir/askpass.sh" <<'EOF'
#!/bin/sh
echo 1234
EOF
    chmod 700 "$askdir"
    chmod 500 "$askdir/askpass.sh"
    output="$(
        timeout 30 env SSH_ASKPASS="$askdir/askpass.sh" SSH_ASKPASS_REQUIRE=force \
            setsid -w ssh -o StrictHostKeyChecking=no \
                -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
                -o PreferredAuthentications=password -o PubkeyAuthentication=no \
                -o ConnectTimeout=8 "${IPAD_USER}@${IPAD_HOST}" \
                'export PATH=/usr/bin:/usr/sbin:/bin:/sbin;
                 echo "hostname=$(hostname)";
                 echo "kernel=$(uname -r)";
                 echo "sshd=$(systemctl is-active sshd 2>/dev/null)";
                 echo "NetworkManager=$(systemctl is-active NetworkManager 2>/dev/null)";
                 echo "boot=$(ls /boot/Image.gz /boot/s5l8960x-j85.dtb /boot/initramfs-arch.cpio.gz 2>/dev/null | tr "\n" " ")";
                 echo "swap=$(swapon --show --noheadings 2>/dev/null | tr "\n" " ")";
                 echo "disk=$(df -h / 2>/dev/null | tail -n1)"' 2>&1
    )" || rc=$?
    rc="${rc:-0}"
    rm -rf "$askdir"
    if [[ "$rc" -eq 0 && -n "$output" ]]; then
        note "проверка по SSH:"
        while IFS= read -r line; do echo "    $line"; done <<<"$output"
        return 0
    fi
    note "SSH-проверка не удалась (rc=$rc)${output:+: $output}"
    return 1
}

main() {
    parse_args "$@"

    local f
    for f in \
        "$ROOT_DIR/kernel/Image.gz" \
        "$ROOT_DIR/kernel/s5l8960x-j85.dtb" \
        "$ROOT_DIR/kernel/initramfs-arch.cpio.gz" \
        "$ROOT_DIR/m1n1/proxyclient/tools/linux.py" \
        "$SCRIPT_DIR/boot_m1n1.sh"; do
        [[ -f "$f" ]] || die "не найден файл: $f"
    done

    if (( DRY_RUN )); then
        note "dry-run: boot_m1n1.sh --wait $WAIT_DFU --dry-run ${M1N1_ARGS[*]:-}"
        "$SCRIPT_DIR/boot_m1n1.sh" --wait "$WAIT_DFU" --dry-run "${M1N1_ARGS[@]}"
        echo "  + python3 -u $ROOT_DIR/m1n1/proxyclient/tools/linux.py -b \"$BOOTARGS\" \\"
        echo "        $ROOT_DIR/kernel/Image.gz $ROOT_DIR/kernel/s5l8960x-j85.dtb $ROOT_DIR/kernel/initramfs-arch.cpio.gz"
        note "dry-run завершён; устройство не изменялось."
        exit 0
    fi

    if [[ "${EUID:-$(id -u)}" -ne 0 && "$NO_SUDO" != "1" ]]; then
        if command -v sudo >/dev/null 2>&1; then
            note "для USB/DFU нужен root; перезапускаю через sudo..."
            exec sudo -E -- "$SCRIPT_DIR/$(basename -- "${BASH_SOURCE[0]}")" "$@"
        fi
        die "нужен root (sudo не найден)"
    fi

    command -v python3 >/dev/null 2>&1 || die "python3 не найден"
    mkdir -p "$LOG_DIR"

    note "Шаг 1/5: DFU -> checkm8 -> m1n1 (boot_m1n1.sh)"
    "$SCRIPT_DIR/boot_m1n1.sh" --wait "$WAIT_DFU" "${M1N1_ARGS[@]}"

    note "Шаг 2/5: ожидание USB-прокси m1n1 (/dev/ttyACM*)"
    local dev
    dev="$(find_ttyacm)" || die "не найден /dev/ttyACM* (m1n1 proxy). Смотрите logs/ и dmesg | tail."
    note "m1n1 proxy: $dev"
    lsusb 2>/dev/null | grep -E '1209:316d|05ac:1227' || true

    note "Шаг 3/5: загрузка установленной Arch Linux ARM"
    local log="$LOG_DIR/boot_arch-linux.log" rc=0
    set +e
    timeout 240 env \
        PYTHONPATH="$ROOT_DIR/tools/pylibs:$ROOT_DIR/m1n1/proxyclient" \
        M1N1DEVICE="$dev" M1N1TIMEOUT=10 M1N1_SKIP_PMU_RESET=1 \
        python3 -u "$ROOT_DIR/m1n1/proxyclient/tools/linux.py" \
        -b "$BOOTARGS" \
        "$ROOT_DIR/kernel/Image.gz" \
        "$ROOT_DIR/kernel/s5l8960x-j85.dtb" \
        "$ROOT_DIR/kernel/initramfs-arch.cpio.gz" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    set -e
    if [[ "$rc" -ne 0 ]]; then
        echo "[!] linux.py завершился с rc=$rc (termios error после kboot обычно безвреден)"
    fi

    note "Шаг 4/5: ожидание USB gadget network и настройка сети хоста"
    local iface="" i
    for i in $(seq 1 120); do
        iface="$(usb_net_if || true)"
        [[ -n "$iface" ]] && break
        sleep 1
    done
    if [[ -n "$iface" ]]; then
        note "USB gadget network: $iface"
        ip link set "$iface" up || true
        ip addr replace "${HOST_USB_IP}/24" dev "$iface"

        # Best-effort NAT so the tablet can reach the internet via the host.
        local out_if=""
        out_if="$(ip route show default 2>/dev/null | awk 'NR==1 { for (i=1; i<=NF; i++) if ($i=="dev") { print $(i+1); exit } }')"
        if [[ -n "$out_if" ]] && command -v iptables >/dev/null 2>&1; then
            sysctl -qw net.ipv4.ip_forward=1 || true
            iptables -t nat -C POSTROUTING -s 172.16.42.0/24 -o "$out_if" -j MASQUERADE 2>/dev/null || \
                iptables -t nat -A POSTROUTING -s 172.16.42.0/24 -o "$out_if" -j MASQUERADE 2>/dev/null || true
            iptables -C FORWARD -s 172.16.42.0/24 -o "$out_if" -j ACCEPT 2>/dev/null || \
                iptables -I FORWARD 1 -s 172.16.42.0/24 -o "$out_if" -j ACCEPT 2>/dev/null || true
            iptables -C FORWARD -d 172.16.42.0/24 -i "$out_if" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \
                iptables -I FORWARD 2 -d 172.16.42.0/24 -i "$out_if" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true
            note "NAT: 172.16.42.0/24 -> $out_if (best-effort)"
        fi
    else
        echo "[!] USB gadget network (05ac:4142 / 0525:a4a2) не найден; проверьте lsusb и $log"
    fi

    note "Шаг 5/5: ожидание SSH ${IPAD_HOST}:22 (до 300с; первый запуск после fsck может быть медленным)"
    local ok=0
    for i in $(seq 1 300); do
        if timeout 2 bash -c "exec 3<>/dev/tcp/${IPAD_HOST}/22" 2>/dev/null; then
            ok=1
            break
        fi
        if (( i % 30 == 0 )); then
            note "жду SSH... ${i}s"
        fi
        sleep 1
    done
    if [[ "$ok" -eq 1 ]]; then
        echo "[+] Arch Linux ARM загружена: ssh ${IPAD_USER}@${IPAD_HOST} (пароль ${IPAD_PASS})"
        note "лог загрузки: $log"
        verify_ssh || true
    else
        echo "[!] SSH пока недоступен (ожидался ${IPAD_HOST}:22)."
        echo "    Проверьте: ping ${IPAD_HOST}, ip -br addr, $log"
        exit 2
    fi
}

main "$@"
