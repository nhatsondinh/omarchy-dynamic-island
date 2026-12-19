#!/usr/bin/env python3
import json, os, sys, time
from pathlib import Path

prev_cpu = None
prev_net = None
prev_net_t = None

def read(p, d=""):
    try:
        return Path(p).read_text().strip()
    except Exception:
        return d

def cpu():
    global prev_cpu
    lines = read('/proc/stat').splitlines()
    if not lines:
        return None
    parts = lines[0].split()[1:8]
    vals = [int(x) for x in parts]
    total = sum(vals)
    idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
    pct = None
    if prev_cpu:
        dt, di = total - prev_cpu[0], idle - prev_cpu[1]
        pct = round(max(0.0, min(100.0, 100.0 * (dt - di) / dt)), 1) if dt > 0 else 0.0
    prev_cpu = (total, idle)
    return pct

def mem():
    fields = {}
    for line in read('/proc/meminfo').splitlines():
        if ':' in line:
            k, v = line.split(':', 1)
            fields[k] = int(v.strip().split()[0]) * 1024
    total = fields.get('MemTotal', 0)
    avail = fields.get('MemAvailable', fields.get('MemFree', 0))
    used = max(0, total - avail)
    swap_total = fields.get('SwapTotal', 0)
    swap_free = fields.get('SwapFree', 0)
    swap_used = max(0, swap_total - swap_free)
    return {
        'total': total,
        'used': used,
        'available': avail,
        'percent': round(100.0 * used / total, 1) if total else None,
        'swap_total': swap_total,
        'swap_used': swap_used,
        'swap_percent': round(100.0 * swap_used / swap_total, 1) if swap_total else 0,
    }

def disk():
    try:
        st = os.statvfs('/')
        total = st.f_frsize * st.f_blocks
        free = st.f_frsize * st.f_bavail
        used = total - free
        return {
            'total': total,
            'used': used,
            'free': free,
            'percent': round(100.0 * used / total, 1) if total else None,
        }
    except Exception:
        return None

def _sensor_priority(name, label):
    n = f"{name} {label}".lower()
    if any(k in n for k in ['x86_pkg', 'package', 'tctl', 'tdie', 'coretemp', 'k10temp', 'cpu']):
        return 3
    if any(k in n for k in ['nvme', 'amdgpu', 'nouveau', 'radeon', 'iwlwifi', 'gpu']):
        return 2
    if any(k in n for k in ['acpitz', 'soc']):
        return 1
    return 0

def temps():
    raw = []
    for hw in sorted(Path('/sys/class/hwmon').glob('hwmon*')):
        name = read(hw / 'name', hw.name)
        for inp in sorted(hw.glob('temp*_input')):
            v = read(inp)
            if not v:
                continue
            try:
                c = float(v) / 1000.0
            except Exception:
                continue
            if c < -20 or c > 150:
                continue
            stem = inp.name.replace('_input', '')
            label = read(hw / (stem + '_label'), stem)
            raw.append({
                'name': name,
                'label': label,
                'value': round(c, 1),
                '_prio': _sensor_priority(name, label),
            })
    if not raw:
        for z in sorted(Path('/sys/class/thermal').glob('thermal_zone*')):
            try:
                c = float(read(z / 'temp')) / 1000.0
            except Exception:
                continue
            if c < -20 or c > 150:
                continue
            t = read(z / 'type', z.name)
            raw.append({
                'name': t,
                'label': t,
                'value': round(c, 1),
                '_prio': _sensor_priority(t, t),
            })

    # Pick primary CPU/system temperature: highest priority, preferring package over cores, then hottest
    best = None
    best_rank = (-1, -1, -999.0)
    for t in raw:
        n = f"{t['name']} {t['label']}".lower()
        is_pkg = 1 if ('package' in n or 'tctl' in n or 'x86_pkg' in n) else 0
        rank = (t['_prio'], is_pkg, t['value'])
        if rank > best_rank:
            best = t
            best_rank = rank

    # Sort items so CPU package/cores, NVMe, WiFi come first instead of getting buried behind acpitz
    raw.sort(key=lambda t: (-t['_prio'], -t['value'], t['name'], t['label']))
    items = [{'name': t['name'], 'label': t['label'], 'value': t['value']} for t in raw[:8]]
    return {'max': (best['value'] if best else None), 'items': items}

def net():
    global prev_net, prev_net_t
    rx = tx = 0
    for line in read('/proc/net/dev').splitlines()[2:]:
        if ':' not in line:
            continue
        iface, data = line.split(':', 1)
        iface = iface.strip()
        if iface == 'lo' or iface.startswith(('veth', 'docker', 'br-')):
            continue
        cols = data.split()
        if len(cols) >= 16:
            rx += int(cols[0])
            tx += int(cols[8])
    now = time.time()
    down = up = None
    if prev_net and prev_net_t:
        dt = max(0.1, now - prev_net_t)
        down = max(0.0, (rx - prev_net[0]) / dt)
        up = max(0.0, (tx - prev_net[1]) / dt)
    prev_net = (rx, tx)
    prev_net_t = now
    return {'down': down, 'up': up}

def platform_profile():
    return read('/sys/firmware/acpi/platform_profile', '')

def snap():
    return {
        'cpu': cpu(),
        'memory': mem(),
        'disk': disk(),
        'temp': temps(),
        'net': net(),
        'platform_profile': platform_profile(),
    }

# prime cpu/net
cpu()
net()

if '--once' in sys.argv:
    time.sleep(0.2)
    print(json.dumps(snap()), flush=True)
    raise SystemExit(0)

while True:
    time.sleep(2)
    print(json.dumps(snap()), flush=True)
