import QtQuick
import QtQuick.Shapes
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.nhatsondinh.dynamic-island"

  // ---- services / state ----
  readonly property string monitorScript: decodeURIComponent(Qt.resolvedUrl("monitor.py").toString().replace(/^file:\/\//, ""))
  readonly property string weatherScript: decodeURIComponent(Qt.resolvedUrl("weather.py").toString().replace(/^file:\/\//, ""))
  readonly property string notificationHistoryScript: decodeURIComponent(Qt.resolvedUrl("notification_history.py").toString().replace(/^file:\/\//, ""))
  readonly property string memorySaverScript: decodeURIComponent(Qt.resolvedUrl("memory_saver.py").toString().replace(/^file:\/\//, ""))
  readonly property var mprisPlayers: Mpris.players ? Mpris.players.values : []
  readonly property var mprisActive: {
    var picked = null
    for (var i=0; i<mprisPlayers.length; i++) {
      var p = mprisPlayers[i]
      if (!p) continue
      var has = ((p.trackTitle || "") !== "" || (p.trackArtist || "") !== "" || (p.identity || "") !== "")
      if (!has) continue
      if (!picked) picked = p
      if (p.isPlaying) { picked = p; break }
    }
    return picked
  }
  property var fallbackPlayer: null
  readonly property var player: mprisActive ? mprisActive : fallbackPlayer
  readonly property bool hasMedia: player !== null && ((player.trackTitle || "") !== "" || (player.trackArtist || "") !== "" || (player.identity || "") !== "")
  readonly property bool isPlaying: !!player && !!player.isPlaying
  readonly property string trackTitle: player ? (player.trackTitle || "") : ""
  readonly property string trackArtist: player ? (player.trackArtist || "") : ""
  readonly property string trackAlbum: player ? (player.trackAlbum || "") : ""
  readonly property string trackArt: player ? (player.trackArtUrl || "") : ""
  readonly property string playIcon: isPlaying ? "󰏤" : "󰐊"
  readonly property real audioLevel: Math.max(0, Math.min(1, Number(audioPeakMonitor.peak) || 0))
  readonly property color capsuleForeground: "#f5f5f5"
  readonly property color capsuleBackground: Commons.Color.bar.background
  readonly property var batteryDevice: UPower.displayDevice
  readonly property bool batteryPresent: !!(batteryDevice && batteryDevice.isPresent)
  readonly property int batteryPercent: batteryPresent
    ? Math.round(Math.max(0, Math.min(1, Number(batteryDevice.percentage) || 0)) * 100)
    : 0
  readonly property bool batteryCharging: batteryPresent && !UPower.onBattery
    && (batteryDevice.state === UPowerDeviceState.Charging || batteryDevice.state === UPowerDeviceState.PendingCharge)
  readonly property bool batteryLow: batteryPresent && UPower.onBattery
    && batteryDevice.state === UPowerDeviceState.Discharging && batteryPercent <= 20

  PwNodePeakMonitor {
    id: audioPeakMonitor
    node: Pipewire.defaultAudioSink
    enabled: !root.vertical && !!Pipewire.defaultAudioSink
  }

  // media progress (MPRIS position/length are in seconds in Quickshell)
  property real trackPos: 0
  property real trackLen: 0
  readonly property bool canSeek: !!root.player && root.trackLen > 0
  function fmtTime(sec) {
    var n = Number(sec)
    if (!isFinite(n) || n < 0) n = 0
    n = Math.floor(n)
    var m = Math.floor(n / 60)
    var s2 = n % 60
    return String(m) + ":" + (s2 < 10 ? "0" : "") + String(s2)
  }
  function syncMediaPosition() {
    var p = root.player
    if (!p) { root.trackPos = 0; root.trackLen = 0; return }
    var len = Number(p.length)
    var pos = Number(p.position)

    // Quickshell MPRIS usually gives seconds; some sources give microseconds.
    if (isFinite(len) && isFinite(pos)) {
      if (len > 1000000 || pos > 1000000) { len = len / 1000000; pos = pos / 1000000 }
      if (len > 0 && pos > len * 1000) pos = pos / 1000000
    }

    root.trackLen = (isFinite(len) && len > 0) ? len : 0
    root.trackPos = (isFinite(pos) && pos >= 0) ? pos : 0
    if (root.trackLen > 0 && root.trackPos > root.trackLen + 2) root.trackPos = root.trackLen

    // fallback to playerctl when MPRIS object doesn't expose usable values
    if ((!isFinite(Number(p.position)) || root.trackLen <= 0) && !posPoll.running) posPoll.running = true
  }

  property bool popupOpen: false
  property bool pinnedOpen: false
  property string tab: "general" // general | media | files | system | toggles | notifications
  readonly property string barPos: root.bar ? String(root.bar.position || "top") : "top"
  function close() { pinnedOpen = false; popupOpen = false }
  function openPopup(pinned) {
    if (pinned) root.pinnedOpen = true
    if (!root.popupOpen) {
      root.popupOpen = true
      if (root.bar) root.bar.hideTooltip(root)
      root.refreshToggles()
      root.refreshPowerProfile()
      root.refreshWeather()
      if (!monPoll.running) monPoll.running = true
      root.refreshMediaFallback()
      root.refreshNotifications()
      root.syncMediaPosition()
    }
  }

  // monitor snapshot from monitor.py
  property var mon: ({ cpu: null, memory: null, disk: null, temp: ({max:null,items:[]}), net: ({down:null,up:null}), platform_profile: "" })
  property bool monReady: false
  property var memoryProcesses: []
  property bool memorySaverExpanded: false
  property bool memoryConfirmOpen: false
  property bool memoryCleanConfirmOpen: false
  property bool memoryCleanRunning: false
  property string memoryCleanStatus: ""
  property int selectedMemoryPid: 0
  property int selectedMemoryStartTime: 0
  property string selectedMemoryName: ""
  property string selectedMemorySize: ""

  // thermal & power profile control
  property string powerProfile: ""
  property bool profileSwitching: false
  property bool autoCoolEnabled: false
  property int autoCoolThreshold: 78
  property bool autoCoolEngaged: false
  property string autoCoolPrevProfile: "balanced"
  readonly property var cpuTemp: (mon && mon.temp) ? mon.temp.max : null
  readonly property string thermalLevel: {
    var t = Number(cpuTemp)
    if (cpuTemp === null || cpuTemp === undefined || !isFinite(t)) return "unknown"
    if (t >= 80) return "hot"
    if (t >= 60) return "warm"
    return "cool"
  }
  readonly property color thermalColor: {
    if (thermalLevel === "hot") return "#f87171"
    if (thermalLevel === "warm") return "#fbbf24"
    if (thermalLevel === "cool") return "#4ade80"
    return Qt.rgba(1,1,1,0.78)
  }
  readonly property string thermalLabel: {
    if (thermalLevel === "hot") return strings.t("system.thermal.hot")
    if (thermalLevel === "warm") return strings.t("system.thermal.warm")
    if (thermalLevel === "cool") return strings.t("system.thermal.cool")
    return "—"
  }
  readonly property string secondarySensorsText: {
    if (!mon || !mon.temp || !Array.isArray(mon.temp.items)) return ""
    var seen = {}
    var parts = []
    for (var i = 0; i < mon.temp.items.length; i++) {
      var item = mon.temp.items[i]
      if (!item || item.value === null || item.value === undefined) continue
      var n = String(item.name || "").toLowerCase()
      var l = String(item.label || "").toLowerCase()
      if (n.indexOf("coretemp") >= 0 || n.indexOf("k10temp") >= 0 || l.indexOf("package") >= 0 || l.indexOf("core ") >= 0) continue
      var tag = n.indexOf("nvme") >= 0 ? "NVMe" : (n.indexOf("iwlwifi") >= 0 ? "Wi-Fi" : (n.indexOf("amdgpu") >= 0 || n.indexOf("gpu") >= 0 ? "GPU" : String(item.name || item.label || "")))
      if (!tag || seen[tag]) continue
      seen[tag] = true
      parts.push(tag + " " + root.fmtTemp(item.value))
      if (parts.length >= 2) break
    }
    return parts.join(" · ")
  }

  // toggle states
  property bool stayAwake: false
  property bool dnd: false
  property bool nightLight: false
  property bool recording: false
  property bool dictating: false
  property string dictState: "idle"

  // file tray
  property var trayFiles: []
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/omarchy/plugins/" + root.moduleName
  readonly property string trayStore: stateDir + "/files.json"
  readonly property string downloadsDir: Quickshell.env("HOME") + "/Downloads"

  // weather
  property bool weatherEnabled: false
  readonly property string weatherPreferencePath: stateDir + "/weather-enabled"
  property var weatherData: null
  property string weatherLabel: ""
  property string weatherDetail: ""
  property string weatherError: ""
  readonly property bool hasStructuredWeather: !!(weatherData && weatherData.ok && weatherData.temp_c !== null && weatherData.temp_c !== undefined)
  readonly property string weatherIcon: {
    if (!weatherData || weatherData.code === null || weatherData.code === undefined) return ""
    var c = parseInt(String(weatherData.code), 10)
    var night = weatherData.is_day === false
    if (c === 0) return night ? "" : ""
    if (c === 1 || c === 2) return night ? "" : ""
    if (c === 3) return ""
    if (c === 45 || c === 48) return night ? "\ue346" : "\ue313"
    if (c === 51 || c === 53 || c === 55 || c === 56 || c === 57) return ""
    if (c === 61 || c === 63 || c === 65 || c === 66 || c === 67 || c === 80 || c === 81 || c === 82) return ""
    if (c === 71 || c === 73 || c === 75 || c === 77 || c === 85 || c === 86) return ""
    if (c === 95 || c === 96 || c === 99) return ""
    return ""
  }
  readonly property string weatherConditionText: {
    if (!weatherData || weatherData.code === null || weatherData.code === undefined) return strings.t("weather.cond.unknown")
    var c = parseInt(String(weatherData.code), 10)
    if (c === 0) return strings.t("weather.cond.clear")
    if (c === 1 || c === 2) return strings.t("weather.cond.partlyCloudy")
    if (c === 3) return strings.t("weather.cond.cloudy")
    if (c === 45 || c === 48) return strings.t("weather.cond.fog")
    if (c === 51 || c === 53 || c === 55 || c === 56 || c === 57) return strings.t("weather.cond.drizzle")
    if (c === 61 || c === 63 || c === 65 || c === 66 || c === 67 || c === 80 || c === 81 || c === 82) return strings.t("weather.cond.rain")
    if (c === 71 || c === 73 || c === 75 || c === 77 || c === 85 || c === 86) return strings.t("weather.cond.snow")
    if (c === 95 || c === 96 || c === 99) return strings.t("weather.cond.storm")
    return strings.t("weather.cond.unknown")
  }
  readonly property string weatherDetailsLine: {
    if (!hasStructuredWeather) return ""
    var parts = []
    if (weatherData.feels_c !== null && weatherData.feels_c !== undefined)
      parts.push(strings.t("weather.feels").arg(root.fmtTemp(weatherData.feels_c)))
    if (weatherData.humidity !== null && weatherData.humidity !== undefined)
      parts.push(strings.t("weather.humidity").arg(Commons.I18n.formatNumber(Math.round(weatherData.humidity)) + "%"))
    if (weatherData.wind_kmh !== null && weatherData.wind_kmh !== undefined)
      parts.push(strings.t("weather.wind").arg(Commons.I18n.formatNumber(Math.round(weatherData.wind_kmh)) + " km/h"))
    if (weatherData.temp_min_c !== null && weatherData.temp_min_c !== undefined && weatherData.temp_max_c !== null && weatherData.temp_max_c !== undefined)
      parts.push(Commons.I18n.formatNumber(Math.round(weatherData.temp_min_c)) + "° / " + Commons.I18n.formatNumber(Math.round(weatherData.temp_max_c)) + "°C")
    return parts.join("  ·  ")
  }
  readonly property string weatherShort: {
    if (hasStructuredWeather) return Commons.I18n.formatNumber(Math.round(weatherData.temp_c)) + "°C"
    var t = String(weatherLabel || "").trim()
    if (!t) return ""
    var m = t.match(/(-?\d+\s*°[CF])/i)
    if (m) return m[1].replace(/\s+/g, "")
    return t.length > 10 ? t.slice(0, 10) : t
  }

  // notifications
  property var notifications: []
  readonly property string notificationLivePath: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/omarchy/notifications/live.json"
  property var knownNotificationKeys: []
  property bool notificationStorePrimed: false
  readonly property double notificationWatchStartedAt: Date.now() / 1000
  property string centerNotificationText: ""
  property int activeActivityIndex: 0
  readonly property var activeActivities: {
    var items = []
    if (root.hasMedia) items.push({ id: "media", icon: "󰝚", text: root.trackTitle || root.trackArtist || root.player.identity || "Now playing" })
    if (root.centerNotificationText !== "") items.push({ id: "notification", icon: "󰂚", text: root.centerNotificationText })
    if (root.batteryCharging || root.batteryLow) items.push({
      id: "battery",
      icon: root.batteryCharging ? "󰂄" : "󰁺",
      text: String(root.batteryPercent) + "%"
    })
    return items
  }
  readonly property var currentActivity: {
    var items = root.activeActivities
    if (!items.length) return null
    var index = Math.max(0, Math.min(root.activeActivityIndex, items.length - 1))
    return items[index]
  }
  function cycleActivity() {
    if (root.activeActivities.length > 1) {
      root.activeActivityIndex = (root.activeActivityIndex + 1) % root.activeActivities.length
    } else {
      root.openPopup(true)
    }
  }
  function showActivity(id) {
    var items = root.activeActivities
    for (var i = 0; i < items.length; i++) {
      if (items[i].id === id) {
        root.activeActivityIndex = i
        return
      }
    }
  }
  onBatteryChargingChanged: if (root.batteryCharging) root.showActivity("battery")
  onBatteryLowChanged: if (root.batteryLow) root.showActivity("battery")
  function notificationTime(value) {
    var seconds = Number(value)
    if (!isFinite(seconds) || seconds <= 0) return ""
    var date = new Date(seconds > 1000000000000 ? seconds : seconds * 1000)
    return Qt.formatTime(date, "HH:mm")
  }
  function refreshNotifications() { notifProc.running = true }
  function deleteNotification(key) {
    var target = String(key || "")
    if (!target || deleteNotifProc.running) return
    deleteNotifProc.command = ["/usr/bin/python3", root.notificationHistoryScript, "delete", target]
    deleteNotifProc.running = true
  }
  function clearNotifications() { if (!clearNotifProc.running) clearNotifProc.running = true }
  function readLiveNotifications() {
    if (!liveNotifProc.running) liveNotifProc.running = true
  }
  function updateCenterNotification(text) {
    var value = String(text || "").replace(/[\r\n\t]+/g, " ").trim()
    if (!value) return
    root.centerNotificationText = value
    root.activeActivityIndex = root.hasMedia ? 1 : 0
    centerNotificationTimer.restart()
  }
  function acceptLiveNotifications(rows) {
    if (!Array.isArray(rows)) return
    var keys = []
    var newest = null
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i]
      if (!row || typeof row !== "object") continue
      var key = String(row.key || row.originalId || "")
      if (!key) continue
      keys.push(key)
      var isNew = root.notificationStorePrimed
        ? root.knownNotificationKeys.indexOf(key) < 0
        : Number(row.ts || 0) >= root.notificationWatchStartedAt
      if (isNew && (!newest || Number(row.ts || 0) >= Number(newest.ts || 0))) newest = row
    }
    if (newest) {
      var summary = String(newest.summary || newest.bodyLine || newest.body || "").trim()
      var app = String(newest.app || "").trim()
      root.updateCenterNotification(app && summary ? app + " · " + summary : (summary || app))
    }
    root.knownNotificationKeys = keys
    root.notificationStorePrimed = true
  }

  // calendar
  property date now: new Date()

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  implicitWidth: pill.implicitWidth
  implicitHeight: pill.implicitHeight
  visible: true

  function fmtPct(v) { return (v === null || v === undefined) ? "—" : Commons.I18n.formatNumber(Math.round(v)) + "%" }
  function fmtBytes(v) {
    if (v === null || v === undefined) return "—"
    var units = ["B","KB","MB","GB","TB"], i=0, n=Number(v)
    while (n >= 1024 && i < units.length-1) { n/=1024; i++ }
    var s = (i===0) ? Commons.I18n.formatNumber(Math.round(n)) : Commons.I18n.formatNumber(n, 1)
    return s + " " + units[i]
  }
  function fmtRate(v) { return fmtBytes(v) + "/s" }
  function fmtTemp(v) { return (v === null || v === undefined) ? "—" : Commons.I18n.formatNumber(Math.round(v)) + "°C" }
  function toggleMemorySaver() {
    memorySaverExpanded = !memorySaverExpanded
    if (memorySaverExpanded) refreshMemoryProcesses()
  }
  function refreshMemoryProcesses() {
    if (!memoryProcessesProc.running) memoryProcessesProc.running = true
  }
  function requestEndMemoryProcess(process) {
    if (!process) return
    memoryCleanConfirmOpen = false
    selectedMemoryPid = Number(process.pid) || 0
    selectedMemoryStartTime = Number(process.startTime) || 0
    selectedMemoryName = String(process.name || "")
    selectedMemorySize = fmtBytes(process.rss)
    memoryConfirmOpen = selectedMemoryPid > 1 && selectedMemoryStartTime > 0
  }
  function confirmEndMemoryProcess() {
    memoryConfirmOpen = false
    if (selectedMemoryPid <= 1 || selectedMemoryStartTime <= 0 || memoryProcessAction.running) return
    memoryProcessAction.command = ["/usr/bin/python3", root.memorySaverScript, "terminate", String(selectedMemoryPid), String(selectedMemoryStartTime)]
    memoryProcessAction.running = true
  }
  function requestCleanRam() {
    memoryConfirmOpen = false
    memoryCleanStatus = ""
    memoryCleanConfirmOpen = true
  }
  function confirmCleanRam() {
    memoryCleanConfirmOpen = false
    if (memoryCleanAction.running) return
    memoryCleanRunning = true
    memoryCleanStatus = strings.t("system.memoryCleaning")
    memoryCleanAction.running = true
  }
  function handleMemoryCleanResult(exitCode, output) {
    memoryCleanRunning = false
    if (!monPoll.running) monPoll.running = true
    if (exitCode !== 0) {
      memoryCleanStatus = strings.t("system.memoryCleanCanceled")
      return
    }
    var result
    try { result = JSON.parse(String(output || "")) } catch (e) { result = null }
    if (!result || !result.ok) {
      memoryCleanStatus = strings.t("system.memoryCleanCanceled")
      return
    }
    if (!result.measured) {
      memoryCleanStatus = strings.t("system.memoryCleanMeasurementUnavailable")
      return
    }
    var delta = Number(result.available_delta)
    var total = Number(result.total_bytes)
    if (!isFinite(delta) || !isFinite(total) || total <= 0) {
      memoryCleanStatus = strings.t("system.memoryCleanMeasurementUnavailable")
      return
    }
    if (delta === 0) {
      memoryCleanStatus = strings.t("system.memoryCleanDoneNoChange")
      return
    }
    var amount = fmtBytes(Math.abs(delta))
    var percent = Commons.I18n.formatNumber(Math.abs(delta) * 100 / total, 1)
    memoryCleanStatus = strings.t(delta > 0 ? "system.memoryCleanDoneIncrease" : "system.memoryCleanDoneDecrease")
      .arg(amount).arg(percent)
  }

  function refreshToggles() {
    awakeCheck.running = true
    dndCheck.running = true
    recordCheck.running = true
    dictCheck.running = true
    if (!nightLightCheck.running) nightLightCheck.running = true
  }

  function toggleStayAwake() {
    if (awakeToggle.running) return
    root.stayAwake = !root.stayAwake
    awakeToggle.running = true
  }
  function toggleDnd() {
    if (dndToggle.running) return
    root.dnd = !root.dnd
    dndToggle.running = true
  }
  function toggleNightLight() {
    if (nightLightProc.running) return
    root.nightLight = !root.nightLight
    nightLightProc.running = true
  }
  function toggleRecording() {
    if (root.bar) root.bar.run(root.recording ? "omarchy-capture-screenrecording --stop-recording" : "omarchy-menu toggle trigger.capture.screenrecord")
    Qt.callLater(refreshToggles)
  }
  function toggleDictate() {
    if (root.bar) root.bar.run("omarchy-voxtype-config")
  }

  function loadTray() { trayRead.running = true }
  function saveTray() {
    trayWrite.command = ["bash", "-c", "mkdir -p -- \"$1\" && printf '%s' \"$3\" > \"$2\"", "tray-write", root.stateDir, root.trayStore, JSON.stringify(root.trayFiles.slice(0, 30))]
    trayWrite.running = true
  }
  function addTrayPath(p) {
    if (!p || p === "") return
    var name = p.split('/').pop()
    var next = [{ path: p, name: name, ts: Date.now() }]
    for (var i=0;i<root.trayFiles.length;i++) {
      if (root.trayFiles[i].path !== p) next.push(root.trayFiles[i])
    }
    root.trayFiles = next.slice(0,30)
    saveTray()
  }
  function removeTrayIndex(i) {
    var next=[]; for (var j=0;j<root.trayFiles.length;j++) if (j!==i) next.push(root.trayFiles[j])
    root.trayFiles = next; saveTray()
  }
  function clearTray() { root.trayFiles = []; saveTray() }
  function openPath(p) { if (root.bar) root.bar.run("xdg-open " + JSON.stringify(p)) }
  function revealPath(p) { if (root.bar) root.bar.run("xdg-open " + JSON.stringify(p.replace(/\/[^/]*$/, '') || '/')) }

  property bool weatherLoading: false
  function loadWeatherPreference() { weatherPreferenceRead.running = true }
  function setWeatherEnabled(enabled, persist) {
    enabled = enabled === true
    if (root.weatherEnabled === enabled) return
    root.weatherEnabled = enabled
    if (persist) {
      weatherPreferenceWrite.command = ["bash", "-c", "mkdir -p -- \"$1\" && printf '%s' \"$3\" > \"$2\"", "weather-pref-write", root.stateDir, root.weatherPreferencePath, enabled ? "true" : "false"]
      weatherPreferenceWrite.running = true
    }
    if (!enabled) {
      if (weatherProc.running) weatherProc.running = false
      root.weatherLoading = false
      root.weatherData = null
      root.weatherLabel = ""
      root.weatherError = ""
    }
  }
  function refreshWeather() {
    if (!root.weatherEnabled || weatherProc.running) return
    weatherLoading = true
    weatherProc.running = true
  }

  function refreshPowerProfile() {
    if (!profileReadProc.running) profileReadProc.running = true
  }

  function setPowerProfile(profile, fromAuto) {
    if (!profile || profileSwitching) return
    if (!fromAuto) root.autoCoolEngaged = false
    root.profileSwitching = true
    root.powerProfile = profile
    profileSetProc.command = ["omarchy-powerprofiles-set", "autodetect", profile]
    profileSetProc.running = true
  }

  function cycleAutoCoolThreshold() {
    if (autoCoolThreshold === 75) autoCoolThreshold = 80
    else if (autoCoolThreshold === 80) autoCoolThreshold = 85
    else autoCoolThreshold = 75
    checkAutoCool()
  }

  function checkAutoCool() {
    if (!root.autoCoolEnabled) {
      root.autoCoolEngaged = false
      return
    }
    var t = Number(root.cpuTemp)
    if (root.cpuTemp === null || root.cpuTemp === undefined || !isFinite(t)) return
    if (t >= root.autoCoolThreshold) {
      if (!root.autoCoolEngaged && root.powerProfile !== "power-saver") {
        root.autoCoolPrevProfile = root.powerProfile || "balanced"
        root.autoCoolEngaged = true
        root.setPowerProfile("power-saver", true)
      }
    } else if (root.autoCoolEngaged && t <= root.autoCoolThreshold - 10) {
      root.autoCoolEngaged = false
      var target = root.autoCoolPrevProfile || "balanced"
      if (target !== "power-saver") root.setPowerProfile(target, true)
    }
  }

  Timer { interval: 1000; running: true; repeat: true; onTriggered: root.now = new Date() }
  Timer { interval: 1000; running: true; repeat: true; onTriggered: root.readLiveNotifications() }
  Timer { id: centerNotificationTimer; interval: 6500; onTriggered: root.centerNotificationText = "" }
  Timer { interval: 3000; running: root.popupOpen; repeat: true; onTriggered: root.refreshToggles() }
  Timer { id: weatherTimer; interval: 120000; running: root.weatherEnabled; repeat: true; triggeredOnStart: true; onTriggered: root.refreshWeather() }
  Timer {
    interval: 1000
    running: root.popupOpen && root.tab === "media" && root.hasMedia
    repeat: true
    triggeredOnStart: true
    onTriggered: root.syncMediaPosition()
  }

  Component.onCompleted: { refreshToggles(); refreshPowerProfile(); loadTray(); loadWeatherPreference(); readLiveNotifications(); if (!monPoll.running) monPoll.running = true; mediaPoll.running = true; if (batteryCharging || batteryLow) showActivity("battery") }

  // ---- fallback media probe (works even when shell media service misses a player) ----
  function refreshMediaFallback() { if (!mediaPoll.running) mediaPoll.running = true }
  Timer { interval: 3000; running: true; repeat: true; onTriggered: root.refreshMediaFallback() }
  Process {
    id: mediaPoll
    command: ["bash","-lc", "playerctl -a metadata --format '{{status}}	{{title}}	{{artist}}	{{album}}	{{mpris:artUrl}}	{{playerName}}' 2>/dev/null | head -n 10"]
    stdout: StdioCollector {
      onStreamFinished: {
        var lines = String(text || "").trim().split("\n")
        var picked = null
        for (var i=0;i<lines.length;i++) {
          var line = lines[i]
          if (!line) continue
          var parts = line.split("\t")
          var st = parts[0] || ""
          var title = parts[1] || ""
          var artist = parts[2] || ""
          var album = parts[3] || ""
          var art = parts[4] || ""
          var name = parts[5] || ""
          if (!title && !artist && !name) continue
          var obj = { trackTitle: title, trackArtist: artist, trackAlbum: album, trackArtUrl: art, identity: name, isPlaying: st === "Playing", canGoPrevious: true, canGoNext: true, canTogglePlaying: true, canPlay: true, canPause: true, _fallback: true, _status: st }
          if (!picked) picked = obj
          if (st === "Playing") { picked = obj; break }
        }
        // Keep shell MPRIS player as priority when it has data; fallback only fills gaps.
        root.fallbackPlayer = picked
      }
    }
  }
  Process { id: mediaCmd; command: ["true"] }
  Process {
    id: posPoll
    command: ["/bin/bash","-lc","playerctl metadata --format '{{position}}	{{mpris:length}}' 2>/dev/null | head -n 1"]
    stdout: StdioCollector {
      id: posOut
      waitForEnd: true
      onStreamFinished: {
        var t = String(posOut.text || text || "").trim()
        if (!t) return
        var parts = t.split(/\t|\s+/)
        if (parts.length < 1) return
        var pos = Number(parts[0])
        var len = Number(parts[1])
        // playerctl position is seconds (float), mpris:length is microseconds usually
        if (isFinite(len) && len > 1000000) len = len / 1000000
        if (isFinite(pos) && pos > 1000000) pos = pos / 1000000
        if (isFinite(len) && len > 0) root.trackLen = len
        if (isFinite(pos) && pos >= 0) root.trackPos = pos
      }
    }
  }
  function mediaAction(action) {
    if (root.player && !root.player._fallback) {
      if (action === "playPause" && typeof root.player.togglePlaying === "function") { root.player.togglePlaying(); Qt.callLater(root.refreshMediaFallback); return }
      if (action === "next" && typeof root.player.next === "function") { root.player.next(); Qt.callLater(root.refreshMediaFallback); return }
      if (action === "previous" && typeof root.player.previous === "function") { root.player.previous(); Qt.callLater(root.refreshMediaFallback); return }
    }
    var cmd = "playerctl " + (action === "playPause" ? "play-pause" : action) + " 2>/dev/null || true"
    mediaCmd.command = ["bash","-lc", cmd]
    mediaCmd.running = true
    Qt.callLater(root.refreshMediaFallback)
  }

  // ---- monitor process ----
  function applyMonitorText(text) {
    var raw = String(text || "").trim()
    if (!raw) return
    var lines = raw.split(/\n/)
    for (var i = lines.length - 1; i >= 0; i--) {
      var line = String(lines[i] || "").trim()
      if (!line) continue
      try {
        root.mon = JSON.parse(line)
        root.monReady = true
        root.checkAutoCool()
        return
      } catch(e) {}
    }
  }

  Process {
    id: monProc
    command: ["/usr/bin/python3", "-u", root.monitorScript]
    running: root.popupOpen || root.autoCoolEnabled || !root.vertical
    stdout: SplitParser {
      onRead: function(line) { root.applyMonitorText(line) }
    }
    onExited: function(code, status) {
      if (root.popupOpen || root.autoCoolEnabled || !root.vertical) monRestart.restart()
    }
  }
  Timer { id: monRestart; interval: 3000; onTriggered: { if (root.popupOpen || root.autoCoolEnabled || !root.vertical) monProc.running = true } }

  // One-shot / fallback poll for immediate snapshot when opening popup
  Process {
    id: monPoll
    command: ["/usr/bin/python3", root.monitorScript, "--once"]
    stdout: StdioCollector {
      id: monOut
      waitForEnd: true
      onStreamFinished: { root.applyMonitorText(monOut.text || text) }
    }
  }
  Timer { interval: 2000; running: root.popupOpen && (root.tab === "system" || root.tab === "general"); repeat: true; triggeredOnStart: true; onTriggered: { if (!monPoll.running) monPoll.running = true } }
  Timer { interval: 5000; running: root.autoCoolEnabled && !root.popupOpen; repeat: true; onTriggered: { if (!monPoll.running) monPoll.running = true } }

  // ---- power / thermal profile probes ----
  Connections {
    target: PowerProfiles
    function onProfileChanged() {
      if (PowerProfiles.profile === PowerProfile.PowerSaver) root.powerProfile = "power-saver"
      else if (PowerProfiles.profile === PowerProfile.Performance) root.powerProfile = "performance"
      else root.powerProfile = "balanced"
    }
  }
  Process {
    id: profileReadProc
    command: ["busctl", "--json=short", "get-property", "net.hadess.PowerProfiles", "/net/hadess/PowerProfiles", "net.hadess.PowerProfiles", "ActiveProfile"]
    stdout: StdioCollector {
      id: profileReadOut
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(profileReadOut.text || text || "{}"))
          if (parsed && typeof parsed.data === "string" && parsed.data !== "")
            root.powerProfile = parsed.data
        } catch(e) {}
      }
    }
  }
  Process {
    id: profileSetProc
    onExited: {
      root.profileSwitching = false
      root.refreshPowerProfile()
      if (!monPoll.running) monPoll.running = true
    }
  }

  // ---- toggle probes ----
  Process { id: awakeCheck; command: ["test","-f", Quickshell.env("HOME") + "/.local/state/omarchy/indicators/stay-awake"]; onExited: function(c){ root.stayAwake = (c===0) } }
  Process { id: awakeToggle; command: ["/usr/bin/omarchy-toggle-idle"]; onExited: awakeCheck.running = true }
  Process { id: dndCheck; command: ["grep","-Eq","\"dnd\"[[:space:]]*:[[:space:]]*true", Quickshell.env("HOME") + "/.local/state/omarchy/notifications/quiet.json"]; onExited: function(c){ root.dnd = (c===0) } }
  Process { id: dndToggle; command: ["/usr/bin/omarchy-toggle-notification-silencing"]; onExited: dndCheck.running = true }
  Process {
    id: nightLightCheck
    command: ["/usr/bin/omarchy-toggle-nightlight", "--status"]
    stdout: StdioCollector {
      id: nightLightOut
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(String(nightLightOut.text || text || "{}"))
          if (d && typeof d.enabled === "boolean") root.nightLight = d.enabled
        } catch(e) {}
      }
    }
  }
  Process { id: nightLightProc; command: ["/usr/bin/omarchy-toggle-nightlight"]; onExited: { if (!nightLightCheck.running) nightLightCheck.running = true } }
  Process { id: recordCheck; command: ["pgrep","--quiet","-f","^gpu-screen-recorder"]; onExited: function(c){ root.recording = (c===0) } }
  Process {
    id: dictCheck
    command: ["bash","-lc","command -v omarchy-voxtype-status >/dev/null 2>&1 && omarchy-voxtype-status 2>/dev/null || echo idle"]
    stdout: StdioCollector {
      onStreamFinished: {
        var t = String(text||"").trim().toLowerCase()
        root.dictState = t.indexOf("recording")>=0 ? "recording" : (t.indexOf("transcribing")>=0 ? "transcribing" : "idle")
        root.dictating = root.dictState !== "idle"
      }
    }
  }

  // ---- tray persistence ----
  Process {
    id: trayRead
    command: ["bash", "-c", "if [ -r \"$1\" ]; then cat -- \"$1\"; else printf '[]'; fi", "tray-read", root.trayStore]
    stdout: StdioCollector {
      id: trayOut
      waitForEnd: true
      onStreamFinished: {
        try { var d = JSON.parse(String(trayOut.text || "")); root.trayFiles = Array.isArray(d) ? d : [] } catch(e) { root.trayFiles = [] }
      }
    }
  }
  Process { id: trayWrite; command: ["true"] }

  // ---- notifications ----
  Timer { interval: 5000; running: root.popupOpen && root.tab === "notifications"; repeat: true; onTriggered: root.refreshNotifications() }
  Process {
    id: notifProc
    command: ["/usr/bin/python3", root.notificationHistoryScript, "list"]
    stdout: StdioCollector {
      id: notifOut
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(String(notifOut.text || text || "[]"))
          root.notifications = Array.isArray(d) ? d : []
        } catch(e) { root.notifications = [] }
      }
    }
  }
  Process {
    id: deleteNotifProc
    command: ["true"]
    onExited: root.refreshNotifications()
  }
  Process {
    id: clearNotifProc
    command: ["/usr/bin/python3", root.notificationHistoryScript, "clear"]
    onExited: root.refreshNotifications()
  }
  Process {
    id: liveNotifProc
    command: ["cat", root.notificationLivePath]
    stdout: StdioCollector {
      id: liveNotifOut
      waitForEnd: true
      onStreamFinished: {
        var raw = String(liveNotifOut.text || "").trim()
        if (!raw) return
        try { root.acceptLiveNotifications(JSON.parse(raw)) } catch (e) {}
      }
    }
  }

  // ---- weather preference and opt-in weather probe ----
  Process {
    id: weatherPreferenceRead
    command: ["cat", root.weatherPreferencePath]
    stdout: StdioCollector {
      id: weatherPreferenceOut
      waitForEnd: true
      onStreamFinished: {
        if (String(weatherPreferenceOut.text || "").trim() === "true") root.setWeatherEnabled(true, false)
      }
    }
  }
  Process { id: weatherPreferenceWrite; command: ["true"] }
  Process {
    id: weatherProc
    command: ["/usr/bin/python3", root.weatherScript]
    stdout: StdioCollector {
      id: weatherOut
      waitForEnd: true
      onStreamFinished: {
        var raw = String(weatherOut.text || text || "").trim()
        try {
          var d = JSON.parse(raw)
          if (d && d.ok) {
            root.weatherData = d
            if (d.temp_c !== null && d.temp_c !== undefined) {
              root.weatherLabel = (d.location ? d.location + "  ·  " : "") + root.fmtTemp(d.temp_c)
            } else if (d.summary) {
              root.weatherLabel = String(d.summary)
            }
            root.weatherError = ""
          } else if (!root.weatherData && root.weatherLabel === "") {
            root.weatherError = (d && d.error) ? String(d.error) : "unavailable"
          }
        } catch (e) {
          if (!root.weatherData && root.weatherLabel === "") root.weatherError = "parse error"
        }
        root.weatherLoading = false
      }
    }
    onExited: function(code) {
      root.weatherLoading = false
      if (!root.weatherData && root.weatherLabel === "" && code !== 0) root.weatherError = "exit " + code
    }
  }

  // ---- collapsed pill (flush against screen edge, hover to expand) ----
  Timer {
    id: hoverOpenTimer
    interval: 50
    onTriggered: { if (dotMa.containsMouse || verticalDotMa.containsMouse) root.openPopup(false) }
  }
  Timer {
    id: hoverCloseTimer
    interval: 260
    onTriggered: { if (!dotMa.containsMouse && !verticalDotMa.containsMouse && !popup.containsMouse && !root.pinnedOpen) root.popupOpen = false }
  }

  Item {
    id: pill
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.top: parent.top
    implicitWidth: root.vertical ? root.barSize : Screen.width * 6 / 26
    implicitHeight: root.barSize

    Shape {
      id: capsule
      anchors.fill: parent
      visible: !root.vertical
      preferredRendererType: Shape.CurveRenderer
      property color color: "#090a0c"
      readonly property real lowerRadius: Math.min(Style.space(40), height / 2)
      readonly property real lowerControl: lowerRadius * 0.55228475

      ShapePath {
        id: capsulePath
        strokeWidth: 0
        fillColor: capsule.color
        startX: 0
        startY: 0
        PathLine { x: capsule.width; y: 0 }
        PathLine { x: capsule.width; y: capsule.height - capsule.lowerRadius }
        PathCubic {
          x: capsule.width - capsule.lowerRadius; y: capsule.height
          control1X: capsule.width; control1Y: capsule.height - capsule.lowerRadius + capsule.lowerControl
          control2X: capsule.width - capsule.lowerRadius + capsule.lowerControl; control2Y: capsule.height
        }
        PathLine { x: capsule.lowerRadius; y: capsule.height }
        PathCubic {
          x: 0; y: capsule.height - capsule.lowerRadius
          control1X: capsule.lowerRadius - capsule.lowerControl; control1Y: capsule.height
          control2X: 0; control2Y: capsule.height - capsule.lowerRadius + capsule.lowerControl
        }
        PathLine { x: 0; y: 0 }
      }

      Row {
        anchors.fill: parent
        anchors.leftMargin: Style.space(18)
        anchors.rightMargin: Style.space(18)
        spacing: Style.space(10)

        Item {
          width: Style.space(40)
          height: parent.height
          anchors.verticalCenter: parent.verticalCenter

          Rectangle {
            anchors.centerIn: parent
            width: Style.space(32)
            height: width
            radius: Style.space(8)
            color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.24)
          }

          Image {
            anchors.centerIn: parent
            width: Style.space(32)
            height: width
            source: root.hasMedia ? root.trackArt : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            visible: root.hasMedia && root.trackArt !== ""
            clip: true
          }

          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.currentActivity ? root.currentActivity.icon : "󰍉"
            color: root.capsuleForeground
            font.family: Style.font.family
            font.pixelSize: Style.font.icon
            visible: !(root.hasMedia && root.trackArt !== "")
          }
        }

        Text {
          width: Math.max(Style.space(36), parent.width - Style.space(40) - rightGroup.implicitWidth - parent.spacing * 2)
          height: parent.height
          verticalAlignment: Text.AlignVCenter
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          elide: Text.ElideRight
          text: root.currentActivity
            ? (root.activeActivities.length > 1
              ? (String(root.activeActivityIndex + 1) + "/" + String(root.activeActivities.length) + " · ") : "") + root.currentActivity.text
            : ""
          color: root.capsuleForeground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.bold: root.centerNotificationText !== ""
        }

        Row {
          id: rightGroup
          height: parent.height
          spacing: Style.space(10)

          Row {
            width: Style.space(39)
            height: parent.height
            spacing: Style.space(3)
            layoutDirection: Qt.RightToLeft

            Repeater {
              model: 5
              delegate: Rectangle {
                required property int index
                readonly property var gains: [8, 15, 11, 18, 7]
                width: Style.space(3)
                height: Style.space(3 + Math.sqrt(root.audioLevel) * gains[index])
                radius: width / 2
                color: Commons.Color.accent
                anchors.verticalCenter: parent.verticalCenter
                Behavior on height { NumberAnimation { duration: 55; easing.type: Easing.OutCubic } }
              }
            }
          }

          Rectangle {
            width: Style.space(3)
            height: width
            radius: width / 2
            color: Qt.rgba(root.capsuleForeground.r, root.capsuleForeground.g, root.capsuleForeground.b, 0.55)
            anchors.verticalCenter: parent.verticalCenter
          }

          Row {
            height: parent.height
            spacing: Style.space(3)
            anchors.verticalCenter: parent.verticalCenter

            Text {
              height: parent.height
              verticalAlignment: Text.AlignVCenter
              textFormat: Text.PlainText
              text: root.fmtPct(root.mon ? root.mon.cpu : null)
              color: root.capsuleForeground
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              height: parent.height
              verticalAlignment: Text.AlignVCenter
              textFormat: Text.PlainText
              text: root.fmtTemp(root.cpuTemp)
              color: root.capsuleForeground
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
          }
        }
      }

      MouseArea {
        id: dotMa
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onEntered: {
          hoverCloseTimer.stop()
          if (!root.popupOpen) hoverOpenTimer.restart()
        }
        onExited: {
          hoverOpenTimer.stop()
          if (root.popupOpen && !root.pinnedOpen && !popup.containsMouse) hoverCloseTimer.restart()
        }
        onClicked: function(mouse) {
          if (mouse.button === Qt.MiddleButton) root.mediaAction("playPause")
          else if (mouse.button === Qt.RightButton) root.openPopup(true)
          else if (root.pinnedOpen) root.close()
          else if (root.popupOpen) root.pinnedOpen = true
          else root.cycleActivity()
        }
      }
    }

    Rectangle {
      id: verticalDot
      visible: root.vertical
      readonly property bool activeHover: verticalDotMa.containsMouse || root.popupOpen
      x: 0
      y: Math.round((parent.height - height) / 2)
      width: activeHover ? Style.space(7) : Style.space(5)
      height: activeHover ? Style.space(52) : Style.space(40)
      radius: Style.space(5)
      color: root.popupOpen ? Commons.Color.accent : (root.bar ? root.bar.barForeground : Commons.Color.foreground)
      opacity: activeHover ? 1.0 : 0.85
      Behavior on width { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
      Behavior on height { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
      Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

      MouseArea {
        id: verticalDotMa
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onEntered: {
          hoverCloseTimer.stop()
          if (!root.popupOpen) hoverOpenTimer.restart()
        }
        onExited: {
          hoverOpenTimer.stop()
          if (root.popupOpen && !root.pinnedOpen && !popup.containsMouse) hoverCloseTimer.restart()
        }
        onClicked: function(mouse) {
          if (mouse.button === Qt.MiddleButton) root.mediaAction("playPause")
          else if (root.pinnedOpen) root.close()
          else if (root.popupOpen) root.pinnedOpen = true
          else root.openPopup(true)
        }
      }
    }
  }

  // ---- popup ----
  PopupCard {
    id: popup
    anchorItem: pill
    bar: root.bar
    owner: root
    open: root.popupOpen
    triggerMode: root.pinnedOpen ? "click" : "hover"
    onContainsMouseChanged: {
      if (containsMouse) hoverCloseTimer.stop()
      else if (root.popupOpen && !root.pinnedOpen && !dotMa.containsMouse) hoverCloseTimer.restart()
    }
    contentWidth: popup.fittedContentWidth(Style.space(420))
    contentHeight: popup.fittedContentHeight(popupContent.implicitHeight)

    Column {
      id: popupContent
      width: parent.width
      spacing: Style.space(10)

      // header / tabs
      Row {
        width: parent.width
        height: Math.max(tabButtons.implicitHeight, dateTimeBlock.implicitHeight)
        spacing: Style.space(10)

        Row {
          id: tabButtons
          spacing: Style.space(6)

          Repeater {
          model: [
            { id: "general", icon: "󰖕", label: strings.t("tab.general") },
            { id: "media", icon: "󰝚", label: strings.t("tab.media") },
            { id: "files", icon: "󰉋", label: strings.t("tab.files") },
            { id: "system", icon: "󰍛", label: strings.t("tab.system") },
            { id: "toggles", icon: "󰔡", label: strings.t("tab.toggles") },
            { id: "notifications", icon: "󰂚", label: strings.t("tab.notifications") }
          ]
          delegate: BorderSurface {
            required property var modelData
            readonly property bool selected: root.tab === modelData.id
            radius: Style.cornerRadius
            color: selected ? Qt.rgba(1,1,1,0.18) : (tabMa.containsMouse ? Qt.rgba(1,1,1,0.14) : "transparent")
            borderSpec: selected ? Border.controlSpec("selected", "#ffffff", Commons.Color.accent) : Border.none()
            padding: Style.space(6)
            implicitWidth: tabRow.implicitWidth + Style.space(12)
            implicitHeight: tabRow.implicitHeight + Style.space(10)

            Row {
              id: tabRow
              anchors.centerIn: parent
              spacing: Style.space(4)
              Text { textFormat: Text.PlainText; text: modelData.icon; color: selected ? Commons.Color.accent : Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.caption }
              Text { textFormat: Text.PlainText; text: modelData.label; color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.caption; visible: root.tab === modelData.id || popup.width > Style.space(420) }
            }
            MouseArea {
              id: tabMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.tab = modelData.id
                if (root.tab === "general") { root.refreshWeather(); if (!monPoll.running) monPoll.running = true }
                if (root.tab === "system") { root.refreshPowerProfile(); if (!monPoll.running) monPoll.running = true }
                if (root.tab === "media") root.syncMediaPosition()
                if (root.tab === "notifications") root.refreshNotifications()
              }
            }
          }
        }
        }

        Column {
          id: dateTimeBlock
          width: Math.max(0, parent.width - tabButtons.implicitWidth - parent.spacing)
          spacing: 0
          anchors.verticalCenter: parent.verticalCenter
          Text {
            width: parent.width
            horizontalAlignment: Text.AlignRight
            textFormat: Text.PlainText
            text: root.now.toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), "ddd, d MMM")
            color: Qt.darker(Commons.Color.popups.text, 1.3)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
          Text {
            width: parent.width
            horizontalAlignment: Text.AlignRight
            textFormat: Text.PlainText
            text: root.now.toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), "HH:mm")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            font.bold: true
          }
        }
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      // ===== GENERAL TAB (Calendar + Weather) =====
      Column {
        visible: root.tab === "general"
        width: parent.width
        spacing: Style.space(8)

        Text { textFormat: Text.PlainText; text: strings.t("general.title"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true }

        BorderSurface {
          width: parent.width
          implicitHeight: weatherCardCol.implicitHeight + Style.space(24)
          radius: Style.cornerRadius
          color: Qt.rgba(1,1,1,0.08)
          borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
          padding: Style.space(12)
          Column {
            id: weatherCardCol
            x: Style.space(12)
            y: Style.space(12)
            width: parent.width - Style.space(24)
            spacing: Style.space(6)

            Row {
              width: parent.width
              spacing: Style.space(10)
              visible: root.weatherEnabled && root.hasStructuredWeather

              Text {
                id: weatherIconText
                textFormat: Text.PlainText
                text: root.weatherIcon
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.displayLarge
                anchors.verticalCenter: parent.verticalCenter
              }

              Column {
                width: Math.max(Style.space(80), parent.width - weatherIconText.implicitWidth - tempHeadline.implicitWidth - Style.space(20))
                spacing: Style.space(2)
                anchors.verticalCenter: parent.verticalCenter
                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  elide: Text.ElideRight
                  text: (root.weatherData && root.weatherData.location) ? root.weatherData.location : strings.t("weather.title")
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.bold: true
                }
                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  elide: Text.ElideRight
                  text: root.weatherConditionText
                  color: Qt.darker(Commons.Color.popups.text, 1.35)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              Text {
                id: tempHeadline
                textFormat: Text.PlainText
                text: root.hasStructuredWeather ? root.fmtTemp(root.weatherData.temp_c) : "—"
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            Text {
              visible: root.weatherEnabled && root.hasStructuredWeather && root.weatherDetailsLine !== ""
              textFormat: Text.PlainText
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.weatherDetailsLine
              color: Qt.darker(Commons.Color.popups.text, 1.25)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }

            Text {
              visible: !root.weatherEnabled || !root.hasStructuredWeather
              textFormat: Text.PlainText
              width: parent.width
              wrapMode: Text.WordWrap
              text: !root.weatherEnabled ? strings.t("weather.optInHint") : (root.weatherLoading ? strings.t("weather.loading") : (root.weatherLabel !== "" ? root.weatherLabel : (strings.t("weather.unavailable") + (root.weatherError ? " (" + root.weatherError + ")" : ""))))
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }
          }
        }

        Grid {
          id: calGrid
          width: parent.width
          columns: 7
          columnSpacing: Style.space(2)
          rowSpacing: Style.space(2)

          property int year: root.now.getFullYear()
          property int month: root.now.getMonth() // 0-based
          property date first: new Date(year, month, 1)
          property int startDow: (first.getDay() + 6) % 7 // Monday=0
          property int daysInMonth: new Date(year, month+1, 0).getDate()
          property int today: root.now.getDate()

          Repeater {
            model: [strings.t("cal.mon"), strings.t("cal.tue"), strings.t("cal.wed"), strings.t("cal.thu"), strings.t("cal.fri"), strings.t("cal.sat"), strings.t("cal.sun")]
            delegate: Text {
              required property var modelData
              width: (calGrid.width - Style.space(12)) / 7
              horizontalAlignment: Text.AlignHCenter
              textFormat: Text.PlainText
              text: modelData
              color: Qt.darker(Commons.Color.popups.text, 1.5)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          Repeater {
            model: 42
            delegate: Item {
              required property int index
              property int dayNum: index - calGrid.startDow + 1
              property bool inMonth: dayNum >= 1 && dayNum <= calGrid.daysInMonth
              property bool isToday: inMonth && dayNum === calGrid.today
              width: (calGrid.width - Style.space(12)) / 7
              height: Style.space(28)

              Rectangle {
                anchors.centerIn: parent
                width: Style.space(26); height: Style.space(26); radius: width/2
                color: isToday ? Commons.Color.accent : "transparent"
                visible: inMonth
              }
              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: inMonth ? Commons.I18n.formatNumber(dayNum) : ""
                color: isToday ? Commons.Color.background : Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: isToday
              }
            }
          }
        }

        Row {
          spacing: Style.space(8)
          Button { text: root.weatherEnabled ? strings.t("weather.disable") : strings.t("weather.enable"); foreground: Commons.Color.popups.text; onClicked: root.setWeatherEnabled(!root.weatherEnabled, true) }
          Button { visible: root.weatherEnabled; text: strings.t("weather.refresh"); foreground: Commons.Color.popups.text; onClicked: root.refreshWeather() }
          Button { text: strings.t("weather.openPanel"); foreground: Commons.Color.popups.text; onClicked: { root.popupOpen = false; if (root.bar) root.bar.run("omarchy-shell shell toggle omarchy.weather") } }
          Button { text: strings.t("cal.openCalendar"); foreground: Commons.Color.popups.text; onClicked: { root.popupOpen = false; if (root.bar) root.bar.run("omarchy-shell shell toggle blacksheep.calendar") } }
        }
      }

      // ===== MEDIA TAB =====
      Column {
        visible: root.tab === "media"
        width: parent.width
        spacing: Style.space(10)

        Row {
          width: parent.width
          spacing: Style.space(10)
          visible: root.hasMedia

          BorderSurface {
            width: Style.space(72)
            height: Style.space(72)
            radius: Style.spacing.labelGap
            color: Qt.rgba(1,1,1,0.08)
            borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
            SizedImage {
              anchors.fill: parent
              anchors.margins: Style.space(2)
              crop: true
              cache: false
              url: popup.visible && root.trackArt !== "" ? root.trackArt : ""
              visible: String(url) !== ""
            }
            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              text: "󰝚"
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.displayLarge
              visible: root.trackArt === ""
            }
          }

          Column {
            width: parent.width - Style.space(82)
            spacing: Style.space(4)
            Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: root.trackTitle || strings.t("media.nothingPlaying"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true }
            Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: root.trackArtist; color: Qt.darker(Commons.Color.popups.text, 1.3); font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; visible: text !== "" }
            Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: root.trackAlbum; color: Qt.darker(Commons.Color.popups.text, 1.6); font.family: Style.font.family; font.pixelSize: Style.font.caption; visible: text !== "" }
          }
        }

        Text {
          visible: !root.hasMedia
          textFormat: Text.PlainText
          width: parent.width
          wrapMode: Text.WordWrap
          text: strings.t("media.nothingPlaying")
          color: Qt.darker(Commons.Color.popups.text, 1.4)
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Column {
          visible: root.hasMedia
          width: parent.width
          spacing: Style.space(4)

          Rectangle {
            width: parent.width
            height: Style.space(6)
            radius: 3
            color: Qt.rgba(1,1,1,0.08)
            Rectangle {
              height: parent.height
              radius: 3
              color: Commons.Color.popups.text
              width: root.trackLen > 0 ? parent.width * Math.max(0, Math.min(1, root.trackPos / root.trackLen)) : 0
            }
            MouseArea {
              anchors.fill: parent
              enabled: root.trackLen > 0 && !!root.player
              cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: function(mouse) {
                if (!enabled || !root.player) return
                var pos = Math.max(0, Math.min(root.trackLen, (mouse.x / Math.max(1, width)) * root.trackLen))
                try { root.player.position = pos; root.trackPos = pos } catch(e) {}
              }
            }
          }

          Row {
            width: parent.width
            Text { textFormat: Text.PlainText; text: root.fmtTime(root.trackPos); color: Qt.darker(Commons.Color.popups.text, 1.5); font.family: Style.font.family; font.pixelSize: Style.font.caption; width: parent.width/2 }
            Text { textFormat: Text.PlainText; text: root.trackLen > 0 ? root.fmtTime(root.trackLen) : "--:--"; color: Qt.darker(Commons.Color.popups.text, 1.5); font.family: Style.font.family; font.pixelSize: Style.font.caption; horizontalAlignment: Text.AlignRight; width: parent.width/2 }
          }

          Text {
            visible: root.trackLen <= 0
            textFormat: Text.PlainText
            width: parent.width
            text: "Progress unavailable for this player"
            color: Qt.darker(Commons.Color.popups.text, 1.7)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }

        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(8)
          Button {
            iconText: "󰒮"
            foreground: Commons.Color.popups.text
            enabled: root.player && root.player.canGoPrevious
            opacity: enabled ? 1.0 : 0.4
            onClicked: root.mediaAction("previous")
          }
          Button {
            iconText: root.playIcon
            foreground: Commons.Color.popups.text
            iconSize: Style.font.iconLarge
            enabled: root.player && (root.player.canTogglePlaying || root.player.canPlay || root.player.canPause)
            opacity: enabled ? 1.0 : 0.4
            onClicked: root.mediaAction("playPause")
          }
          Button {
            iconText: "󰒭"
            foreground: Commons.Color.popups.text
            enabled: root.player && root.player.canGoNext
            opacity: enabled ? 1.0 : 0.4
            onClicked: root.mediaAction("next")
          }
        }
      }

      // ===== FILES TAB =====
      Column {
        visible: root.tab === "files"
        width: parent.width
        spacing: Style.space(8)

        Row {
          width: parent.width
          spacing: Style.space(8)
          Text { textFormat: Text.PlainText; text: strings.t("files.title"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true; width: parent.width - actionsRow.implicitWidth - Style.space(8) }
          Row {
            id: actionsRow
            spacing: Style.space(4)
            PanelActionButton { iconText: "󰉍"; tooltipText: strings.t("files.openDownloads"); foreground: Commons.Color.popups.text; onClicked: root.openPath(root.downloadsDir) }
            PanelActionButton { iconText: "󰆴"; tooltipText: strings.t("files.clear"); foreground: Commons.Color.popups.text; onClicked: root.clearTray() }
          }
        }

        Text {
          visible: root.trayFiles.length === 0
          textFormat: Text.PlainText
          width: parent.width
          wrapMode: Text.WordWrap
          text: strings.t("files.empty")
          color: Qt.darker(Commons.Color.popups.text, 1.5)
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Repeater {
          model: root.trayFiles
          delegate: BorderSurface {
            required property var modelData
            required property int index
            width: popupContent.width
            implicitHeight: fileRow.implicitHeight + Style.space(16)
            radius: Style.cornerRadius
            color: fileMa.containsMouse ? Qt.rgba(1,1,1,0.14) : Qt.rgba(1,1,1,0.08)
            borderSpec: Border.controlSpec(fileMa.containsMouse ? "hover-cursor" : "normal", "#ffffff", "#ffffff")
            padding: Style.space(8)

            Row {
              id: fileRow
              x: Style.space(8)
              y: Style.space(8)
              width: parent.width - Style.space(16)
              spacing: Style.space(8)
              Text { textFormat: Text.PlainText; text: "󰈔"; color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.body; anchors.verticalCenter: parent.verticalCenter }
              Column {
                width: parent.width - Style.space(70)
                spacing: Style.space(2)
                anchors.verticalCenter: parent.verticalCenter
                Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideMiddle; text: modelData.name || modelData.path; color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall }
                Text { textFormat: Text.PlainText; width: parent.width; elide: Text.ElideMiddle; text: modelData.path || ""; color: Qt.darker(Commons.Color.popups.text, 1.6); font.family: Style.font.family; font.pixelSize: Style.font.caption }
              }
              PanelActionButton { iconText: "󰏌"; tooltipText: strings.t("files.open"); foreground: Commons.Color.popups.text; onClicked: root.openPath(modelData.path) }
              PanelActionButton { iconText: "󰅖"; tooltipText: strings.t("files.remove"); foreground: Commons.Color.popups.text; onClicked: root.removeTrayIndex(index) }
            }
            MouseArea {
              id: fileMa
              anchors.fill: parent
              hoverEnabled: true
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton) root.revealPath(modelData.path)
                else root.openPath(modelData.path)
              }
              z: -1
            }
          }
        }

        // quick add from recent downloads
        Row {
          width: parent.width
          spacing: Style.space(8)
          Button {
            text: strings.t("files.addRecent")
            foreground: Commons.Color.popups.text
            onClicked: addRecent.running = true
          }
          Text {
            textFormat: Text.PlainText
            text: strings.t("files.hint")
            color: Qt.darker(Commons.Color.popups.text, 1.7)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - Style.space(140)
            wrapMode: Text.WordWrap
          }
        }
      }

      Process {
        id: addRecent
        command: ["bash","-lc","ls -1t " + JSON.stringify(root.downloadsDir) + " 2>/dev/null | head -n 5"]
        stdout: StdioCollector {
          id: addRecentOut
          waitForEnd: true
          onStreamFinished: {
            var lines = String(addRecentOut.text || "").split('\n')
            for (var i=0;i<lines.length;i++) {
              var n = lines[i].trim()
              if (n) root.addTrayPath(root.downloadsDir + '/' + n)
            }
          }
        }
      }

      // ===== SYSTEM TAB =====
      Column {
        visible: root.tab === "system"
        width: parent.width
        spacing: Style.space(10)

        Text { textFormat: Text.PlainText; text: strings.t("system.title"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true }
        Text { visible: !root.monReady; textFormat: Text.PlainText; text: strings.t("system.loading"); color: Qt.darker(Commons.Color.popups.text, 1.5); font.family: Style.font.family; font.pixelSize: Style.font.caption }

        Process {
          id: memoryProcessesProc
          command: ["/usr/bin/python3", root.memorySaverScript, "list"]
          stdout: StdioCollector {
            id: memoryProcessesOut
            waitForEnd: true
            onStreamFinished: {
              try {
                var rows = JSON.parse(String(memoryProcessesOut.text || text || "[]"))
                root.memoryProcesses = Array.isArray(rows) ? rows : []
              } catch (e) { root.memoryProcesses = [] }
            }
          }
        }
        Process {
          id: memoryProcessAction
          command: ["true"]
          onExited: root.refreshMemoryProcesses()
        }
        Process {
          id: memoryCleanAction
          command: ["/usr/bin/python3", root.memorySaverScript, "clean"]
          stdout: StdioCollector {
            id: memoryCleanOut
            waitForEnd: true
          }
          onExited: function(code) { root.handleMemoryCleanResult(code, memoryCleanOut.text) }
        }

        // CPU
        Column {
          width: parent.width; spacing: Style.space(4)
          Row { width: parent.width; spacing: Style.space(8)
            Text { textFormat: Text.PlainText; text: "󰻠  " + strings.t("system.cpu"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; width: Style.space(120) }
            Text { textFormat: Text.PlainText; text: root.fmtPct(root.mon ? root.mon.cpu : null); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; horizontalAlignment: Text.AlignRight; width: parent.width - Style.space(128) }
          }
          Rectangle { width: parent.width; height: Style.space(6); radius: 3; color: Qt.rgba(1,1,1,0.08)
            Rectangle { height: parent.height; radius: 3; color: Commons.Color.popups.text; width: parent.width * Math.max(0, Math.min(1, (root.mon && root.mon.cpu ? root.mon.cpu : 0) / 100)) }
          }
        }

        // Memory
        Column {
          width: parent.width; spacing: Style.space(4)
          Row { width: parent.width; spacing: Style.space(8)
            Text { textFormat: Text.PlainText; text: "󰍛  " + strings.t("system.memory"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; width: Style.space(120) }
            Text { textFormat: Text.PlainText; text: root.mon && root.mon.memory ? (root.fmtBytes(root.mon.memory.used) + " / " + root.fmtBytes(root.mon.memory.total)) : "—"; color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; horizontalAlignment: Text.AlignRight; width: parent.width - Style.space(128) }
          }
          Rectangle { width: parent.width; height: Style.space(6); radius: 3; color: Qt.rgba(1,1,1,0.08)
            Rectangle { height: parent.height; radius: 3; color: Commons.Color.popups.text; width: parent.width * Math.max(0, Math.min(1, (root.mon && root.mon.memory && root.mon.memory.percent ? root.mon.memory.percent : 0) / 100)) }
          }
          Row {
            width: parent.width
            Text {
              textFormat: Text.PlainText
              text: strings.t("system.memoryAvailable").arg(root.fmtBytes(root.mon && root.mon.memory ? root.mon.memory.available : null))
              color: Qt.darker(Commons.Color.popups.text, 1.4)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              width: parent.width / 2
            }
            Text {
              textFormat: Text.PlainText
              text: strings.t("system.memorySwap").arg(root.fmtBytes(root.mon && root.mon.memory ? root.mon.memory.swap_used : null)).arg(root.fmtBytes(root.mon && root.mon.memory ? root.mon.memory.swap_total : null))
              color: Qt.darker(Commons.Color.popups.text, 1.4)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              horizontalAlignment: Text.AlignRight
              width: parent.width / 2
            }
          }
          Row {
            width: parent.width
            spacing: Style.space(8)
            Text {
              textFormat: Text.PlainText
              text: strings.t("system.memorySaver")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width - memoryManageButton.implicitWidth - memoryCleanButton.implicitWidth - Style.space(16)
            }
            Button {
              id: memoryCleanButton
              iconText: "󰃢"
              tooltipText: strings.t("system.memoryClean")
              foreground: Commons.Color.popups.text
              onClicked: root.requestCleanRam()
            }
            Button {
              id: memoryManageButton
              text: root.memorySaverExpanded ? strings.t("system.memoryHide") : strings.t("system.memoryManage")
              foreground: Commons.Color.popups.text
              onClicked: root.toggleMemorySaver()
            }
          }
          Column {
            visible: root.memorySaverExpanded
            width: parent.width
            spacing: Style.space(4)
            Text {
              visible: root.memoryProcesses.length === 0 && !root.memoryConfirmOpen
              textFormat: Text.PlainText
              text: strings.t("system.memoryNoApps")
              color: Qt.darker(Commons.Color.popups.text, 1.4)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
            BorderSurface {
              visible: root.memoryConfirmOpen
              width: parent.width
              implicitHeight: memoryConfirmContent.implicitHeight + Style.space(16)
              radius: Style.cornerRadius
              color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.12)
              borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
              Column {
                id: memoryConfirmContent
                x: Style.space(8)
                y: Style.space(8)
                width: parent.width - Style.space(16)
                spacing: Style.space(6)
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("system.memoryEndConfirm").arg(root.selectedMemoryName).arg(root.selectedMemorySize)
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.WordWrap
                  width: parent.width
                }
                Row {
                  spacing: Style.space(6)
                  Button {
                    text: Commons.I18n.t("common.cancel")
                    foreground: Commons.Color.popups.text
                    onClicked: root.memoryConfirmOpen = false
                  }
                  Button {
                    text: strings.t("system.memoryEnd")
                    foreground: Commons.Color.popups.text
                    onClicked: root.confirmEndMemoryProcess()
                  }
                }
              }
            }
            Repeater {
              model: root.memoryProcesses
              delegate: Row {
                required property var modelData
                width: parent.width
                spacing: Style.space(6)
                Text {
                  textFormat: Text.PlainText
                  text: modelData.name
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - processMemoryText.implicitWidth - endProcessButton.implicitWidth - Style.space(12)
                }
                Text {
                  id: processMemoryText
                  textFormat: Text.PlainText
                  text: root.fmtBytes(modelData.rss)
                  color: Qt.darker(Commons.Color.popups.text, 1.3)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  anchors.verticalCenter: parent.verticalCenter
                }
                Button {
                  id: endProcessButton
                  text: strings.t("system.memoryEnd")
                  foreground: Commons.Color.popups.text
                  onClicked: root.requestEndMemoryProcess(modelData)
                }
              }
            }
          }
          BorderSurface {
            visible: root.memoryCleanConfirmOpen || root.memoryCleanRunning || root.memoryCleanStatus !== ""
            width: parent.width
            implicitHeight: memoryCleanContent.implicitHeight + Style.space(16)
            radius: Style.cornerRadius
            color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.12)
            borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
            Column {
              id: memoryCleanContent
              x: Style.space(8)
              y: Style.space(8)
              width: parent.width - Style.space(16)
              spacing: Style.space(6)
              Text {
                textFormat: Text.PlainText
                text: root.memoryCleanConfirmOpen ? strings.t("system.memoryCleanConfirm") : (root.memoryCleanRunning ? strings.t("system.memoryCleaning") : root.memoryCleanStatus)
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
                width: parent.width
              }
              Row {
                visible: root.memoryCleanConfirmOpen
                spacing: Style.space(6)
                Button {
                  text: Commons.I18n.t("common.cancel")
                  foreground: Commons.Color.popups.text
                  onClicked: root.memoryCleanConfirmOpen = false
                }
                Button {
                  text: strings.t("system.memoryClean")
                  foreground: Commons.Color.popups.text
                  onClicked: root.confirmCleanRam()
                }
              }
            }
          }
        }

        // Storage
        Column {
          width: parent.width; spacing: Style.space(4)
          Row { width: parent.width; spacing: Style.space(8)
            Text { textFormat: Text.PlainText; text: "󰋊  " + strings.t("system.storage"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; width: Style.space(120) }
            Text { textFormat: Text.PlainText; text: root.mon && root.mon.disk ? (root.fmtBytes(root.mon.disk.used) + " / " + root.fmtBytes(root.mon.disk.total)) : "—"; color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall; horizontalAlignment: Text.AlignRight; width: parent.width - Style.space(128) }
          }
          Rectangle { width: parent.width; height: Style.space(6); radius: 3; color: Qt.rgba(1,1,1,0.08)
            Rectangle { height: parent.height; radius: 3; color: Commons.Color.popups.text; width: parent.width * Math.max(0, Math.min(1, (root.mon && root.mon.disk && root.mon.disk.percent ? root.mon.disk.percent : 0) / 100)) }
          }
        }

        // Temperature + network row
        Row {
          width: parent.width
          spacing: Style.space(12)
          BorderSurface {
            width: (parent.width - Style.space(12)) / 2
            implicitHeight: Math.max(tempCardCol.implicitHeight, netCardCol.implicitHeight) + Style.space(20)
            radius: Style.cornerRadius
            color: Qt.rgba(1,1,1,0.08)
            borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
            padding: Style.space(10)
            Column {
              id: tempCardCol
              x: Style.space(10)
              y: Style.space(10)
              width: parent.width - Style.space(20)
              spacing: Style.space(4)
              Row {
                width: parent.width
                spacing: Style.space(6)
                Text { textFormat: Text.PlainText; text: "󰔏 " + strings.t("system.temp"); color: Qt.darker(Commons.Color.popups.text, 1.35); font.family: Style.font.family; font.pixelSize: Style.font.caption; width: parent.width - thermalBadge.implicitWidth - Style.space(6) }
                Text { id: thermalBadge; textFormat: Text.PlainText; text: root.thermalLabel; color: root.thermalColor; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true }
              }
              Text { textFormat: Text.PlainText; text: root.fmtTemp(root.cpuTemp); color: root.thermalLevel === "hot" ? root.thermalColor : Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true }
              Text { visible: root.secondarySensorsText !== ""; textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: root.secondarySensorsText; color: Qt.darker(Commons.Color.popups.text, 1.5); font.family: Style.font.family; font.pixelSize: Style.font.caption }
            }
          }
          BorderSurface {
            width: (parent.width - Style.space(12)) / 2
            implicitHeight: Math.max(tempCardCol.implicitHeight, netCardCol.implicitHeight) + Style.space(20)
            radius: Style.cornerRadius
            color: Qt.rgba(1,1,1,0.08)
            borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
            padding: Style.space(10)
            Column {
              id: netCardCol
              x: Style.space(10)
              y: Style.space(10)
              width: parent.width - Style.space(20)
              spacing: Style.space(4)
              Text { textFormat: Text.PlainText; text: "󰖩 " + strings.t("system.network"); color: Qt.darker(Commons.Color.popups.text, 1.35); font.family: Style.font.family; font.pixelSize: Style.font.caption }
              Text { textFormat: Text.PlainText; text: "↓ " + root.fmtRate(root.mon && root.mon.net ? root.mon.net.down : null); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall }
              Text { textFormat: Text.PlainText; text: "↑ " + root.fmtRate(root.mon && root.mon.net ? root.mon.net.up : null); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall }
            }
          }
        }

        // Thermal control card
        BorderSurface {
          width: parent.width
          implicitHeight: thermalCtrlCol.implicitHeight + Style.space(20)
          radius: Style.cornerRadius
          color: Qt.rgba(1,1,1,0.08)
          borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
          padding: Style.space(10)

          Column {
            id: thermalCtrlCol
            x: Style.space(10)
            y: Style.space(10)
            width: parent.width - Style.space(20)
            spacing: Style.space(8)

            Row {
              width: parent.width
              spacing: Style.space(6)
              Text {
                textFormat: Text.PlainText
                text: "󰜗 " + strings.t("system.thermalControl")
                color: Qt.darker(Commons.Color.popups.text, 1.35)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                width: parent.width - profileStateText.implicitWidth - Style.space(6)
              }
              Text {
                id: profileStateText
                textFormat: Text.PlainText
                text: root.autoCoolEngaged ? strings.t("system.autoCoolActive") : ((root.mon && root.mon.platform_profile) ? String(root.mon.platform_profile) : (root.powerProfile || "—"))
                color: root.autoCoolEngaged ? Commons.Color.accent : Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: root.autoCoolEngaged
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(6)
              Repeater {
                model: [
                  { id: "power-saver", icon: "󰌪", label: strings.t("system.mode.cool") },
                  { id: "balanced", icon: "󰾅", label: strings.t("system.mode.balanced") },
                  { id: "performance", icon: "󰓅", label: strings.t("system.mode.performance") }
                ]
                delegate: BorderSurface {
                  required property var modelData
                  readonly property bool active: root.powerProfile === modelData.id
                  width: (thermalCtrlCol.width - Style.space(12)) / 3
                  implicitHeight: modeInner.implicitHeight + Style.space(10)
                  radius: Style.cornerRadius
                  color: active ? Qt.rgba(1,1,1,0.18) : (modeMa.containsMouse ? Qt.rgba(1,1,1,0.14) : Qt.rgba(1,1,1,0.08))
                  borderSpec: active ? Border.controlSpec("selected", "#ffffff", Commons.Color.accent) : Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)

                  Row {
                    id: modeInner
                    anchors.centerIn: parent
                    spacing: Style.space(4)
                    Text { textFormat: Text.PlainText; text: modelData.icon; color: active ? Commons.Color.accent : Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.caption }
                    Text { textFormat: Text.PlainText; text: modelData.label; color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: active }
                  }
                  MouseArea {
                    id: modeMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.setPowerProfile(modelData.id, false)
                  }
                }
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(8)

              BorderSurface {
                width: thermalCtrlCol.width - thresholdPill.width - Style.space(8)
                implicitHeight: autoCoolRow.implicitHeight + Style.space(10)
                radius: Style.cornerRadius
                color: root.autoCoolEnabled ? Qt.rgba(1,1,1,0.18) : (autoMa.containsMouse ? Qt.rgba(1,1,1,0.14) : "transparent")
                borderSpec: root.autoCoolEnabled ? Border.controlSpec("selected", "#ffffff", Commons.Color.accent) : Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)

                Row {
                  id: autoCoolRow
                  x: Style.space(8)
                  y: Style.space(5)
                  width: parent.width - Style.space(16)
                  spacing: Style.space(6)
                  Text { textFormat: Text.PlainText; text: root.autoCoolEnabled ? "󰄬" : "󰔡"; color: root.autoCoolEnabled ? Commons.Color.accent : Qt.darker(Commons.Color.popups.text, 1.35); font.family: Style.font.family; font.pixelSize: Style.font.caption }
                  Text { textFormat: Text.PlainText; text: strings.t("system.autoCool"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.caption; width: parent.width - Style.space(48); elide: Text.ElideRight }
                  Text { textFormat: Text.PlainText; text: root.autoCoolEnabled ? strings.t("toggle.on") : strings.t("toggle.off"); color: root.autoCoolEnabled ? Commons.Color.accent : Qt.darker(Commons.Color.popups.text, 1.5); font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: root.autoCoolEnabled }
                }
                MouseArea {
                  id: autoMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.autoCoolEnabled = !root.autoCoolEnabled
                    root.checkAutoCool()
                  }
                }
              }

              BorderSurface {
                id: thresholdPill
                width: Style.space(68)
                implicitHeight: threshText.implicitHeight + Style.space(10)
                radius: Style.cornerRadius
                color: threshMa.containsMouse ? Qt.rgba(1,1,1,0.14) : Qt.rgba(1,1,1,0.08)
                borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
                Text {
                  id: threshText
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "≥ " + Commons.I18n.formatNumber(root.autoCoolThreshold) + "°C"
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
                MouseArea {
                  id: threshMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.cycleAutoCoolThreshold()
                }
              }
            }
          }
        }
      }

      // ===== TOGGLES TAB =====
      Column {
        visible: root.tab === "toggles"
        width: parent.width
        spacing: Style.space(10)

        Text { textFormat: Text.PlainText; text: strings.t("toggles.title"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true }

        Grid {
          id: toggleGrid
          width: parent.width
          columns: 6
          columnSpacing: Style.space(8)
          rowSpacing: Style.space(8)

          Repeater {
            model: [
              { icon: "", active: root.stayAwake, tip: strings.t("toggle.awake"), action: function() { root.toggleStayAwake() } },
              { icon: "󰂛", active: root.dnd, tip: strings.t("toggle.dnd"), action: function() { root.toggleDnd() } },
              { icon: "󰔎", active: root.nightLight, tip: strings.t("toggle.nightlight"), action: function() { root.toggleNightLight() } },
              { icon: "󰻂", active: root.recording, tip: strings.t("toggle.recording"), action: function() { root.toggleRecording() } },
              { icon: "󰍬", active: root.dictating, tip: strings.t("toggle.dictate"), action: function() { root.toggleDictate() } },
              { icon: "󰑓", active: false, tip: strings.t("toggle.reload"), action: function() { if (root.bar) root.bar.run("omarchy-shell shell reloadPlugins") } }
            ]
            delegate: BorderSurface {
              required property var modelData
              width: (toggleGrid.width - Style.space(40)) / 6
              height: width
              radius: Style.cornerRadius
              color: modelData.active ? Qt.rgba(1,1,1,0.18) : (iconMa.containsMouse ? Qt.rgba(1,1,1,0.14) : Qt.rgba(1,1,1,0.08))
              borderSpec: modelData.active ? Border.controlSpec("selected", "#ffffff", Commons.Color.accent) : Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: modelData.icon
                color: modelData.active ? Commons.Color.accent : Qt.darker(Commons.Color.popups.text, 1.35)
                font.family: Style.font.family
                font.pixelSize: Style.font.iconLarge
              }
              MouseArea {
                id: iconMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: if (root.bar) root.bar.showTooltip(parent, modelData.tip + (modelData.icon === "󰑓" ? "" : (": " + (modelData.active ? strings.t("toggle.on") : strings.t("toggle.off")))))
                onExited: if (root.bar) root.bar.hideTooltip(parent)
                onClicked: modelData.action()
              }
            }
          }
        }
      }

      // ===== NOTIFICATIONS TAB =====
      Column {
        visible: root.tab === "notifications"
        width: parent.width
        spacing: Style.space(8)

        Row {
          width: parent.width
          spacing: Style.space(8)
          Text { textFormat: Text.PlainText; text: strings.t("notifications.title"); color: Commons.Color.popups.text; font.family: Style.font.family; font.pixelSize: Style.font.subtitle; font.bold: true; width: parent.width - notifActions.implicitWidth - Style.space(8) }
          Row {
            id: notifActions
            spacing: Style.space(4)
            PanelActionButton { iconText: "󰑓"; tooltipText: strings.t("weather.refresh"); foreground: Commons.Color.popups.text; onClicked: root.refreshNotifications() }
            PanelActionButton { iconText: "󰆴"; tooltipText: strings.t("notifications.clear"); foreground: Commons.Color.popups.text; onClicked: root.clearNotifications() }
          }
        }

        Text {
          visible: root.notifications.length === 0
          textFormat: Text.PlainText
          width: parent.width
          wrapMode: Text.WordWrap
          text: strings.t("notifications.empty")
          color: Qt.darker(Commons.Color.popups.text, 1.5)
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Repeater {
          model: root.notifications
          delegate: BorderSurface {
            required property var modelData
            width: popupContent.width
            implicitHeight: notifCol.implicitHeight + Style.space(16)
            radius: Style.cornerRadius
            color: Qt.rgba(1,1,1,0.08)
            borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
            padding: Style.space(8)

            Column {
              id: notifCol
              x: Style.space(8)
              y: Style.space(8)
              width: parent.width - Style.space(16)
              spacing: Style.space(6)

              Row {
                width: parent.width
                spacing: Style.space(6)
                Text {
                  width: parent.width - appCount.implicitWidth - parent.spacing
                  height: appCount.height
                  verticalAlignment: Text.AlignVCenter
                  textFormat: Text.PlainText
                  elide: Text.ElideRight
                  text: modelData.app || strings.t("notifications.app")
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }
                Text {
                  id: appCount
                  textFormat: Text.PlainText
                  text: String(modelData.count || 1)
                  color: Qt.darker(Commons.Color.popups.text, 1.3)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              Repeater {
                model: modelData.items || []
                delegate: Column {
                  required property var modelData
                  width: notifCol.width
                  spacing: Style.space(2)

                  Row {
                    width: parent.width
                    spacing: Style.space(6)
                    Text {
                      width: parent.width - itemTime.implicitWidth - deleteButton.implicitWidth - parent.spacing * 2
                      visible: (modelData.summary || "") !== ""
                      textFormat: Text.PlainText
                      elide: Text.ElideRight
                      text: modelData.summary || ""
                      color: Commons.Color.popups.text
                      font.family: Style.font.family
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                    }
                    Text {
                      id: itemTime
                      textFormat: Text.PlainText
                      text: root.notificationTime(modelData.time)
                      color: Qt.darker(Commons.Color.popups.text, 1.5)
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                    }
                    PanelActionButton {
                      id: deleteButton
                      visible: !!modelData.key
                      iconText: "󰆴"
                      tooltipText: strings.t("notifications.delete")
                      foreground: Commons.Color.popups.text
                      onClicked: root.deleteNotification(modelData.key)
                    }
                  }
                  Text {
                    visible: (modelData.body || "") !== ""
                    textFormat: Text.PlainText
                    width: parent.width
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    text: modelData.body || ""
                    color: Qt.darker(Commons.Color.popups.text, 1.3)
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }
        }
      }
    }

  }
}
