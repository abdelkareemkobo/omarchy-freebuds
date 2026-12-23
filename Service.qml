pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Single persistent pure-Blood `kobo-freebuds daemon` (~1.8 MiB RSS, zero Python).
// Shared across all bar surfaces so multi-monitor setups run ONE daemon.
Singleton {
  id: root

  property var snap: null
  property bool busy: false
  property int activeBars: 0
  property int openPanels: 0
  readonly property bool active: activeBars > 0
  readonly property string binPath: decodeURIComponent(Qt.resolvedUrl("kobo-freebuds").toString().replace(/^file:\/\//, ""))

  function _send(cmd) {
    if (!daemon.running) return
    daemon.write(cmd + "\n")
  }

  function poll() { _send("poll") }
  function quick() { _send("quick") }
  function setAction(action) { busy = true; _send("set " + action) }
  function setCodec(profile) { busy = true; _send("codec " + profile) }
  function setPref(name, on) { _send("pref " + name + " " + (on ? "on" : "off")) }
  function connectBuds() { busy = true; _send("connect") }
  function disconnectBuds() { busy = true; _send("disconnect") }

  onActiveChanged: if (!active) restartTimer.stop()
  onOpenPanelsChanged: if (openPanels > 0) poll()

  Process {
    id: daemon
    command: [root.binPath, "daemon"]
    stdinEnabled: true
    running: root.active && !restartTimer.running
    stdout: SplitParser {
      onRead: line => {
        root.busy = false
        try {
          root.snap = JSON.parse(line)
        } catch (error) {
          // Ignore malformed line
        }
      }
    }
    onRunningChanged: {
      if (running) root.poll()
    }
    onExited: {
      root.busy = false
      if (root.active) restartTimer.restart()
    }
  }

  // Fast BlueZ + PipeWire poll every 4s (also enforces Anti-HFP Hi-Fi Lock)
  Timer {
    id: quickTimer
    interval: 4000
    repeat: true
    running: root.active && daemon.running
    onTriggered: root.quick()
  }

  // Full RFCOMM battery/settings poll every 15s while connected
  Timer {
    id: rfcommTimer
    interval: 15000
    repeat: true
    running: root.active && daemon.running && !!(root.snap && root.snap.connected)
    onTriggered: root.poll()
  }

  Timer {
    id: restartTimer
    interval: 2500
    repeat: false
  }
}
