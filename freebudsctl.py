#!/usr/bin/python3 -B
"""Read and control FreeBuds through the desktop service."""

import argparse
import html
import json
import sys

import dbus
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib


NAME = "org.kobo.FreeBuds"
PATH = "/org/kobo/FreeBuds"


def waybar_status(devices):
    device = next((device for device in devices.values() if device["connected"]), None)
    device = device or next((device for device in devices.values() if device["nearby"]), None)
    if not device:
        return {"text": "", "tooltip": "", "class": "disconnected"}
    reading = device["reading"] or {}
    parts = reading.get("batteries", {}) if device["connected"] else device["nearby"]
    labels = [html.escape(device["name"])]
    labels.extend(f"{part.title()} {battery['percent']}%" for part, battery in parts.items())
    lowest = min((battery["percent"] for battery in parts.values()), default=None)
    return {
        "text": "󱡏" if lowest is None else f"󱡏 {lowest}%",
        "tooltip": "\n".join(labels),
        "class": "nearby" if not device["connected"] else "connected",
        **({"percentage": lowest} if lowest is not None else {}),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("status")
    commands.add_parser("waybar")
    commands.add_parser("tray")
    commands.add_parser("watch").add_argument("--include-busy", action="store_true")
    preference = commands.add_parser("preference")
    preference.add_argument("name", choices=("reconnect", "media"))
    preference.add_argument("state", choices=("on", "off"))
    for name in ("set", "disconnect"):
        command = commands.add_parser(name)
        command.add_argument("address")
        if name == "set":
            command.add_argument("action")
    args = parser.parse_args()
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    api = dbus.Interface(bus.get_object(NAME, PATH, introspect=False), NAME)
    try:
        if args.command == "set":
            print(api.Set(args.address, args.action, timeout=12))
        elif args.command == "disconnect":
            api.Disconnect(args.address, timeout=5)
        elif args.command == "status":
            print(api.Status(timeout=2))
        elif args.command == "waybar":
            print(json.dumps(waybar_status(json.loads(api.Status(timeout=2)))))
        elif args.command == "tray":
            from tray import run
            run(bus, api, NAME, PATH)
        elif args.command == "preference":
            api.Preference(args.name, dbus.Boolean(args.state == "on"), timeout=3)
        else:
            previous = None

            def report(snapshot):
                nonlocal previous
                devices = json.loads(snapshot)
                for state in devices.values():
                    if not args.include_busy:
                        state.pop("busy", None)
                    if state["reading"]:
                        state["reading"].pop("observedAt", None)
                if devices != previous:
                    print(snapshot, flush=True)
                    previous = devices

            bus.add_signal_receiver(report, signal_name="Changed", dbus_interface=NAME, path=PATH, bus_name=NAME)
            report(api.Status(timeout=2))
            GLib.MainLoop().run()
    except dbus.DBusException as error:
        print(error.get_dbus_message(), file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
