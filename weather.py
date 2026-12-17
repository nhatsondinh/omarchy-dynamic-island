#!/usr/bin/env python3
"""Fetch structured weather data for tobi.dynamic-island using Omarchy's location and Open-Meteo."""
import json
import os
import re
import subprocess
import urllib.parse
import urllib.request
from pathlib import Path

USER_AGENT = "omarchy-shell (+https://github.com/omacom/omarchy)"
MAX_BYTES = 65536
TIMEOUT = 5


def _clean_text(val, max_len=80):
    s = re.sub(r"[\x00-\x1f<>]", "", str(val or "")).strip()
    return s[:max_len]


def _num(val):
    try:
        n = float(val)
        return n if abs(n) < 1e6 else None
    except Exception:
        return None


def _get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
        raw = resp.read(MAX_BYTES).decode("utf-8", errors="replace")
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("unexpected json root")
    return data


def _read_configured_location():
    state_home = Path(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"))
    loc_file = state_home / "omarchy/settings/weather.json"
    try:
        data = json.loads(loc_file.read_text(encoding="utf-8")[:MAX_BYTES])
    except Exception:
        return None
    if not isinstance(data, dict):
        return None
    name = _clean_text(data.get("name", ""), 64)
    lat = _num(data.get("latitude"))
    lon = _num(data.get("longitude"))
    if lat is not None and (lat < -90 or lat > 90):
        lat = None
    if lon is not None and (lon < -180 or lon > 180):
        lon = None
    if name or (lat is not None and lon is not None):
        return {"name": name, "lat": lat, "lon": lon}
    return None


def _detect_location():
    try:
        geo = _get_json("https://geo.omarchy.org/")
        name = _clean_text(geo.get("name") or geo.get("city") or "", 64)
        lat = _num(geo.get("latitude"))
        lon = _num(geo.get("longitude"))
        if lat is not None and lon is not None:
            return {"name": name, "lat": lat, "lon": lon}
    except Exception:
        pass
    try:
        res = subprocess.run(
            ["omarchy-weather-location"],
            capture_output=True,
            text=True,
            timeout=4,
            check=False,
        )
        name = _clean_text(res.stdout, 64)
        if res.returncode == 0 and name:
            return {"name": name, "lat": None, "lon": None}
    except Exception:
        pass
    return None


def _geocode_name(name):
    if not name:
        return None
    q = urllib.parse.urlencode({"name": name, "count": 1, "language": "en", "format": "json"})
    data = _get_json(f"https://geocoding-api.open-meteo.com/v1/search?{q}")
    results = data.get("results")
    if isinstance(results, list) and results:
        r = results[0]
        if isinstance(r, dict):
            lat = _num(r.get("latitude"))
            lon = _num(r.get("longitude"))
            r_name = _clean_text(r.get("name") or name, 64)
            if lat is not None and lon is not None:
                return {"name": r_name, "lat": lat, "lon": lon}
    return None


def _fetch_open_meteo(loc):
    q = urllib.parse.urlencode({
        "latitude": f"{loc['lat']:.5f}",
        "longitude": f"{loc['lon']:.5f}",
        "current": "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day",
        "daily": "weather_code,temperature_2m_max,temperature_2m_min",
        "forecast_days": 1,
        "timezone": "auto",
    })
    data = _get_json(f"https://api.open-meteo.com/v1/forecast?{q}")
    cur = data.get("current") or {}
    daily = data.get("daily") or {}
    temp = _num(cur.get("temperature_2m"))
    if temp is None:
        raise ValueError("missing temperature")
    feels = _num(cur.get("apparent_temperature"))
    hum = _num(cur.get("relative_humidity_2m"))
    wind = _num(cur.get("wind_speed_10m"))
    code = cur.get("weather_code")
    code = int(code) if isinstance(code, (int, float)) else None
    is_day = bool(cur.get("is_day", 1))
    tmin = None
    tmax = None
    if isinstance(daily.get("temperature_2m_min"), list) and daily["temperature_2m_min"]:
        tmin = _num(daily["temperature_2m_min"][0])
    if isinstance(daily.get("temperature_2m_max"), list) and daily["temperature_2m_max"]:
        tmax = _num(daily["temperature_2m_max"][0])
    return {
        "ok": True,
        "source": "open-meteo",
        "location": loc["name"] or "Local",
        "temp_c": round(temp, 1),
        "feels_c": round(feels, 1) if feels is not None else None,
        "humidity": round(hum) if hum is not None else None,
        "wind_kmh": round(wind, 1) if wind is not None else None,
        "code": code,
        "is_day": is_day,
        "temp_min_c": round(tmin, 1) if tmin is not None else None,
        "temp_max_c": round(tmax, 1) if tmax is not None else None,
        "summary": "",
        "error": "",
    }


def _fallback_status():
    for cmd in ("/usr/share/omarchy/bin/omarchy-weather-status", "omarchy-weather-status"):
        try:
            res = subprocess.run([cmd], capture_output=True, text=True, timeout=6, check=False)
            out = _clean_text(res.stdout, 120)
            if res.returncode == 0 and out and "unavailable" not in out.lower():
                return {
                    "ok": True,
                    "source": "omarchy-weather-status",
                    "location": "",
                    "temp_c": None,
                    "feels_c": None,
                    "humidity": None,
                    "wind_kmh": None,
                    "code": None,
                    "is_day": True,
                    "temp_min_c": None,
                    "temp_max_c": None,
                    "summary": out,
                    "error": "",
                }
        except Exception:
            continue
    return None


def main():
    try:
        loc = _read_configured_location() or _detect_location()
        if loc and (loc["lat"] is None or loc["lon"] is None) and loc["name"]:
            loc = _geocode_name(loc["name"]) or loc
        if loc and loc.get("lat") is not None and loc.get("lon") is not None:
            print(json.dumps(_fetch_open_meteo(loc)))
            return
    except Exception as exc:
        err = _clean_text(str(exc), 80)
    else:
        err = "no location"

    fb = _fallback_status()
    if fb:
        print(json.dumps(fb))
        return

    print(json.dumps({
        "ok": False,
        "source": "",
        "location": "",
        "temp_c": None,
        "feels_c": None,
        "humidity": None,
        "wind_kmh": None,
        "code": None,
        "is_day": True,
        "temp_min_c": None,
        "temp_max_c": None,
        "summary": "",
        "error": err or "unavailable",
    }))


if __name__ == "__main__":
    main()
