#!/usr/bin/env python3
"""Read notification history and store Dynamic Island-only hidden entries."""

import fcntl
import hashlib
import json
import os
import pathlib
import sys
import tempfile

STATE_HOME = pathlib.Path(os.environ.get("XDG_STATE_HOME") or (pathlib.Path.home() / ".local/state"))
HISTORY_PATH = STATE_HOME / "omarchy/notifications/history.json"
PLUGIN_STATE_DIR = STATE_HOME / "omarchy/plugins/io.github.nhatsondinh.dynamic-island"
HIDDEN_PATH = PLUGIN_STATE_DIR / "hidden-notifications.json"
LOCK_PATH = PLUGIN_STATE_DIR / "hidden-notifications.lock"
MAX_HISTORY_BYTES = 2 * 1024 * 1024
MAX_HIDDEN_ENTRIES = 5000


def read_json_array(path, max_bytes):
    try:
        if path.stat().st_size > max_bytes:
            return None
        value = json.loads(path.read_text(encoding="utf-8") or "[]")
        return value if isinstance(value, list) else None
    except FileNotFoundError:
        return []
    except (OSError, UnicodeError, json.JSONDecodeError):
        return None


def history_rows():
    rows = read_json_array(HISTORY_PATH, MAX_HISTORY_BYTES)
    return [row for row in rows if isinstance(row, dict)] if rows is not None else None


def row_key(row):
    value = row.get("key")
    return str(value if value is not None else (row.get("originalId") or ""))


def row_time(row):
    for field in ("ts", "time", "closed_ts"):
        try:
            value = float(row.get(field) or 0)
            if value > 1_000_000_000_000:
                value /= 1000
            if value:
                return value
        except (TypeError, ValueError):
            pass
    return 0.0


def row_fingerprint(row):
    fields = [
        row_key(row),
        format(row_time(row), ".6f"),
        str(row.get("summary") or ""),
        str(row.get("body") or row.get("bodyLine") or ""),
    ]
    payload = json.dumps(fields, ensure_ascii=False, separators=(",", ":"))
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def hidden_fingerprints():
    values = read_json_array(HIDDEN_PATH, 1024 * 1024)
    if values is None:
        return set()
    return {value for value in values if isinstance(value, str) and len(value) == 64}


def write_hidden(values):
    PLUGIN_STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd, temp_name = tempfile.mkstemp(prefix=".hidden-notifications-", dir=PLUGIN_STATE_DIR)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(sorted(values)[-MAX_HIDDEN_ENTRIES:], stream, ensure_ascii=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp_name, HIDDEN_PATH)
        dir_fd = os.open(PLUGIN_STATE_DIR, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    except Exception:
        try:
            os.unlink(temp_name)
        except OSError:
            pass
        raise


def mutate(mode, target=""):
    PLUGIN_STATE_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    with open(LOCK_PATH, "a", encoding="utf-8") as lock:
        os.chmod(LOCK_PATH, 0o600)
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        rows = history_rows()
        if rows is None:
            return 1
        current = {row_fingerprint(row) for row in rows}
        hidden = hidden_fingerprints() & current
        if mode == "delete":
            hidden.update(row_fingerprint(row) for row in rows if row_key(row) == target)
        elif mode == "clear":
            hidden.update(current)
        else:
            return 2
        write_hidden(hidden)
    return 0


def timestamp(row):
    value = row_time(row)
    return value


def list_notifications():
    rows = history_rows()
    if rows is None:
        print("[]")
        return 0
    hidden = hidden_fingerprints()
    normalized = []
    for row in rows:
        key = row_key(row)
        if not key or row_fingerprint(row) in hidden:
            continue
        normalized.append({
            "app": str(row.get("app") or row.get("app_name") or "Unknown app").strip() or "Unknown app",
            "key": key,
            "summary": str(row.get("summary") or ""),
            "body": str(row.get("body") or row.get("bodyLine") or ""),
            "time": timestamp(row),
        })
    normalized.sort(key=lambda row: row["time"], reverse=True)
    groups = []
    by_app = {}
    for row in normalized[:100]:
        key = row["app"].casefold()
        if key not in by_app:
            by_app[key] = {"app": row["app"], "count": 0, "time": row["time"], "items": []}
            groups.append(by_app[key])
        group = by_app[key]
        group["count"] += 1
        if len(group["items"]) < 3:
            group["items"].append(row)
    print(json.dumps(groups[:12], ensure_ascii=False))
    return 0


def main(argv):
    if not argv or argv[0] == "list":
        return list_notifications()
    if argv[0] == "delete" and len(argv) == 2:
        return mutate("delete", argv[1])
    if argv[0] == "clear" and len(argv) == 1:
        return mutate("clear")
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
