#!/usr/bin/env python3
"""Reset the USB port of an A7 iPad after gaster-worker's checkm8 PATCH.

Ported from OrchardLinux/tools crates/runtime/src/replug.rs (watch_gaster):
- after PATCH, when gaster-worker starts waiting for the USB handle again,
  give the device `settle` seconds to come back by itself;
- if it does not, switch the hub port's `disable` off and on up to `attempts`
  times, waiting `wait` seconds after each reset;
- also set bit 0 (USB_PORT_QUIRK_OLD_SCHEME) of the port's `quirks`.
"""
import argparse
import glob
import os
import sys
import time
from pathlib import Path


def say(msg: str) -> None:
    print(f"[usb-watch] {msg}", file=sys.stderr, flush=True)


def read_text(path: Path) -> str:
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def read_usb_id(dev: Path) -> tuple[str, str]:
    return read_text(dev / "idVendor").lower(), read_text(dev / "idProduct").lower()


def apple_devices() -> list[str]:
    found = []
    for name in glob.glob("/sys/bus/usb/devices/*"):
        try:
            vid, _ = read_usb_id(Path(name))
        except OSError:
            continue
        if vid == "05ac":
            found.append(Path(name).name)
    return found


def find_dfu_port() -> tuple[Path, Path] | None:
    for name in glob.glob("/sys/bus/usb/devices/*"):
        dev = Path(name)
        try:
            vid, pid = read_usb_id(dev)
        except OSError:
            continue
        if vid == "05ac" and pid == "1227":
            try:
                port = (dev / "port").resolve(strict=True)
            except OSError:
                continue
            disable = port / "disable"
            quirks = port / "quirks"
            if disable.exists():
                return disable, quirks
    return None


def set_old_scheme(quirks: Path) -> None:
    try:
        raw = quirks.read_text().strip()
        value = (int(raw, 16) if raw else 0) | 1
        quirks.write_text(f"{value:x}\n")
        say(f"port quirks: {quirks} = {quirks.read_text().strip()}")
    except OSError as exc:
        say(f"could not set old-scheme quirk on {quirks}: {exc}")


def pid_alive(pid: int | None) -> bool:
    if pid is None:
        return True
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--log", required=True, help="gaster-worker output log")
    ap.add_argument("--pid", type=int, help="exit once this worker pid exits")
    ap.add_argument("--port-disable", help="override port disable sysfs path")
    ap.add_argument("--settle", type=float, default=10.0)
    ap.add_argument("--wait", type=float, default=5.0)
    ap.add_argument("--off", type=float, default=0.5)
    ap.add_argument("--attempts", type=int, default=3)
    ap.add_argument("--max-time", type=float, default=240.0)
    args = ap.parse_args()

    log_path = Path(args.log)
    port = None
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        port = find_dfu_port()
        if port or args.port_disable:
            break
        if not pid_alive(args.pid):
            return 0
        time.sleep(0.1)

    if args.port_disable:
        disable = Path(args.port_disable)
        quirks = disable.parent / "quirks"
    elif port:
        disable, quirks = port
    else:
        say("no DFU device/port found; port reset watcher disabled")
        return 0

    say(f"port control: {disable}")
    set_old_scheme(quirks)

    offset = 0
    pending = ""
    saw_patch = False
    awaiting_since: float | None = None
    next_action = 0.0
    resets = 0
    started = time.monotonic()

    def clear_wait(reason: str) -> None:
        nonlocal awaiting_since, next_action, resets, saw_patch
        if awaiting_since is not None:
            say(reason)
        awaiting_since = None
        next_action = 0.0
        resets = 0
        saw_patch = False

    try:
        while time.monotonic() - started < args.max_time:
            if not pid_alive(args.pid):
                break

            if log_path.exists():
                try:
                    with log_path.open("rb") as fh:
                        fh.seek(offset)
                        data = fh.read()
                        offset += len(data)
                    if data:
                        pending += data.decode("utf-8", "replace")
                        lines = pending.splitlines(keepends=True)
                        pending = ""
                        if lines and not lines[-1].endswith(("\n", "\r")):
                            pending = lines.pop()
                        for raw_line in lines:
                            line = raw_line.rstrip("\r\n")
                            if "Stage: PATCH" in line:
                                saw_patch = True
                            elif "Waiting for the USB handle" in line and saw_patch and awaiting_since is None:
                                awaiting_since = time.monotonic()
                                resets = 0
                                next_action = awaiting_since + args.settle
                                say(f"device dropped after PATCH; waiting {args.settle:g} s for it to come back")
                            elif "Found the USB handle" in line and awaiting_since is not None and apple_devices():
                                clear_wait("device came back")
                except OSError as exc:
                    say(f"log read error: {exc}")

            now = time.monotonic()
            if awaiting_since is not None:
                if apple_devices():
                    clear_wait(f"device came back after {now - awaiting_since:.1f} s")
                elif now >= next_action:
                    if resets < args.attempts:
                        try:
                            disable.write_text("1\n")
                            time.sleep(args.off)
                            disable.write_text("0\n")
                        except OSError as exc:
                            say(f"port reset failed: {exc}")
                            clear_wait("port reset unavailable")
                        else:
                            resets += 1
                            next_action = time.monotonic() + args.wait
                            say(f"USB port reset {resets}/{args.attempts}: off/on, "
                                f"{time.monotonic() - awaiting_since:.1f} s after PATCH")
                    else:
                        clear_wait(f"gave up after {resets} port resets; device did not come back")
            time.sleep(0.1)
    finally:
        try:
            if disable.exists() and disable.read_text().strip() == "1":
                disable.write_text("0\n")
        except OSError:
            pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
