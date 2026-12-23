import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import qs.Commons as Commons
import qs.Ui as Ui

Ui.BarWidget {
  id: root
  moduleName: "kobo.freebuds"

  implicitWidth: mark.implicitWidth
  implicitHeight: mark.implicitHeight

  property bool popupOpen: false
  property bool _regBar: false
  property bool _regPanel: false

  readonly property var snap: Service.snap
  readonly property var pairedEarbuds: {
    const devices = Bluetooth.devices ? Bluetooth.devices.values : []
    return devices.filter(device => device && (device.connected || device.paired || device.bonded)
      && /\bfree\s*(buds|clip|lace|arc)/i.test(device.deviceName || device.name || ""))
  }
  readonly property var earbuds: pairedEarbuds.find(device => device.connected) || pairedEarbuds[0] || null
  readonly property bool connected: (!!earbuds && earbuds.connected) || !!(snap && snap.connected)
  readonly property string address: earbuds ? earbuds.address : (snap && snap.address ? snap.address : "")
  readonly property string deviceTitle: earbuds ? (earbuds.deviceName || earbuds.name) : (snap && snap.name ? snap.name : "")

  readonly property bool hasReading: connected && !!(snap && snap.has_reading)
  readonly property var reading: hasReading ? snap.reading : null
  readonly property var settingsState: reading ? reading.settings : ({})
  readonly property var audioInfo: (connected && snap && snap.audio) ? snap.audio : null
  readonly property var prefs: (snap && snap.prefs) ? snap.prefs : ({})
  readonly property string controlError: (snap && snap.status_error) ? snap.status_error : ""

  readonly property bool nearby: !connected && !!(snap && snap.has_nearby)
  readonly property var activeBatteries: {
    const src = (hasReading && reading) ? reading.batteries : ((nearby && snap) ? snap.nearby : null)
    if (!src) return ({})
    var out = ({})
    if (src.has_left) out.left = { percent: src.left_pct, charging: src.left_charging }
    if (src.has_right) out.right = { percent: src.right_pct, charging: src.right_charging }
    if (src.has_case) out.case = { percent: src.case_pct, charging: src.case_charging }
    return out
  }
  readonly property var batteryParts: ["left", "right", "case"].filter(part => !!activeBatteries[part])

  readonly property bool controlBusy: Service.busy
  readonly property bool busy: Service.busy || (!!earbuds && (earbuds.state === BluetoothDeviceState.Connecting
    || earbuds.state === BluetoothDeviceState.Disconnecting))

  readonly property int battery: connected && earbuds && earbuds.batteryAvailable
    ? Math.round(earbuds.battery * 100) : -1

  readonly property int lowestBattery: {
    if (!connected) return -1
    const reported = batteryParts.filter(part => !activeBatteries[part].charging)
    if (reported.length > 0) return Math.min(...reported.map(part => activeBatteries[part].percent))
    return batteryParts.length === 0 ? battery : -1
  }

  readonly property int earbudBattery: {
    const buds = ["left", "right"].filter(part => !!activeBatteries[part])
    if (buds.length > 0) return Math.min(...buds.map(part => activeBatteries[part].percent))
    return connected ? battery : -1
  }

  readonly property var audioSink: {
    if (!connected || !Pipewire.nodes || !address) return null
    const addrNorm = address.replace(/:/g, "_").toUpperCase()
    return Pipewire.nodes.values.find(node => node && node.isSink && !node.isStream
      && (node.name || "").toUpperCase().startsWith("BLUEZ_OUTPUT." + addrNorm + ".")) || null
  }
  readonly property bool activeOutput: !!audioSink && Pipewire.defaultAudioSink === audioSink
  readonly property var outputProperties: audioSink?.properties || ({})
  readonly property string outputProfile: (audioInfo && audioInfo.active_profile) || outputProperties["api.bluez5.profile"] || ""
  readonly property string outputCodec: (audioInfo && audioInfo.active_codec) || (outputProperties["api.bluez5.codec"] || "").replace(/_/g, "-").toUpperCase()

  readonly property var playbackStreams: playbackLinks.linkGroups
    .map(link => link.source)
    .filter(node => node && node.isStream && node.isSink && node.audio)
  readonly property int playbackVolumePercent: {
    let peak = 0
    for (const stream of playbackStreams) {
      peak = Math.max(peak, ...Array.from(stream.audio.volumes))
    }
    return Math.round(peak * 100)
  }

  readonly property var audioSource: {
    if (!connected || !Pipewire.nodes || !address) return null
    const expected = "BLUEZ_INPUT." + address.toUpperCase()
    return Pipewire.nodes.values.find(node => node && !node.isSink && !node.isStream
      && (node.name || "").toUpperCase() === expected) || null
  }
  readonly property var captureLinks: microphoneLinks.linkGroups.filter(link =>
    link.source === audioSource && link.target && link.target.isStream && !link.target.isSink)
  readonly property bool microphoneActive: captureLinks.some(link => link.state === PwLinkState.Active)

  readonly property var mediaPlayer: {
    const players = Mpris.players.values.filter(player => player && player.canControl
      && player.dbusName !== "org.mpris.MediaPlayer2.playerctld")
    return players.find(player => player.isPlaying)
      || players.find(player => player.trackTitle)
      || players[0] || null
  }

  function close() { popupOpen = false }

  function _syncBar() {
    const on = root.bar !== null
    if (on === _regBar) return
    _regBar = on
    Service.activeBars += on ? 1 : -1
  }

  onPopupOpenChanged: {
    if (popupOpen === _regPanel) return
    _regPanel = popupOpen
    Service.openPanels += popupOpen ? 1 : -1
  }

  Component.onCompleted: _syncBar()
  onBarChanged: _syncBar()
  Component.onDestruction: {
    if (_regPanel) { _regPanel = false; Service.openPanels -= 1 }
    if (_regBar) { _regBar = false; Service.activeBars -= 1 }
  }

  function useAudioOutput() {
    if (audioSink) Pipewire.preferredDefaultAudioSink = audioSink
  }

  function removePlaybackBoost() {
    for (const stream of playbackStreams) {
      const volumes = stream.audio.volumes
      const peak = Math.max(...Array.from(volumes))
      if (Math.round(peak * 100) > 100) {
        stream.audio.volumes = Array.from(volumes, volume => volume / peak)
      }
    }
  }

  function openBluetoothSettings() {
    close()
    Quickshell.execDetached(["omarchy-shell", "omarchy.bluetooth", "toggle"])
  }

  function sendAction(action) {
    if (!connected || controlBusy) return
    Service.setAction(action)
  }

  function setCodec(profile) {
    if (!connected || controlBusy) return
    Service.setCodec(profile)
  }

  function setConnection() {
    if (busy) return
    if (!connected) {
      if (earbuds) earbuds.connect()
      else Service.connectBuds()
    } else {
      Service.disconnectBuds()
    }
  }

  function hasSetting(name) {
    return settingsState[name] !== undefined && settingsState[name] !== null && settingsState[name] >= 0
  }

  function setPreference(name, enabled) {
    Service.setPref(name, enabled)
  }

  PwNodeLinkTracker {
    id: microphoneLinks
    node: root.audioSource
  }
  PwObjectTracker { objects: root.captureLinks }

  PwNodeLinkTracker {
    id: playbackLinks
    node: root.popupOpen ? root.audioSink : null
  }
  PwObjectTracker { objects: root.popupOpen && root.audioSink ? [root.audioSink] : [] }
  PwObjectTracker { objects: root.playbackStreams }

  Commons.Translations { id: labels; directory: Qt.resolvedUrl("i18n") }

  Ui.WidgetButton {
    id: mark
    anchors.fill: parent
    bar: root.bar
    text: "\u{F184F}"
    readonly property bool showPercent: root.earbudBattery >= 0 && !root.vertical
    readonly property bool showBadge: !root.vertical && (showPercent || root.microphoneActive)
    centerFigures: false
    labelVisible: !showBadge
    fixedWidth: showBadge ? badge.implicitWidth + Commons.Style.space(12) : -1
    tooltipText: root.microphoneActive ? labels.t("micInUse")
      : root.earbudBattery >= 0
        ? (root.outputCodec ? (root.deviceTitle + " · " + root.outputCodec + "\n") : "") + labels.t("earbudBattery").arg(Commons.I18n.formatNumber(root.earbudBattery))
        : labels.t("title")
    dimmed: !root.connected && !root.nearby
    active: (root.vertical && root.microphoneActive)
      || (root.lowestBattery >= 0 && root.lowestBattery <= 20)
      || !!(root.connected && root.audioInfo && root.audioInfo.is_hfp)

    Row {
      id: badge
      anchors.centerIn: parent
      spacing: Commons.Style.space(4)
      visible: mark.showBadge
      scale: mark.pressScale

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: mark.text
        textFormat: Text.PlainText
        color: mark.active ? mark.activeColor : mark.foreground
        font.family: mark.fontFamily
        font.pixelSize: Commons.Style.bar.iconFont
      }

      Text {
        visible: mark.showPercent
        anchors.verticalCenter: parent.verticalCenter
        text: labels.t("percent").arg(Commons.I18n.formatNumber(root.earbudBattery))
        textFormat: Text.PlainText
        color: mark.active ? mark.activeColor : mark.foreground
        font.family: mark.fontFamily
        font.pixelSize: Commons.Style.font.bodySmall
      }

      Text {
        visible: root.microphoneActive
        anchors.verticalCenter: parent.verticalCenter
        text: "\u{F036C}"
        textFormat: Text.PlainText
        color: mark.activeColor
        font.family: mark.fontFamily
        font.pixelSize: Commons.Style.bar.iconFont
      }
    }

    onPressed: mouseButton => {
      if (mouseButton === Qt.LeftButton) root.popupOpen = !root.popupOpen
      else if (mouseButton === Qt.MiddleButton) Service.poll()
    }
  }

  Loader {
    active: root.bar !== null
    sourceComponent: ListeningPanel {
      controller: root
      strings: labels
    }
  }
}
