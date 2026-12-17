# Dynamic Island for Omarchy

A compact, screen-edge Dynamic Island bar widget for **Omarchy 4.5 / 4.6+** (`omarchy-shell` / Quickshell). It rests flush against the edge of your display as a minimal pill and expands smoothly on hover (or click-to-pin) into a multi-tab hub.

![Dynamic Island preview](preview.png)

## Features

- **Screen-edge pill with hover expand**: Anchors flush to the active bar edge (`top`, `bottom`, `left`, or `right`). Hover to open, move freely into the card, or left-click to pin/unpin. Middle-click toggles media play/pause.
- **General tab**: Current date & time at the top, an opt-in structured weather card (icon, location, condition, temperature, feels-like, humidity, wind, daily min/max) via Open-Meteo with `omarchy-weather-status` fallback, and a compact monthly calendar. Weather requests stay off until enabled; a configured Omarchy location is used first, and automatic IP-based location is used only after opt-in.
- **Media tab**: Live MPRIS / `playerctl` track info, album art, seekable progress bar, and playback controls.
- **Files tab**: Lightweight file reference tray stored in `$XDG_STATE_HOME/omarchy/plugins/io.github.nhatsondinh.dynamic-island/files.json` with quick-add from `~/Downloads`.
- **System tab**: Live CPU, Memory, Storage, Network throughput, prioritized `hwmon` temperature sensors (`coretemp`, `nvme`, `iwlwifi`, `acpitz`), and **Thermal control** (3-mode `power-saver` / `balanced` / `performance` switcher + optional **Auto cool-down** guard with configurable threshold).
- **Toggles tab**: Stay awake, Do Not Disturb, Night light, Screen recording, Dictation, and plugin reload.
- **Notify tab**: Recent Omarchy notification history viewer and quick clear.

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
- Switch tabs along the top row (`General`, `Media`, `Files`, `System`, `Toggles`, `Notify`).

## External Dependencies

- **Required**: `omarchy-shell` (Omarchy 4.5 / 4.6+), `python3` (standard library only — used by `monitor.py` and `weather.py`)
- **Optional (used when present)**:
  - `playerctl` for MPRIS fallback media metadata and seeking
  - `omarchy-powerprofiles-set` and `power-profiles-daemon` (`net.hadess.PowerProfiles` via `busctl`) for thermal/power mode switching
  - `omarchy-toggle-idle`, `omarchy-toggle-notification-silencing`, `omarchy-toggle-nightlight`, `omarchy-capture-screenrecording`, `omarchy-voxtype-config` for quick toggles
  - `omarchy-weather-location` / `omarchy-weather-status` for weather location/fallback

No `sudo` or `pkexec` is required. Weather requests stay disabled until enabled in the widget. When enabled, the plugin uses a configured Omarchy location first; if none is set, it may request an approximate location from `https://geo.omarchy.org/` and send the resulting coordinates to Open-Meteo. Requests contact fixed HTTPS endpoints (`https://geo.omarchy.org/`, `https://geocoding-api.open-meteo.com/`, and `https://api.open-meteo.com/`) with timeouts and response-size caps.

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
