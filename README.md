# FreeBuds for Omarchy (Blood Engine)

A native **Blood**-powered listening panel and audio-quality controller for Huawei FreeBuds in the Omarchy Quickshell bar. Zero Python daemons, zero systemd service needed.

- **Single `1.8 MiB` Blood daemon (`kobo-freebuds daemon`)** shared across all bar monitors via a QML singleton (`Service.qml`) — down from `59.5 MiB` (`88 MiB` multi-monitor) across Python `freebudsd.py` + `freebudsctl.py` (**`33×` less RAM**, **`27×` faster** status queries).
- **Audio Quality & Codec Control:** Live PipeWire A2DP codec switcher (**LDAC HQ 990 kbps**, **SBC-XQ 551 kbps**, **AAC**, **SBC**), **Anti-HFP Hi-Fi Lock** (prevents apps from silently downgrading stereo A2DP music into 16 kHz mono HFP), **Firmware LDAC Priority** (`2B A2`/`2B A3`), **Hardware EQ presets** (`Default`, `Bass`, `Treble`, `Voices` via `2B 49`/`2B 4A`), and **Low-Latency Mode** (`2B 6C`).
- **Full Listening Panel:** Gradient hero card with live codec status, Left/Right/Case battery tiles (connected and nearby FDEE proximity beacon), MPRIS Now Playing controls, ANC + 4 depth levels + Awareness Voice Boost, Spatial Audio (Off / Fixed / Head-Tracked), Wear Detection, Single-Earbud ANC, Head Gestures, Dual-Connect, PipeWire mic-in-use badge, and >100% app volume boost guard.

![FreeBuds listening panel with Now Playing](preview.png)

## Architecture (Native Blood)

- `blood/packages/freebuds_proto` (`caps: []`, `test_caps: []`, **zero FFI**): pure Huawei SPP `0x5A` framing, `@overflow(wrap)` CRC-16/XMODEM, zero-panic streaming extractor, TLV codecs, compact FDEE proximity beacon decoder, PipeWire card/codec parser, and `@derive(std.Json)` snapshots — verified byte-for-byte against captured FreeBuds 7i frames (`blood test`).
- `blood/packages/freebuds_host`: `linear struct RfcommLink` (compiler-enforced RFCOMM fd cleanup via `defer rfcomm_close(move link)`) over a minimal 45-line Linux `AF_BLUETOOTH` socket leaf (`c_src/bt_rfcomm.c`), BlueZ `busctl --json=short` discovery, and PipeWire `pactl` codec/Hi-Fi-Lock control.

## Benchmarks (Before Python vs After Blood)

| Metric | Python (`freebudsd` + `freebudsctl`) | Blood (`kobo-freebuds`) | Gain |
| --- | ---: | ---: | --- |
| Background processes | `2` (`3` on dual-monitor) | **`1`** (0 Python) | Eliminated Python |
| Resident memory (RSS) | `59.5 MiB` (`88 MiB` dual-monitor) | **`1.78 MiB`** | **`33.4×` less RAM** |
| Status query latency | `83.7 ms` | **`3.1 ms`** (`2.4 ms` internal) | **`27.0×` faster** |

## Build & Install

Requires Omarchy with Quickshell, BlueZ, PipeWire, WirePlumber, and the [Blood](https://blood-lang.org/) toolchain (`v0.0.19+`).

```sh
# 1. Run pure protocol proofs & build the Blood binary
cd blood
blood check && blood test && blood lint packages/freebuds_proto/src packages/freebuds_host/src
blood build freebuds_host.main --opt 3 -o ../kobo-freebuds
cd ..

# 2. Install into Omarchy plugins
mkdir -p ~/.config/omarchy/plugins/kobo.freebuds/i18n
cp manifest.json qmldir Service.qml BarWidget.qml ListeningPanel.qml kobo-freebuds \
   ~/.config/omarchy/plugins/kobo.freebuds/
cp i18n/en.json ~/.config/omarchy/plugins/kobo.freebuds/i18n/

# 3. Optional: install WirePlumber LDAC HQ (990 kbps) + SBC-XQ config
install -Dm644 wireplumber/61-kobo-freebuds-hifi.conf \
  ~/.config/wireplumber/wireplumber.conf.d/61-kobo-freebuds-hifi.conf
systemctl --user restart wireplumber

# 4. Restart Omarchy shell to load the updated plugin
omarchy-restart-shell
```

## Unlocking LDAC on FreeBuds 7i

1. Open the FreeBuds panel → **Device settings** → enable **Firmware LDAC priority** (`2B A2`).
2. Set **Spatial audio** to **Off** (Huawei firmware disables LDAC while Spatial Audio is active).
3. Click **Disconnect**, then **Connect** once so BlueZ renegotiates A2DP with LDAC.
4. Select **LDAC** (or **SBC-XQ**) under **Audio quality & EQ**. Keep **Anti-HFP Hi-Fi lock** ON to prevent apps from dropping audio to 16 kHz mono hands-free mode.

## License and credits

GPL-3.0-or-later. See [LICENSE](LICENSE).

Protocol references include [HuaweiPods](https://github.com/Nshpiter/HuaweiPods), [LibreBuds](https://github.com/librebuds/librebuds), and [OpenFreebuds](https://github.com/melianmiko/OpenFreebuds).
