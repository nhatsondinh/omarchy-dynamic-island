#!/usr/bin/env python3
"""List this user's largest processes or request a graceful process shutdown."""

import json
import os
import pathlib
import signal
import subprocess
import sys
import time

PROTECTED = {
    "systemd", "(sd-pam)", "dbus-daemon", "dbus-broker", "pipewire",
    "wireplumber", "hyprland", "xwayland", "quickshell", "omarchy-shell",
    "polkitd", "gpg-agent", "ssh-agent", "swayidle", "kwalletd",
}


def process_info(pid):
    base = pathlib.Path("/proc") / str(pid)
    try:
        comm = (base / "comm").read_text(encoding="utf-8").strip()
        argv = (base / "cmdline").read_bytes().split(b"\0")
        helper_names = {"monitor.py", "weather.py", "memory_saver.py", "notification_history.py"}
        if any(pathlib.Path(arg.decode("utf-8", "replace")).name in helper_names for arg in argv if arg):
            return None
        status = (base / "status").read_text(encoding="utf-8")
        uid_line = next(line for line in status.splitlines() if line.startswith("Uid:"))
        uid = int(uid_line.split()[1])
        rss_line = next((line for line in status.splitlines() if line.startswith("VmRSS:")), "")
        rss_kib = int(rss_line.split()[1]) if rss_line else 0
        stat = (base / "stat").read_text(encoding="utf-8")
        # comm is parenthesized and may contain spaces or parentheses.
        fields = stat[stat.rfind(")") + 2:].split()
        start_time = int(fields[19])
        return comm, uid, rss_kib * 1024, start_time
    except (OSError, StopIteration, ValueError, IndexError):
        return None


def list_processes():
    rows = []
    for entry in pathlib.Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        pid = int(entry.name)
        if pid <= 1 or pid == os.getpid():
            continue
        info = process_info(pid)
        if not info:
            continue
        name, uid, rss, start_time = info
        if uid != os.getuid() or name.casefold() in PROTECTED or rss <= 0:
            continue
        rows.append({"pid": pid, "name": name[:80], "rss": rss, "startTime": start_time})
    rows.sort(key=lambda row: row["rss"], reverse=True)
    print(json.dumps(rows[:6], ensure_ascii=False))


def terminate(argv):
    if len(argv) != 2:
        return 2
    try:
        pid = int(argv[0])
        expected_start = int(argv[1])
    except ValueError:
        return 2
    if pid <= 1:
        return 2
    info = process_info(pid)
    if not info:
        return 1
    name, uid, _rss, start_time = info
    if uid != os.getuid() or name.casefold() in PROTECTED or start_time != expected_start:
        return 1
    try:
        if hasattr(os, "pidfd_open") and hasattr(signal, "pidfd_send_signal"):
            pidfd = os.pidfd_open(pid, 0)
            try:
                current = process_info(pid)
                if not current or current[1] != os.getuid() or current[3] != expected_start:
                    return 1
                signal.pidfd_send_signal(pidfd, signal.SIGTERM)
            finally:
                os.close(pidfd)
        else:
            os.kill(pid, signal.SIGTERM)
    except (ProcessLookupError, PermissionError, OSError):
        return 1
    return 0


def memory_snapshot():
    try:
        fields = {}
        for line in pathlib.Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            if ":" not in line:
                continue
            key, value = line.split(":", 1)
            fields[key] = int(value.strip().split()[0]) * 1024
        total = fields.get("MemTotal", 0)
        available = fields.get("MemAvailable", 0)
        if total <= 0 or available < 0:
            return None
        return {"total": total, "available": available}
    except (OSError, ValueError, IndexError):
        return None


def clean_ram():
    before = memory_snapshot()
    if not before:
        print(json.dumps({"ok": False, "measured": False}))
        return 1

    # The command is fixed and contains no user-controlled arguments. The
    # authorization label is bound to this exact pkexec command for one minute.
    command = ["/usr/bin/bash", "-c", "/usr/bin/sync && echo 3 > /proc/sys/vm/drop_caches"]
    program = " ".join(command)
    reason = "Dynamic Island requests clearing reclaimable Linux memory caches"
    try:
        expected = subprocess.run(
            ["omarchy-shell", "-q", "omarchy.polkit", "expect", program, reason],
            check=False,
            capture_output=True,
            text=True,
            timeout=10,
        )
        if expected.returncode != 0:
            print(json.dumps({"ok": False, "measured": False}))
            return 1
        cleaned = subprocess.run(
            ["pkexec", *command], check=False, capture_output=True, text=True
        )
        if cleaned.returncode != 0:
            print(json.dumps({"ok": False, "measured": False}))
            return cleaned.returncode or 1
    except (OSError, subprocess.TimeoutExpired):
        print(json.dumps({"ok": False, "measured": False}))
        return 1

    time.sleep(1.0)
    after = memory_snapshot()
    if not after:
        print(json.dumps({"ok": True, "measured": False}))
        return 0
    print(json.dumps({
        "ok": True,
        "measured": True,
        "available_delta": after["available"] - before["available"],
        "total_bytes": after["total"],
    }))
    return 0


def main(argv):
    if argv == ["list"]:
        list_processes()
        return 0
    if argv and argv[0] == "terminate":
        return terminate(argv[1:])
    if argv == ["clean"]:
        return clean_ram()
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
