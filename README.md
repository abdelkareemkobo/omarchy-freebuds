# FreeBuds for Omarchy

A listening panel for Huawei earbuds in the Omarchy Quickshell bar. Check each bud and the case, change noise control and spatial audio, and control your current media player without opening another app.

- Now Playing shows the title and artist from MPRIS-compatible players, with play, pause, previous, and next when the player supports them.
- A microphone icon appears on the bar when an active PipeWire capture stream is linked to the FreeBuds mic. The panel also shows **FreeBuds mic in use**.
- With the background service, the panel shows individual battery readings, sends low-battery alerts, and exposes earbud settings available on the connected model.

![FreeBuds listening panel with Now Playing](preview.png)

## Install

Requires Omarchy Quattro with Quickshell, BlueZ, PipeWire, WirePlumber, and systemd. For the background service, install the Arch packages `python-dbus`, `python-gobject`, and `libpulse` if they are missing.

```sh
omarchy plugin add https://github.com/abdelkareemkobo/omarchy-freebuds --enable
```

Click the earbuds icon in the bar. Now Playing, microphone activity, and basic Bluetooth controls work with the plugin alone. To enable the Bluetooth settings, detailed battery readings, and automation, install the included user service once.

```sh
install -Dm644 ~/.config/omarchy/plugins/kobo.freebuds/systemd/kobo-freebuds.service \
  ~/.config/systemd/user/kobo-freebuds.service
systemctl --user daemon-reload
systemctl --user enable --now kobo-freebuds.service
```

The unit uses the standard Omarchy plugin path under `~/.config/omarchy/plugins`. If you moved your plugin directory, point its `ExecStart` at the installed `freebudsd.py` before enabling it. To update the widget, run `omarchy plugin update kobo.freebuds`. If the user service is installed, restart it after updating.

```sh
systemctl --user restart kobo-freebuds.service
```

## Compatibility

| Model | Controls |
| --- | --- |
| FreeBuds 7i | Individual battery, ANC, spatial audio with head tracking, head gestures, wear detection, and single-earbud ANC. Verified on hardware. |
| FreeBuds 5i, 6i, Pro 2, Pro 3, Pro 5 | Individual battery and model-specific ANC profiles. These profiles still need hardware validation. |
| Other FreeBuds, FreeClip, FreeArc, and FreeLace | Connection, audio output, and one battery reading when BlueZ provides it. |

Optional 7i automation includes MPRIS pause and resume on wear events and reconnect on a case-removal advertisement. The vendor settings and microphone activity were hardware-tested on the 7i. The full wear and case automation sequences also have simulated coverage. Linux continues to handle the mic through the normal Bluetooth audio profile. On the 7i this is mono hands-free audio while capture is active.

## What the service accesses

The service runs as your user. It uses the BlueZ system bus and RFCOMM to read battery and change settings on paired earbuds. It observes proximity advertisements for a paired disconnected 7i, stores two automation preferences under `${XDG_STATE_HOME:-~/.local/state}/kobo-freebuds`, and uses the session bus for notifications and optional MPRIS commands. The widget observes PipeWire link state for the mic indicator. It neither records audio nor downloads artwork.

Run the CLI from the installed plugin folder with `./freebudsctl.py status`, `./freebudsctl.py watch`, or `./freebudsctl.py set ADDRESS ACTION`. The session D-Bus interface is `org.kobo.FreeBuds` at `/org/kobo/FreeBuds`. The optional `waybar` command emits custom-module JSON. The optional `tray` command requires GTK 3 and Ayatana AppIndicator introspection bindings.

## Remove

If you installed the background service, stop and remove its unit first.

```sh
systemctl --user disable --now kobo-freebuds.service
rm ~/.config/systemd/user/kobo-freebuds.service
systemctl --user daemon-reload
```

Then remove the widget.

```sh
omarchy plugin remove kobo.freebuds
```

The service preferences are kept for a future reinstall. Remove `${XDG_STATE_HOME:-~/.local/state}/kobo-freebuds/preferences.json` to clear them.

## License and credits

GPL-3.0-or-later. See [LICENSE](LICENSE).

Protocol references include [HuaweiPods](https://github.com/Nshpiter/HuaweiPods), [LibreBuds](https://github.com/librebuds/librebuds), and [OpenFreebuds protocol documentation](https://mmk.pw/en/posts/freebuds-4i-proto/).
