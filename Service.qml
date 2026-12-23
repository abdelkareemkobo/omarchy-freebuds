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
  function pollLite() { _send("poll_lite") }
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

  // Fast local BlueZ + PipeWire check every 6s (zero earbud RFCOMM traffic; enforces Anti-HFP Hi-Fi Lock)
  Timer {
    id: quickTimer
    interval: 6000
    repeat: true
    running: root.active && daemon.running
    onTriggered: root.quick()
  }

  // Battery-friendly RFCOMM poll: 2-packet lite poll every 90s when closed, full poll every 20s when open
  Timer {
    id: rfcommTimer
    interval: root.openPanels > 0 ? 20000 : 90000
    repeat: true
    running: root.active && daemon.running && !!(root.snap && root.snap.connected)
    onTriggered: root.openPanels > 0 ? root.poll() : root.pollLite()
  }

  Timer {
    id: restartTimer
    interval: 2500
    repeat: false
  }
}
