# Dynamic Island for Omarchy

A compact Dynamic Island bar widget for **Omarchy 4.5 / 4.6+** (`omarchy-shell` / Quickshell). Its matte-black notch sits flush with the top MenuBar, shows live media, notification, and battery activity, and expands on hover or click-to-pin into a multi-tab hub.

![Dynamic Island preview](preview.png)

## Features

- **Responsive notch**: Matte-black, half-pill silhouette aligned to the MenuBar height; width scales to 6/26 of the screen. Hover to open, click to pin/unpin, and middle-click to play or pause.
- **Multiple live activities**: Cycle between media, recent notifications, and battery state. Charging and low battery (20% or less while discharging) surface the percentage automatically.
- **Live media status**: MPRIS / `playerctl` track information and album art, an audio-reactive waveform, plus CPU usage and temperature beside it. The expanded Media tab includes a seekable progress bar and playback controls.
- **General tab**: Date and clock in the popup header, an opt-in structured weather card (icon, location, condition, temperature, feels-like, humidity, wind, daily min/max) via Open-Meteo with `omarchy-weather-status` fallback, and a compact monthly calendar. Weather requests stay off until enabled; a configured Omarchy location is used first, and automatic IP-based location is used only after opt-in.
- **Files tab**: Lightweight file reference tray stored in `$XDG_STATE_HOME/omarchy/plugins/io.github.nhatsondinh.dynamic-island/files.json` with quick-add from `~/Downloads`.
- **System tab**: Live CPU, Memory (including available RAM and swap), Storage, Network throughput, and a Memory Saver process list with confirmed graceful close, plus Clean RAM to request authorization before dropping reclaimable Linux filesystem caches; prioritized `hwmon` temperature sensors (`coretemp`, `nvme`, `iwlwifi`, `acpitz`), and **Thermal control** (3-mode `power-saver` / `balanced` / `performance` switcher + optional **Auto cool-down** guard with configurable threshold).
- **Toggles tab**: Stay awake, Do Not Disturb, Night light, Screen recording, Dictation, and plugin reload.
- **Notify tab**: Recent notification history sorted newest-first and grouped by app, with per-notification deletion and quick clear.

## What changed since 1.0.0

- **2.0.0** added the audio-reactive waveform and compact CPU / temperature readings to the bar.
- **2.1.0** introduced the glass appearance with colors that follow the active system theme.
- **3.0.0–3.0.1** reshaped the pill into a MenuBar-height notch, added cycling media / notification / battery activities, and improved notification sorting, grouping, and individual deletion. The General date and clock now sit in the popup header.
- **3.0.2** fixes notification deletion so the widget no longer rewrites Omarchy’s shared history file, and improves text contrast across light and dark themes.
- **3.1.0** adds available RAM and swap readings, Memory Saver for reviewing and gracefully closing selected user processes, and a separate Clean RAM action that requests authorization before dropping reclaimable filesystem caches.

## Installation

```bash
omarchy plugin add https://github.com/nhatsondinh/omarchy-dynamic-island --enable
omarchy bar put io.github.nhatsondinh.dynamic-island --section center
```

> Or place it in `centerEnd` with `--section centerEnd` if you want to keep the built-in clock centered. Run `omarchy restart shell` if a previous build was cached in memory.

## Usage

- **Hover** over the screen-edge pill to expand the Dynamic Island popup.
- **Left-click** the pill while open to pin it (`click` mode — click outside or click the pill again to dismiss).
- **Middle-click** the pill to play/pause media.
- Click the pill to cycle active media, notification, and battery activities. Switch popup tabs along the top row (`General`, `Media`, `Files`, `System`, `Toggles`, `Notify`).

## External Dependencies

- **Required**: `omarchy-shell` (Omarchy 4.5 / 4.6+), `python3` (standard library only — used by `monitor.py` and `weather.py`)
- **Optional (used when present)**:
  - `playerctl` for MPRIS fallback media metadata and seeking
  - `omarchy-powerprofiles-set` and `power-profiles-daemon` (`net.hadess.PowerProfiles` via `busctl`) for thermal/power mode switching
  - `omarchy-toggle-idle`, `omarchy-toggle-notification-silencing`, `omarchy-toggle-nightlight`, `omarchy-capture-screenrecording`, `omarchy-voxtype-config` for quick toggles
  - `omarchy-weather-location` / `omarchy-weather-status` for weather location/fallback

The Clean RAM control uses `pkexec` only after an in-widget confirmation to sync pending writes and ask Linux to drop reclaimable filesystem caches. It does not free application memory, and the next access to cached files may be slower. Weather requests stay disabled until enabled in the widget. When enabled, the plugin uses a configured Omarchy location first; if none is set, it may request an approximate location from `https://geo.omarchy.org/` and send the resulting coordinates to Open-Meteo. Requests contact fixed HTTPS endpoints (`https://geo.omarchy.org/`, `https://geocoding-api.open-meteo.com/`, and `https://api.open-meteo.com/`) with timeouts and response-size caps.

## Removal

```bash
omarchy plugin remove io.github.nhatsondinh.dynamic-island
```

Optionally remove saved file-tray references:

```bash
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/plugins/io.github.nhatsondinh.dynamic-island"
```

## License

MIT — see [LICENSE](LICENSE).
