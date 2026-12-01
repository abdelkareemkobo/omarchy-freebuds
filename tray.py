"""Optional StatusNotifier tray menu for KDE, GNOME with AppIndicator, and Waybar."""

import json

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("AyatanaAppIndicator3", "0.1")
from gi.repository import AyatanaAppIndicator3, Gtk


def run(bus, api, name, path):
    indicator = AyatanaAppIndicator3.Indicator.new(
        "kobo-freebuds", "audio-headphones-symbolic", AyatanaAppIndicator3.IndicatorCategory.HARDWARE
    )
    previous = None

    def update(snapshot):
        nonlocal previous
        devices = json.loads(snapshot)
        selected = next(((addr, info) for addr, info in devices.items() if info["connected"]), None)
        selected = selected or next(((addr, info) for addr, info in devices.items() if info["nearby"]), None)
        if not selected:
            indicator.set_status(AyatanaAppIndicator3.IndicatorStatus.PASSIVE)
            previous = None
            return

        address, info = selected
        reading = dict(info["reading"] or {})
        reading.pop("observedAt", None)
        fingerprint = address, info["connected"], info["nearby"], reading
        if previous == fingerprint:
            return
        previous = fingerprint
        menu = Gtk.Menu()
        batteries = reading.get("batteries", {}) if info["connected"] else info["nearby"]

        def failed(_error):
            nonlocal previous
            previous = None
            update(api.Status(timeout=2))

        def item(label, action=None, selected=False):
            row = Gtk.MenuItem(label=label) if action is None else Gtk.CheckMenuItem(label=label)
            if action is None:
                row.set_sensitive(False)
            else:
                row.set_draw_as_radio(True)
                row.set_active(selected)
                row.connect("activate", lambda _: api.Set(
                    address, action, timeout=12, reply_handler=lambda response: None,
                    error_handler=failed
                ))
            menu.append(row)

        item(info["name"] if info["connected"] else info["name"] + " · Nearby")
        for part, battery in batteries.items():
            item(f"{part.title()} {battery['percent']}%" + (" · Charging" if battery["charging"] else ""))
        if info["connected"] and "mode" in reading:
            menu.append(Gtk.SeparatorMenuItem())
            for index, (label, action) in enumerate((("Off", "off"), ("Noise cancellation", "anc"),
                                                     ("Awareness", "awareness"))):
                item(label, action, reading["mode"] == index)
            if reading["mode"] == 1:
                for action, level in reading.get("levels", {}).items():
                    item(action.title(), action, reading["level"] == level)
            spatial = reading.get("settings", {}).get("spatial")
            if spatial is not None:
                menu.append(Gtk.SeparatorMenuItem())
                for index, label in enumerate(("Spatial audio off", "Head tracked", "Fixed spatial audio")):
                    item(label, f"spatial:{index}", spatial == index)
        menu.show_all()
        indicator.set_menu(menu)
        lowest = min((battery["percent"] for battery in batteries.values()), default=None)
        indicator.set_label("" if lowest is None else f"{lowest}%", "100%")
        indicator.set_status(AyatanaAppIndicator3.IndicatorStatus.ACTIVE)

    bus.add_signal_receiver(update, signal_name="Changed", dbus_interface=name, path=path, bus_name=name)
    update(api.Status(timeout=2))
    Gtk.main()
