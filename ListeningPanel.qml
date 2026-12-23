import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell.Bluetooth
import qs.Commons as Commons
import qs.Ui as Ui

Ui.PopupCard {
  id: panel
  required property var controller
  required property var strings

  anchorItem: controller
  bar: controller.bar
  owner: controller
  open: controller.popupOpen
  contentWidth: fittedContentWidth(dp(410))
  contentHeight: fittedContentHeight(body.implicitHeight)

  property bool settingsOpen: false
  property bool eqOpen: false
  readonly property bool mainOpen: !settingsOpen && !eqOpen
  property var draftBands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
  readonly property var eqBandLabels: ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
  readonly property var eqCurves: [
    {title: "eqTargetFlat", action: "custom", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]},
    {title: "eqTargetHarman", action: "custom", bands: [25, 20, 5, -10, -5, 5, 15, 25, 15, 10]},
    {title: "eqTargetSymphony", action: "eq:symphony", bands: [15, 15, 10, -5, 15, 25, 15, -5, 50, 45]},
    {title: "eqTargetHiFi", action: "eq:hifi", bands: [-5, 20, 30, 10, 0, 0, -25, -10, 10, 0]}
  ]
  readonly property color accent: Commons.Color.accent
  readonly property color ink: Commons.Color.popups.text
  readonly property color base: Commons.Color.popups.background
  readonly property color muted: blend(base, ink, 0.7)
  readonly property color surface: blend(base, ink, 0.055)
  readonly property color stroke: blend(base, ink, 0.13)
  readonly property color highlighted: blend(base, accent, 0.27)
  readonly property color warning: Commons.Color.urgent
  readonly property string family: "sans-serif"
  readonly property string iconFamily: Commons.Style.font.family

  readonly property var listeningModes: [
    {title: "off", action: "off", value: 0},
    {title: "anc", hint: "ancHint", action: "anc", value: 1},
    {title: "awareness", hint: "awarenessHint", action: "awareness", value: 2}
  ]
  readonly property var ancLevels: [
    {title: "cozy", action: "cozy", value: 0},
    {title: "dynamic", action: "dynamic", value: 1},
    {title: "general", action: "general", value: 2},
    {title: "ultra", action: "ultra", value: 3}
  ]
  readonly property var eqPresets: [
    {title: "eqDefault", action: "eq:1", value: 1},
    {title: "eqBass", action: "eq:2", value: 2},
    {title: "eqTreble", action: "eq:3", value: 3},
    {title: "eqVoices", action: "eq:9", value: 9},
    {title: "eqCustom", action: "openEq", value: 100}
  ]
  readonly property int activeEqSegment: {
    const p = controller.settingsState.eq_preset ?? -1
    return (p >= 100 || p < -1) ? 100 : p
  }
  readonly property var spatialModes: [
    {title: "off", hint: "spatialOffHint", action: "spatial:0", value: 0},
    {title: "fixed", hint: "fixedHint", action: "spatial:2", value: 2},
    {title: "headTracked", hint: "headTrackedHint", action: "spatial:1", value: 1}
  ]

  readonly property var a2dpCodecOptions: {
    const info = controller.audioInfo
    if (!info || !info.codecs) return []
    return info.codecs
      .filter(c => c.is_a2dp)
      .map((c, idx) => ({title: c.label, rawLabel: true, action: c.profile, value: idx, profile: c.profile}))
  }
  readonly property int activeCodecIndex: {
    const info = controller.audioInfo
    if (!info) return -1
    for (let i = 0; i < a2dpCodecOptions.length; i++) {
      if (a2dpCodecOptions[i].profile === info.active_profile) return i
    }
    return -1
  }

  function dp(amount) { return Commons.Style.space(amount) }

  function blend(background, foreground, amount) {
    return Qt.rgba(background.r * (1 - amount) + foreground.r * amount,
      background.g * (1 - amount) + foreground.g * amount,
      background.b * (1 - amount) + foreground.b * amount, 1)
  }

  function statusLabel() {
    if (!controller.earbuds && !controller.address) return strings.t("unpaired")
    if (controller.earbuds) {
      if (controller.earbuds.state === BluetoothDeviceState.Connecting) return strings.t("connecting")
      if (controller.earbuds.state === BluetoothDeviceState.Disconnecting) return strings.t("disconnecting")
    }
    if (controller.connected) {
      return controller.outputCodec
        ? strings.t("connectedCodec").arg(controller.outputCodec)
        : strings.t("connected")
    }
    return strings.t(controller.nearby ? "nearby" : "disconnected")
  }

  function outputLabel() {
    const profile = controller.outputProfile
    const codec = controller.outputCodec
    if (profile.startsWith("a2dp-sink"))
      return codec ? strings.t("stereoCodec").arg(codec) : strings.t("stereoOutput")
    if (profile.startsWith("headset-head-unit"))
      return codec ? strings.t("handsFreeCodec").arg(codec) : strings.t("handsFreeOutput")
    return codec || strings.t("activeOutput")
  }

  function showSettings(value) {
    settingsOpen = value
    if (value) eqOpen = false
    viewport.contentY = 0
    if (value) backButton.forceActiveFocus()
    else settingsButton.forceActiveFocus()
  }

  function showEq(value) {
    if (value) {
      settingsOpen = false
      syncDraftBands()
    }
    eqOpen = value
    viewport.contentY = 0
    if (value) eqBackButton.forceActiveFocus()
  }

  function syncDraftBands() {
    const saved = controller.settingsState.eq_bands
    if (saved && saved.length === 10) {
      draftBands = saved.map(v => Math.max(-60, Math.min(60, Number(v) || 0)))
    } else {
      draftBands = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    }
  }

  function setDraftBand(idx, val) {
    const next = draftBands.slice()
    next[idx] = Math.max(-60, Math.min(60, Math.round(val)))
    draftBands = next
  }

  function applyDraftBands() {
    controller.sendAction("eq:custom:" + draftBands.join(","))
  }

  function formatDb(tenths) {
    const db = tenths / 10
    return (db > 0 ? "+" : "") + db.toFixed(1)
  }

  onOpenChanged: {
    if (open) {
      settingsOpen = false
      eqOpen = false
      viewport.contentY = 0
    }
  }

  Flickable {
    id: viewport
    anchors.fill: parent
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    contentWidth: width
    contentHeight: body.implicitHeight
    interactive: contentHeight > height
    Keys.onEscapePressed: panel.settingsOpen ? panel.showSettings(false) : (panel.eqOpen ? panel.showEq(false) : panel.close())

    Controls.ScrollBar.vertical: Controls.ScrollBar {
      policy: viewport.contentHeight > viewport.height ? Controls.ScrollBar.AsNeeded : Controls.ScrollBar.AlwaysOff
    }

    ColumnLayout {
      id: body
      width: viewport.width
      spacing: panel.dp(14)

      // ── Hero Card (Gradient + 12-Bar Audio Waveform) ───────────────────
      Rectangle {
        id: hero
        visible: panel.mainOpen
        Layout.fillWidth: true
        implicitHeight: Math.max(panel.dp(78), heroContent.implicitHeight + panel.dp(24))
        radius: panel.dp(14)
        clip: true
        gradient: Gradient {
          orientation: Gradient.Horizontal
          GradientStop { position: 0; color: panel.blend(panel.base, panel.accent, 0.23) }
          GradientStop { position: 1; color: panel.blend(panel.base, panel.accent, 0.08) }
        }

        Row {
          anchors.right: parent.right
          anchors.rightMargin: panel.dp(15)
          anchors.verticalCenter: parent.verticalCenter
          height: panel.dp(58)
          spacing: panel.dp(4)
          opacity: 0.46
          Repeater {
            model: [8, 15, 25, 17, 35, 51, 36, 48, 26, 33, 18, 10]
            Rectangle {
              required property int modelData
              anchors.verticalCenter: parent.verticalCenter
              width: panel.dp(2)
              height: panel.dp(modelData)
              radius: width / 2
              color: panel.blend(panel.base, panel.accent, 0.75)
            }
          }
        }

        RowLayout {
          id: heroContent
          anchors.fill: parent
          anchors.margins: panel.dp(12)
          spacing: panel.dp(12)

          Rectangle {
            Layout.preferredWidth: panel.dp(52)
            Layout.preferredHeight: panel.dp(52)
            radius: panel.dp(13)
            color: panel.blend(panel.base, panel.accent, 0.23)
            border.color: panel.blend(panel.base, panel.accent, 0.44)
            Text {
              anchors.centerIn: parent
              text: "\u{F184F}"
              textFormat: Text.PlainText
              color: panel.accent
              font.family: panel.iconFamily
              font.pixelSize: Commons.Style.font.displayLarge
            }
          }

          ColumnLayout {
            Layout.fillWidth: true
            spacing: panel.dp(4)
            Copy {
              Layout.fillWidth: true
              text: panel.controller.deviceTitle || panel.strings.t("title")
              font.pixelSize: Commons.Style.font.heading
              font.weight: Font.Bold
              elide: Text.ElideRight
            }
            RowLayout {
              Layout.fillWidth: true
              spacing: panel.dp(6)
              Rectangle {
                Layout.preferredWidth: panel.dp(6)
                Layout.preferredHeight: panel.dp(6)
                radius: width / 2
                color: panel.controller.connected && panel.controller.audioInfo && panel.controller.audioInfo.is_hfp
                  ? panel.warning
                  : (panel.controller.connected || panel.controller.nearby ? panel.accent : panel.muted)
              }
              Copy {
                Layout.fillWidth: true
                text: panel.statusLabel()
                color: panel.controller.connected && panel.controller.audioInfo && panel.controller.audioInfo.is_hfp
                  ? panel.warning : panel.muted
                wrapMode: Text.WordWrap
              }
            }
            Copy {
              visible: panel.controller.microphoneActive
              Layout.fillWidth: true
              text: panel.strings.t("micInUse")
              color: panel.warning
              font.weight: Font.DemiBold
              wrapMode: Text.WordWrap
            }
          }
        }
      }

      // ── Battery Strip (Connected & Nearby FDEE) ────────────────────────
      ColumnLayout {
        visible: panel.mainOpen
        Layout.fillWidth: true
        spacing: panel.dp(6)

        RowLayout {
          visible: panel.controller.batteryParts.length > 0
          Layout.fillWidth: true
          spacing: panel.dp(7)
          Repeater {
            model: panel.controller.batteryParts
            BatteryTile {
              required property string modelData
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              label: panel.strings.t(modelData)
              reading: panel.controller.activeBatteries[modelData] || null
            }
          }
        }

        BatteryTile {
          visible: panel.controller.connected && panel.controller.battery >= 0 && panel.controller.batteryParts.length === 0
          Layout.fillWidth: true
          label: panel.strings.t("batteryTitle")
          reading: ({percent: panel.controller.battery, charging: false})
        }
      }

      // ── Now Playing (MPRIS) ────────────────────────────────────────────
      Rectangle {
        id: nowPlaying
        readonly property var player: panel.controller.mediaPlayer
        visible: panel.mainOpen && !!player
        Layout.fillWidth: true
        implicitHeight: playback.implicitHeight + panel.dp(18)
        color: panel.surface
        radius: panel.dp(10)

        RowLayout {
          id: playback
          anchors.fill: parent
          anchors.margins: panel.dp(9)
          spacing: panel.dp(5)

          ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: panel.dp(2)
            Copy {
              text: panel.strings.t("nowPlaying")
              color: panel.muted
            }
            Copy {
              Layout.fillWidth: true
              text: nowPlaying.player?.trackTitle || nowPlaying.player?.identity || panel.strings.t("mediaPlayer")
              font.weight: Font.DemiBold
              elide: Text.ElideRight
            }
            Copy {
              visible: !!nowPlaying.player?.trackArtist
              Layout.fillWidth: true
              text: nowPlaying.player?.trackArtist || ""
              color: panel.muted
              elide: Text.ElideRight
            }
          }

          PlaybackButton {
            label: panel.strings.t("previousTrack")
            glyph: "\u{F04AE}"
            enabled: nowPlaying.player?.canGoPrevious === true
            onClicked: nowPlaying.player?.previous()
          }
          PlaybackButton {
            label: panel.strings.t(nowPlaying.player?.isPlaying ? "pause" : "play")
            glyph: nowPlaying.player?.isPlaying ? "\u{F03E4}" : "\u{F040A}"
            primary: true
            enabled: nowPlaying.player?.canTogglePlaying === true
            onClicked: nowPlaying.player?.togglePlaying()
          }
          PlaybackButton {
            label: panel.strings.t("nextTrack")
            glyph: "\u{F04AD}"
            enabled: nowPlaying.player?.canGoNext === true
            onClicked: nowPlaying.player?.next()
          }
        }
      }

      // ── Noise Control & Strength / Awareness Voice Boost ───────────────
      ColumnLayout {
        visible: panel.mainOpen && panel.controller.connected
        Layout.fillWidth: true
        spacing: panel.dp(7)

        SectionTitle { text: panel.strings.t("noiseControl") }

        Segments {
          options: panel.listeningModes
          chosen: panel.controller.reading ? panel.controller.reading.mode : -1
          enabled: !!panel.controller.reading && !panel.controller.controlBusy
          onPicked: action => panel.controller.sendAction(action)
        }

        Copy {
          visible: !panel.controller.reading || panel.controller.reading.mode !== 0
          Layout.fillWidth: true
          color: panel.muted
          wrapMode: Text.WordWrap
          text: {
            if (!panel.controller.reading) return panel.strings.t("reading")
            const m = panel.listeningModes[panel.controller.reading.mode]
            return (m && m.hint) ? panel.strings.t(m.hint) : ""
          }
        }

        RowLayout {
          visible: !!panel.controller.reading && panel.controller.reading.mode === 1
          Layout.fillWidth: true
          spacing: panel.dp(6)

          Copy {
            visible: parent.width >= panel.dp(340)
            text: panel.strings.t("ancLevel")
            color: panel.muted
          }

          Segments {
            compact: true
            options: panel.ancLevels
            chosen: panel.controller.reading ? panel.controller.reading.level : -1
            enabled: !panel.controller.controlBusy
            onPicked: action => panel.controller.sendAction(action)
          }
        }

        Setting {
          visible: !!panel.controller.reading && panel.controller.reading.mode === 2
          enabled: !panel.controller.controlBusy
          title: panel.strings.t("voiceBoost")
          detail: panel.strings.t("voiceBoostHint")
          selected: panel.controller.reading && panel.controller.reading.level === 1
          onClicked: panel.controller.sendAction(selected ? "awareness" : "voiceBoost")
        }
      }

      // ── Audio Quality: Live PipeWire Codec + Hardware EQ ───────────────
      ColumnLayout {
        visible: panel.mainOpen && panel.controller.connected && (panel.a2dpCodecOptions.length > 0 || panel.controller.hasSetting("eq_preset"))
        Layout.fillWidth: true
        spacing: panel.dp(7)

        SectionTitle { text: panel.strings.t("audioQuality") }

        RowLayout {
          visible: panel.a2dpCodecOptions.length > 0
          Layout.fillWidth: true
          spacing: panel.dp(6)

          Copy {
            visible: parent.width >= panel.dp(340)
            text: panel.strings.t("codecLabel")
            color: panel.muted
          }

          Segments {
            compact: true
            options: panel.a2dpCodecOptions
            chosen: panel.activeCodecIndex
            enabled: !panel.controller.controlBusy
            onPicked: profile => panel.controller.setCodec(profile)
          }
        }

        RowLayout {
          visible: panel.controller.hasSetting("eq_preset")
          Layout.fillWidth: true
          spacing: panel.dp(6)

          Copy {
            visible: parent.width >= panel.dp(340)
            text: panel.strings.t("eqLabel")
            color: panel.muted
          }

          Segments {
            compact: true
            options: panel.eqPresets
            chosen: panel.activeEqSegment
            enabled: !panel.controller.controlBusy
            onPicked: action => {
              if (action === "openEq") panel.showEq(true)
              else panel.controller.sendAction(action)
            }
          }
        }

        Action {
          visible: panel.controller.hasSetting("eq_preset")
          Layout.fillWidth: true
          enabled: !panel.controller.controlBusy
          text: panel.strings.t("eqTuneButton")
          iconText: "\u{F062E}"
          onClicked: panel.showEq(true)
        }
      }

      // ── Spatial Audio ──────────────────────────────────────────────────
      ColumnLayout {
        visible: panel.mainOpen && panel.controller.hasSetting("spatial")
        Layout.fillWidth: true
        spacing: panel.dp(7)

        SectionTitle { text: panel.strings.t("spatial") }

        Segments {
          options: panel.spatialModes
          chosen: panel.controller.settingsState.spatial ?? -1
          enabled: !panel.controller.controlBusy
          onPicked: action => panel.controller.sendAction(action)
        }

        Copy {
          Layout.fillWidth: true
          color: panel.muted
          wrapMode: Text.WordWrap
          text: panel.strings.t(panel.spatialModes.find(mode => mode.value === panel.controller.settingsState.spatial)?.hint || "spatialOffHint")
        }
      }

      // ── 10-Band On-Bud Hardware DSP EQ Sub-Page ────────────────────────
      ColumnLayout {
        visible: panel.eqOpen
        Layout.fillWidth: true
        spacing: panel.dp(10)

        Action {
          id: eqBackButton
          Layout.fillWidth: true
          text: panel.strings.t("backToListening")
          iconText: Commons.I18n.rightToLeft ? "\u{F0054}" : "\u{F004D}"
          onClicked: panel.showEq(false)
        }

        SectionTitle { text: panel.strings.t("eqPageTitle") }

        Copy {
          Layout.fillWidth: true
          color: panel.muted
          wrapMode: Text.WordWrap
          text: panel.strings.t("eqPageHint")
        }

        // Quick DSP Target Curves
        RowLayout {
          Layout.fillWidth: true
          spacing: panel.dp(4)
          Repeater {
            model: panel.eqCurves
            Controls.Button {
              id: curveBtn
              required property var modelData
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              implicitHeight: panel.dp(30)
              hoverEnabled: true
              enabled: !panel.controller.controlBusy
              text: panel.strings.t(modelData.title)
              onClicked: {
                panel.draftBands = modelData.bands.slice()
                if (modelData.action === "custom") panel.applyDraftBands()
                else panel.controller.sendAction(modelData.action)
              }
              background: Rectangle {
                radius: panel.dp(7)
                color: curveBtn.hovered ? panel.highlighted : panel.surface
                border.color: curveBtn.activeFocus ? panel.accent : panel.stroke
              }
              contentItem: Copy {
                text: curveBtn.text
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                font.pixelSize: Commons.Style.font.bodySmall
                font.weight: Font.Medium
                elide: Text.ElideRight
              }
              leftPadding: panel.dp(2)
              rightPadding: panel.dp(2)
            }
          }
        }

        // 10-Band Vertical Sliders (31 Hz .. 16 kHz, -6.0 .. +6.0 dB)
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: panel.dp(186)
          radius: panel.dp(10)
          color: panel.surface
          border.color: panel.stroke

          // Center 0 dB reference line
          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: panel.dp(8)
            anchors.rightMargin: panel.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            height: 1
            color: panel.stroke
            opacity: 0.9
          }

          RowLayout {
            anchors.fill: parent
            anchors.margins: panel.dp(8)
            spacing: panel.dp(2)

            Repeater {
              model: 10
              ColumnLayout {
                required property int index
                readonly property int bandVal: panel.draftBands[index] ?? 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: panel.dp(4)

                Copy {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  text: panel.formatDb(bandVal)
                  font.pixelSize: Commons.Style.font.caption
                  color: bandVal === 0 ? panel.muted : panel.accent
                  font.weight: bandVal === 0 ? Font.Normal : Font.DemiBold
                }

                Controls.Slider {
                  id: bandSlider
                  Layout.alignment: Qt.AlignHCenter
                  Layout.fillHeight: true
                  orientation: Qt.Vertical
                  from: -60
                  to: 60
                  stepSize: 5
                  snapMode: Controls.Slider.SnapAlways
                  value: bandVal
                  enabled: !panel.controller.controlBusy
                  onMoved: panel.setDraftBand(index, value)

                  background: Rectangle {
                    x: bandSlider.leftPadding + bandSlider.availableWidth / 2 - width / 2
                    y: bandSlider.topPadding
                    width: panel.dp(4)
                    height: bandSlider.availableHeight
                    radius: width / 2
                    color: panel.stroke

                    Rectangle {
                      readonly property real midY: parent.height / 2
                      readonly property real posY: bandSlider.visualPosition * parent.height
                      width: parent.width
                      radius: width / 2
                      y: Math.min(midY, posY)
                      height: Math.abs(posY - midY)
                      color: panel.accent
                    }
                  }

                  handle: Rectangle {
                    x: bandSlider.leftPadding + bandSlider.availableWidth / 2 - width / 2
                    y: bandSlider.topPadding + bandSlider.visualPosition * (bandSlider.availableHeight - height)
                    width: panel.dp(14)
                    height: panel.dp(14)
                    radius: width / 2
                    color: bandSlider.pressed ? panel.accent : panel.ink
                    border.color: panel.accent
                    border.width: panel.dp(2)
                  }
                }

                Copy {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  text: panel.eqBandLabels[index]
                  font.pixelSize: Commons.Style.font.caption
                  color: panel.muted
                }
              }
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: panel.dp(6)

          Action {
            Layout.fillWidth: true
            enabled: !panel.controller.controlBusy
            text: panel.strings.t("eqApply")
            iconText: "\u{F012C}"
            onClicked: panel.applyDraftBands()
          }

          Action {
            enabled: !panel.controller.controlBusy
            text: panel.strings.t("eqReset")
            iconText: "\u{F0450}"
            onClicked: {
              panel.draftBands = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
              panel.applyDraftBands()
            }
          }
        }
      }

      // ── Settings Sub-Page (Audio Locks, Firmware Quality, Earbud Toggles)
      ColumnLayout {
        visible: panel.settingsOpen
        Layout.fillWidth: true
        spacing: panel.dp(8)

        Action {
          id: backButton
          Layout.fillWidth: true
          text: panel.strings.t("backToListening")
          iconText: Commons.I18n.rightToLeft ? "\u{F0054}" : "\u{F004D}"
          onClicked: panel.showSettings(false)
        }

        SectionTitle { text: panel.strings.t("audioQualitySettings") }

        Setting {
          title: panel.strings.t("hifiLock")
          detail: panel.strings.t("hifiLockHint")
          selected: panel.controller.prefs.hifi_lock === true
          onClicked: panel.controller.setPreference("hifi_lock", !selected)
        }

        Setting {
          visible: panel.controller.hasSetting("sound_quality")
          enabled: !panel.controller.controlBusy
          title: panel.strings.t("ldacPriority")
          detail: panel.strings.t("ldacPriorityHint")
          selected: panel.controller.settingsState.sound_quality === 1
          onClicked: panel.controller.sendAction(selected ? "quality:0" : "quality:1")
        }

        Setting {
          visible: panel.controller.hasSetting("low_latency")
          enabled: !panel.controller.controlBusy
          title: panel.strings.t("lowLatency")
          detail: panel.strings.t("lowLatencyHint")
          selected: panel.controller.settingsState.low_latency === 1
          onClicked: panel.controller.sendAction(selected ? "lowLatency:0" : "lowLatency:1")
        }

        SectionTitle { text: panel.strings.t("deviceSettings") }

        Repeater {
          model: [
            {key: "wear", title: "wear", hint: "wearHint", act: "wear"},
            {key: "single_anc", title: "singleAnc", hint: "singleAncHint", act: "singleAnc"},
            {key: "head_motion", title: "headMotion", hint: "headMotionHint", act: "headMotion"},
            {key: "dual_connect", title: "dualConnect", hint: "dualConnectHint", act: "dualConnect"}
          ]
          Setting {
            required property var modelData
            visible: panel.controller.hasSetting(modelData.key)
            enabled: !panel.controller.controlBusy
            title: panel.strings.t(modelData.title)
            detail: panel.strings.t(modelData.hint)
            selected: panel.controller.settingsState[modelData.key] === 1
            onClicked: panel.controller.sendAction(modelData.act + (selected ? ":0" : ":1"))
          }
        }

        Setting {
          title: panel.strings.t("reconnect")
          detail: panel.strings.t("reconnectHint")
          selected: panel.controller.prefs.reconnect === true
          onClicked: panel.controller.setPreference("reconnect", !selected)
        }

        Action {
          visible: !!panel.controller.earbuds || !!panel.controller.address
          Layout.fillWidth: true
          enabled: !panel.controller.busy
          text: panel.strings.t(panel.controller.connected ? "disconnect" : "connect")
          iconText: "\u{F00AF}"
          onClicked: panel.controller.setConnection()
        }

        Copy {
          visible: !!panel.controller.snap
          Layout.fillWidth: true
          color: panel.muted
          font.pixelSize: Commons.Style.font.caption
          text: panel.controller.snap
            ? panel.strings.t("engineFooter")
                .arg((panel.controller.snap.sample_us / 1000).toFixed(1))
                .arg(panel.controller.reading && panel.controller.reading.fw_ver ? (" · FW " + panel.controller.reading.fw_ver) : "")
            : ""
        }
      }

      // ── Error & Playback Boost Warnings ────────────────────────────────
      Copy {
        visible: panel.controller.controlError !== ""
        Layout.fillWidth: true
        color: panel.warning
        wrapMode: Text.WordWrap
        text: panel.strings.t(panel.controller.controlError || "controlUnavailable")
      }

      RowLayout {
        visible: panel.mainOpen && panel.controller.playbackVolumePercent > 100
        Layout.fillWidth: true
        spacing: panel.dp(8)

        Copy {
          Layout.fillWidth: true
          wrapMode: Text.WordWrap
          color: panel.warning
          text: panel.strings.t("playbackBoost").arg(
            Commons.I18n.formatNumber(panel.controller.playbackVolumePercent))
        }

        Action {
          text: panel.strings.t("removeBoost")
          onClicked: panel.controller.removePlaybackBoost()
        }
      }

      // ── Footer Action Bar ──────────────────────────────────────────────
      Rectangle {
        visible: panel.mainOpen
        Layout.fillWidth: true
        implicitHeight: Math.max(panel.dp(51), footer.implicitHeight + panel.dp(12))
        color: panel.surface
        radius: panel.dp(10)

        RowLayout {
          id: footer
          anchors.fill: parent
          anchors.margins: panel.dp(6)
          spacing: panel.dp(5)

          ColumnLayout {
            visible: panel.controller.activeOutput
            Layout.fillWidth: true
            Layout.leftMargin: panel.dp(7)
            spacing: panel.dp(2)
            Copy { text: panel.strings.t("audioOutput"); color: panel.muted }
            Copy {
              Layout.fillWidth: true
              text: panel.outputLabel()
              font.weight: Font.DemiBold
              elide: Text.ElideRight
            }
          }

          Action {
            visible: !panel.controller.activeOutput
            Layout.fillWidth: true
            enabled: !panel.controller.busy && (!panel.controller.connected || !!panel.controller.audioSink)
            text: panel.strings.t(!panel.controller.earbuds && !panel.controller.address ? "settings"
              : !panel.controller.connected ? "connect"
              : panel.controller.audioSink ? "selectOutput" : "connected")
            iconText: panel.controller.audioSink ? "\u{F02CB}" : "\u{F00AF}"
            onClicked: {
              if (!panel.controller.earbuds && !panel.controller.address) panel.controller.openBluetoothSettings()
              else if (!panel.controller.connected) panel.controller.setConnection()
              else if (panel.controller.audioSink) panel.controller.useAudioOutput()
            }
          }

          Action {
            id: settingsButton
            visible: !!panel.controller.earbuds || !!panel.controller.address
            text: panel.strings.t("deviceSettings")
            iconText: "\u{F0493}"
            onClicked: panel.showSettings(true)
          }
        }
      }
    }
  }

  component Copy: Text {
    textFormat: Text.PlainText
    color: panel.ink
    font.family: panel.family
    font.pixelSize: Commons.Style.font.body
  }

  component SectionTitle: Copy {
    Layout.fillWidth: true
    font.weight: Font.Bold
    font.pixelSize: Commons.Style.font.subtitle
    wrapMode: Text.WordWrap
  }

  component BatteryTile: Rectangle {
    id: tile
    required property string label
    required property var reading
    readonly property real percentage: reading ? Math.max(0, Math.min(reading.percent, 100)) / 100 : 0
    readonly property color levelColor: reading && !reading.charging && reading.percent <= 20 ? panel.warning : panel.accent
    implicitHeight: stats.implicitHeight + panel.dp(18)
    color: panel.surface
    radius: panel.dp(10)

    ColumnLayout {
      id: stats
      anchors.fill: parent
      anchors.margins: panel.dp(9)
      spacing: panel.dp(4)
      Copy {
        Layout.fillWidth: true
        text: tile.label
        elide: Text.ElideRight
        color: panel.muted
      }
      Copy {
        Layout.fillWidth: true
        text: tile.reading ? panel.strings.t(tile.reading.charging ? "chargingPercent" : "percent")
          .arg(Commons.I18n.formatNumber(tile.reading.percent)) : "—"
        font.pixelSize: Commons.Style.font.heading
        font.weight: Font.Bold
        elide: Text.ElideRight
      }
      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: panel.dp(3)
        radius: height / 2
        color: panel.stroke
        Rectangle {
          anchors.left: parent.left
          height: parent.height
          width: parent.width * tile.percentage
          radius: height / 2
          color: tile.levelColor
        }
      }
    }
  }

  component Action: Ui.Button {
    fontFamily: panel.family
    foreground: panel.ink
    accent: panel.accent
    focusable: true
    leftAlign: true
    horizontalPadding: panel.dp(7)
    verticalPadding: panel.dp(7)
  }

  component PlaybackButton: Controls.Button {
    id: transport
    required property string label
    required property string glyph
    property bool primary: false
    implicitWidth: panel.dp(primary ? 38 : 31)
    implicitHeight: implicitWidth
    hoverEnabled: true
    focusPolicy: Qt.StrongFocus
    Accessible.name: label
    Controls.ToolTip.visible: hovered
    Controls.ToolTip.text: label
    Controls.ToolTip.delay: 350
    padding: 0
    contentItem: Copy {
      text: transport.glyph
      color: transport.enabled ? panel.ink : panel.muted
      opacity: transport.enabled ? 1 : 0.52
      font.family: panel.iconFamily
      font.pixelSize: Commons.Style.font.iconLarge
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
    }
    background: Rectangle {
      radius: width / 2
      color: !transport.enabled ? "transparent" : transport.primary ? panel.highlighted
        : transport.hovered ? panel.blend(panel.base, panel.ink, 0.1) : "transparent"
      border.color: transport.activeFocus ? panel.accent : "transparent"
    }
  }

  component Segments: Rectangle {
    id: group
    required property var options
    required property int chosen
    property bool compact: false
    signal picked(string action)
    Layout.fillWidth: true
    implicitHeight: optionsRow.implicitHeight + panel.dp(6)
    color: panel.surface
    radius: panel.dp(9)

    RowLayout {
      id: optionsRow
      anchors.fill: parent
      anchors.margins: panel.dp(3)
      spacing: panel.dp(3)
      Repeater {
        model: group.options
        Controls.Button {
          id: option
          required property var modelData
          readonly property bool selected: modelData.value === group.chosen
          Layout.fillWidth: true
          Layout.preferredWidth: 1
          Layout.minimumWidth: 0
          implicitHeight: panel.dp(group.compact ? 29 : 36)
          text: modelData.rawLabel ? String(modelData.title) : panel.strings.t(modelData.title)
          hoverEnabled: true
          focusPolicy: Qt.StrongFocus
          Accessible.role: Accessible.RadioButton
          Accessible.checked: selected
          onClicked: group.picked(modelData.action)
          background: Rectangle {
            radius: panel.dp(7)
            color: option.selected ? panel.highlighted : option.hovered ? panel.blend(panel.base, panel.ink, 0.1) : "transparent"
            border.color: option.activeFocus ? panel.accent : option.selected ? panel.blend(panel.base, panel.accent, 0.52) : "transparent"
          }
          contentItem: Copy {
            text: option.text
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            color: !option.enabled && !option.selected ? panel.muted : panel.ink
            font.pixelSize: group.compact ? Commons.Style.font.bodySmall : Commons.Style.font.body
            font.weight: option.selected ? Font.Bold : Font.Medium
            elide: Text.ElideRight
          }
          leftPadding: panel.dp(2)
          rightPadding: panel.dp(2)
          topPadding: 0
          bottomPadding: 0
        }
      }
    }
  }

  component Setting: Controls.Button {
    id: setting
    required property string title
    required property string detail
    required property bool selected
    Layout.fillWidth: true
    text: title
    padding: panel.dp(9)
    hoverEnabled: true
    Accessible.role: Accessible.CheckBox
    Accessible.checked: selected
    Accessible.description: detail
    background: Rectangle {
      color: setting.hovered && setting.enabled ? panel.blend(panel.base, panel.ink, 0.09) : panel.surface
      radius: panel.dp(9)
      border.color: setting.activeFocus ? panel.accent : "transparent"
    }
    contentItem: RowLayout {
      spacing: panel.dp(8)
      ColumnLayout {
        Layout.fillWidth: true
        spacing: panel.dp(3)
        Copy {
          Layout.fillWidth: true
          text: setting.title
          font.weight: Font.DemiBold
          wrapMode: Text.WordWrap
        }
        Copy {
          Layout.fillWidth: true
          text: setting.detail
          color: panel.muted
          wrapMode: Text.WordWrap
        }
      }
      Ui.ToggleSwitch {
        checked: setting.selected
        interactive: false
        rounded: true
      }
    }
  }
}
