import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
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
  property var snapshots: ({})
  property string controlError: ""
  readonly property string clientPath: decodeURIComponent(Qt.resolvedUrl("freebudsctl.py").toString().replace(/^file:\/\//, ""))
  readonly property var pairedEarbuds: {
    const devices = Bluetooth.devices ? Bluetooth.devices.values : []
    return devices.filter(device => device && (device.connected || device.paired || device.bonded)
      && /\bfree\s*(buds|clip|lace|arc)/i.test(device.deviceName || device.name || ""))
  }
  readonly property var earbuds: pairedEarbuds.find(device => device.connected) || pairedEarbuds[0] || null
  readonly property bool connected: !!earbuds && earbuds.connected
  readonly property string address: earbuds ? earbuds.address : ""
  readonly property var snapshot: snapshots[address] || null
  readonly property bool supportsControls: !!snapshot && connected
  readonly property var controls: snapshot && snapshot.reading ? snapshot.reading : null
  readonly property var settingsState: controls ? controls.settings : ({})
  readonly property var nearbyBatteries: snapshot ? snapshot.nearby : ({})
  readonly property bool nearby: !connected && Object.keys(nearbyBatteries).length > 0
  readonly property var displayedBatteries: nearby ? nearbyBatteries : (controls ? controls.batteries : ({}))
  readonly property bool controlBusy: controlRequest.running || !!(snapshot && snapshot.busy)
  readonly property bool busy: !!earbuds && (earbuds.state === BluetoothDeviceState.Connecting
    || earbuds.state === BluetoothDeviceState.Disconnecting)
  readonly property int battery: connected && earbuds.batteryAvailable
    ? Math.round(earbuds.battery * 100) : -1
  readonly property var audioSink: {
    if (!connected || !Pipewire.nodes) return null
    const address = earbuds.address.replace(/:/g, "_").toUpperCase()
    return Pipewire.nodes.values.find(node => node && node.isSink && !node.isStream
      && (node.name || "").toUpperCase().startsWith("BLUEZ_OUTPUT." + address + ".")) || null
  }
  readonly property bool activeOutput: !!audioSink && Pipewire.defaultAudioSink === audioSink
  readonly property var audioSource: {
    if (!connected || !Pipewire.nodes) return null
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
  readonly property var batteryParts: ["left", "right", "case"]
    .filter(part => displayedBatteries[part])
  readonly property int lowestBattery: {
    const reported = connected ? batteryParts.filter(part => !controls.batteries[part].charging) : []
    if (reported.length > 0) return Math.min(...reported.map(part => controls.batteries[part].percent))
    return connected && batteryParts.length === 0 ? battery : -1
  }

  readonly property int earbudBattery: {
    if (!connected) return -1
    const buds = ["left", "right"].filter(part => displayedBatteries[part])
    return buds.length ? Math.min(...buds.map(part => displayedBatteries[part].percent)) : battery
  }

  function close() { popupOpen = false }

  function useAudioOutput() {
    if (audioSink) Pipewire.preferredDefaultAudioSink = audioSink
  }

  function openBluetoothSettings() {
    close()
    Quickshell.execDetached(["omarchy-shell", "omarchy.bluetooth", "toggle"])
  }

  function refresh(action) {
    if (!supportsControls || controlBusy) return
    controlError = ""
    controlRequest.command = ["python3", "-B", clientPath, "set", address, action]
    controlRequest.running = true
  }

  function setConnection() {
    if (!earbuds || busy) return
    if (!connected) earbuds.connect()
    else if (snapshot) Quickshell.execDetached(["python3", "-B", clientPath, "disconnect", address])
    else earbuds.disconnect()
  }

  function hasSetting(name) {
    return settingsState[name] !== undefined && settingsState[name] !== null
  }

  function setPreference(name, enabled) {
    Quickshell.execDetached(["python3", "-B", clientPath, "preference", name, enabled ? "on" : "off"])
  }

  PwNodeLinkTracker {
    id: microphoneLinks
    node: root.audioSource
  }

  PwObjectTracker { objects: root.captureLinks }

  onAddressChanged: controlError = ""
  onPopupOpenChanged: if (popupOpen) controlError = ""

  Process {
    id: statusWatch
    command: ["python3", "-B", root.clientPath, "watch", "--include-busy"]
    running: root.bar !== null
    stdout: SplitParser {
      onRead: line => {
        try {
          root.snapshots = JSON.parse(line)
        } catch (error) {
          root.snapshots = ({})
        }
      }
    }
    onExited: {
      root.snapshots = ({})
      if (root.bar) reconnectWatch.restart()
    }
  }

  Timer {
    id: reconnectWatch
    interval: 3000
    onTriggered: if (root.bar) statusWatch.running = true
  }

  Process {
    id: controlRequest
    stdout: StdioCollector { id: reply; waitForEnd: true }
    onExited: exitCode => {
      if (command[4] !== root.address) return
      if (exitCode !== 0) {
        root.controlError = "controlUnavailable"
        return
      }
      try {
        if (!JSON.parse(reply.text).confirmed) root.controlError = "modeUnconfirmed"
      } catch (error) {
        root.controlError = "controlUnavailable"
      }
    }
  }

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
    tooltipText: root.microphoneActive ? labels.t("micInUse") : root.earbudBattery >= 0
      ? labels.t("earbudBattery").arg(Commons.I18n.formatNumber(root.earbudBattery))
      : labels.t("title")
    dimmed: !root.connected && !root.nearby
    active: (root.vertical && root.microphoneActive) || (root.lowestBattery >= 0 && root.lowestBattery <= 20)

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
