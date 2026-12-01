"""Monitor paired Huawei earbuds and expose their controls on the session bus."""

from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys
import time

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

from beacon import UUID as BEACON_UUID, decode as decode_beacon
from freebuds import MODELS, model_key, open_link, request

NAME = "org.kobo.FreeBuds"
PATH = "/org/kobo/FreeBuds"
DEVICE = "org.bluez.Device1"
ADAPTER = "org.bluez.Adapter1"
PARTS = {"left": "Left earbud", "right": "Right earbud", "case": "Case"}
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "kobo-freebuds"
MPRIS = "org.mpris.MediaPlayer2.Player"


class FreeBuds(dbus.service.Object):
    def __init__(self, session, system):
        self.session = session
        self.system = system
        self.bluez = dbus.Interface(system.get_object("org.bluez", "/", introspect=False),
                                    "org.freedesktop.DBus.ObjectManager")
        self.worker = ThreadPoolExecutor(max_workers=1)
        self.pending = set()
        self.devices = {}
        self.snapshots = {}
        self.nearby = {}
        self.scanners = set()
        self.last_reconnect = {}
        try:
            saved = json.loads((STATE_DIR / "preferences.json").read_text())
        except (OSError, ValueError):
            saved = {}
        self.preferences = {name: isinstance(saved, dict) and saved.get(name) is True
                            for name in ("reconnect", "media")}
        self.over_ear = {}
        self.paused = {}
        self.event_task = None
        self.event_timer = None
        self.stream = None  # Accessed only by the RFCOMM worker.
        self.next_stream_attempt = 0
        self.last_poll = {}
        self.low = {}
        self.muted_disconnects = set()
        self.notice = None
        self.last_broadcast = None
        super().__init__(dbus.service.BusName(NAME, bus=session, do_not_queue=True), PATH)
        system.add_signal_receiver(self.interfaces_added, bus_name="org.bluez",
                                   dbus_interface="org.freedesktop.DBus.ObjectManager",
                                   signal_name="InterfacesAdded")
        system.add_signal_receiver(self.interfaces_removed, bus_name="org.bluez",
                                   dbus_interface="org.freedesktop.DBus.ObjectManager",
                                   signal_name="InterfacesRemoved")
        system.add_signal_receiver(self.device_changed, bus_name="org.bluez",
                                   dbus_interface="org.freedesktop.DBus.Properties",
                                   signal_name="PropertiesChanged", path_keyword="path")
        system.add_signal_receiver(self.bluez_changed, bus_name="org.freedesktop.DBus",
                                   dbus_interface="org.freedesktop.DBus",
                                   signal_name="NameOwnerChanged", arg0="org.bluez")
        GLib.timeout_add_seconds(30, self.update_devices)
        GLib.timeout_add_seconds(12, self.poll)
        GLib.timeout_add_seconds(5, self.expire_nearby)
        if self.preferences["media"]:
            self.event_timer = GLib.timeout_add(300, self.poll_events)
        self.update_devices()

    def interfaces_added(self, _path, interfaces):
        if ADAPTER in interfaces or interfaces.get(DEVICE, {}).get("Paired"):
            self.update_devices()

    def interfaces_removed(self, path, interfaces):
        if ADAPTER in interfaces or any(info["path"] == path for info in self.devices.values()):
            self.update_devices()

    def bluez_changed(self, _name, _previous, current):
        self.scanners.clear()
        if current:
            self.update_devices()

    def device_changed(self, interface, changed, invalidated, path=None):
        if interface == DEVICE:
            relevant = {"Connected", "Paired", "Name"}
            if relevant.intersection(changed) or relevant.intersection(invalidated):
                self.update_devices()
            if "ServiceData" in changed:
                self.advertisement(str(path), changed["ServiceData"])
        if interface == ADAPTER and "Powered" in changed:
            self.scanners.discard(str(path))
            self.update_devices()

    def update_devices(self, *_signal):
        try:
            objects = self.bluez.GetManagedObjects(timeout=1)
        except dbus.DBusException:
            return True

        discovered = {}
        for path, interfaces in objects.items():
            device = interfaces.get(DEVICE, {})
            name = str(device.get("Name", ""))
            model = model_key(name)
            if model not in MODELS or not device.get("Paired"):
                continue
            address = str(device["Address"])
            discovered[address] = {"name": name, "model": model, "path": str(path),
                                   "adapter": str(device["Adapter"]), "connected": bool(device.get("Connected"))}

        for address, old in self.devices.items():
            if not old["connected"] or discovered.get(address, {}).get("connected"):
                continue
            if address not in self.muted_disconnects:
                self.notify(old["name"], "Bluetooth connection lost.")
            self.muted_disconnects.discard(address)
            self.last_poll.pop(address, None)
            self.low.pop(address, None)
            self.over_ear.pop(address, None)
            self.paused.pop(address, None)

        self.devices = discovered
        self.nearby = {addr: reading for addr, reading in self.nearby.items()
                       if addr in discovered and not discovered[addr]["connected"]}
        powered = {str(path) for path, interfaces in objects.items() if interfaces.get(ADAPTER, {}).get("Powered")}
        self.update_scans(powered)
        self.snapshots = {address: state for address, state in self.snapshots.items() if address in discovered}
        self.poll()
        self.publish()
        return True

    def update_scans(self, powered):
        # Own one filtered discovery session per relevant adapter. Other BlueZ clients retain theirs.
        wanted = {info["adapter"] for info in self.devices.values()
                  if info["model"] == "freebuds7i" and not info["connected"]} & powered
        for path in self.scanners - wanted:
            adapter = dbus.Interface(self.system.get_object("org.bluez", path, introspect=False), ADAPTER)
            try:
                adapter.StopDiscovery(timeout=1)
            except dbus.DBusException:
                pass
            self.scanners.discard(path)
        for path in wanted - self.scanners:
            adapter = dbus.Interface(self.system.get_object("org.bluez", path, introspect=False), ADAPTER)
            filter_values = {"Transport": "le", "DuplicateData": dbus.Boolean(True)}
            paired = [address for address, info in self.devices.items()
                      if info["adapter"] == path and info["model"] == "freebuds7i"]
            if len(paired) == 1:
                filter_values["Pattern"] = paired[0]
            try:
                adapter.SetDiscoveryFilter(dbus.Dictionary(filter_values, signature="sv"), timeout=1)
                adapter.StartDiscovery(timeout=1)
            except dbus.DBusException:
                continue
            self.scanners.add(path)

    def advertisement(self, path, data):
        if BEACON_UUID not in data:
            return
        for address, info in self.devices.items():
            if info["path"] == path and info["model"] == "freebuds7i" and not info["connected"]:
                break
        else:
            return
        reading = decode_beacon(bytes(data[BEACON_UUID]))
        if reading is None:
            return
        previous = self.nearby.get(address, {})
        now = time.monotonic()
        self.nearby[address] = {**reading, "seen": now}
        if (self.preferences["reconnect"] and previous.get("lid") == "open" and reading["lid"] == "budsOut"
                and now - previous["seen"] <= 25 and now - self.last_reconnect.get(address, now - 60) >= 30):
            self.last_reconnect[address] = now
            device = self.system.get_object("org.bluez", path, introspect=False)
            device.Connect(dbus_interface=DEVICE, timeout=10,
                           reply_handler=lambda: None, error_handler=lambda error: None)
        self.publish()

    def expire_nearby(self):
        cutoff = time.monotonic() - 25
        self.nearby = {addr: reading for addr, reading in self.nearby.items() if reading["seen"] > cutoff}
        self.publish()
        return True

    def poll(self):
        for address, info in self.devices.items():
            if info["connected"] and time.monotonic() - self.last_poll.get(address, -60) >= 11:
                self.start(address, "status")
        return True

    def poll_events(self):
        if self.event_task and not self.event_task.done():
            return True
        address = None
        if self.preferences["media"]:
            address = next((addr for addr, info in self.devices.items()
                            if info["connected"] and info["model"] == "freebuds7i"
                            and self.snapshots.get(addr, {}).get("settings", {}).get("wear") == 1), None)
        if address or self.event_task is not None:
            self.event_task = self.worker.submit(self.read_events, address)
            if address is None:
                self.event_task = None
        return True

    def read_events(self, address):
        if self.stream is not None and self.stream[0] != address:
            self.close_stream()
        if address is None or (self.stream is None and time.monotonic() < self.next_stream_attempt):
            return
        try:
            if self.stream is None:
                manager = open_link(address, "freebuds7i", lambda worn: GLib.idle_add(self.wear_changed, address, worn))
                self.stream = address, manager, manager.__enter__()
            self.stream[2].drain()
        except (OSError, ValueError):
            self.close_stream()
            self.next_stream_attempt = time.monotonic() + 3

    def close_stream(self):
        if self.stream is not None:
            self.stream[1].__exit__(None, None, None)
            self.stream = None

    def wear_changed(self, address, worn):
        if not self.preferences["media"] or not self.devices.get(address, {}).get("connected"):
            return False
        previous = self.over_ear.get(address)
        self.over_ear[address] = worn
        if previous is None or worn == previous:
            return False

        paused_at, players = self.paused.pop(address, (0, []))
        try:
            output = subprocess.check_output(["pactl", "get-default-sink"], text=True, timeout=1).strip().upper()
        except (OSError, subprocess.SubprocessError):
            return False
        if not output.startswith("BLUEZ_OUTPUT." + address.replace(":", "_") + "."):
            return False

        if worn and time.monotonic() - paused_at < 180:
            for player in players:
                self.playback(player, "Paused", "Play")
        if not worn:
            players = []
            for name in self.session.list_names():
                if not name.startswith("org.mpris.MediaPlayer2."):
                    continue
                try:
                    owner = self.session.get_name_owner(name)
                    if owner not in players and self.playback(owner, "Playing", "Pause"):
                        players.append(owner)
                except dbus.DBusException:
                    continue
            self.paused[address] = time.monotonic(), players
        return False

    def playback(self, owner, expected, action):
        player = self.session.get_object(owner, "/org/mpris/MediaPlayer2", introspect=False)
        try:
            status = player.Get(MPRIS, "PlaybackStatus", dbus_interface="org.freedesktop.DBus.Properties", timeout=0.4)
            if status == expected:
                player.get_dbus_method(action, dbus_interface=MPRIS)(timeout=0.4)
                return True
        except dbus.DBusException:
            pass
        return False

    def snapshot(self):
        return {
            address: {
                "name": info["name"], "model": info["model"], "connected": info["connected"],
                "reading": self.snapshots.get(address), "busy": address in self.pending,
                "nearby": self.nearby.get(address, {}).get("batteries", {}) if not info["connected"] else {},
                "preferences": self.preferences,
            }
            for address, info in self.devices.items()
        }

    def publish(self):
        snapshot = json.dumps(self.snapshot(), sort_keys=True)
        if snapshot != self.last_broadcast:
            self.last_broadcast = snapshot
            self.Changed(snapshot)

    def notify(self, title, body):
        try:
            if self.notice is None:
                self.notice = dbus.Interface(
                    self.session.get_object("org.freedesktop.Notifications", "/org/freedesktop/Notifications",
                                            introspect=False),
                    "org.freedesktop.Notifications",
                )
            self.notice.Notify("FreeBuds", dbus.UInt32(0), "audio-headphones", title, body,
                               dbus.Array([], signature="s"), dbus.Dictionary({}, signature="sv"),
                               5000, timeout=1)
        except dbus.DBusException:
            self.notice = None

    def start(self, address, action, finish=None, failure=None):
        if address in self.pending:
            return False
        self.pending.add(address)
        self.last_poll[address] = time.monotonic()
        future = self.worker.submit(self.control, address, self.devices[address]["model"], action)
        future.add_done_callback(
            lambda result: GLib.idle_add(self.complete, address, result, finish, failure)
        )
        self.publish()
        return True

    def control(self, address, model, action):
        if self.stream is None or self.stream[0] != address:
            return request(address, model, action)
        try:
            return request(address, model, action, self.stream[2])
        except (OSError, ValueError):
            self.close_stream()
            raise

    def complete(self, address, result, finish, failure):
        self.pending.discard(address)
        try:
            state = result.result()
            if not self.devices.get(address, {}).get("connected"):
                raise OSError("Earbuds disconnected")
        except (OSError, ValueError) as error:
            if failure:
                failure(dbus.DBusException(str(error), name=NAME + ".Unavailable"))
        else:
            self.snapshots[address] = {**state, "observedAt": int(time.time())}
            already_low = self.low.setdefault(address, set())
            new_low = []
            for part, battery in state["batteries"].items():
                if battery["charging"] or battery["percent"] > 10:
                    already_low.discard(part)
                elif part not in already_low:
                    already_low.add(part)
                    new_low.append(f"{PARTS[part]}: {battery['percent']}%")
            if new_low:
                self.notify(self.devices[address]["name"], "Low battery\n" + "\n".join(new_low))
            if finish:
                finish(json.dumps(self.snapshots[address]))
        self.publish()

    @dbus.service.method(NAME, out_signature="s")
    def Status(self):
        return json.dumps(self.snapshot())

    @dbus.service.method(NAME, in_signature="sb")
    def Preference(self, name, enabled):
        if name not in self.preferences:
            raise dbus.DBusException("Unknown preference", name=NAME + ".Unavailable")
        preferences = {**self.preferences, str(name): bool(enabled)}
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        temporary = STATE_DIR / "preferences.tmp"
        temporary.write_text(json.dumps(preferences))
        temporary.replace(STATE_DIR / "preferences.json")
        self.preferences = preferences
        if name == "media":
            self.over_ear.clear()
            self.paused.clear()
            if self.preferences["media"] and self.event_timer is None:
                self.event_timer = GLib.timeout_add(300, self.poll_events)
            if not self.preferences["media"] and self.event_timer is not None:
                GLib.source_remove(self.event_timer)
                self.event_timer = None
                self.event_task = None
                self.worker.submit(self.close_stream)
        self.publish()

    @dbus.service.method(NAME, in_signature="ss", out_signature="s", async_callbacks=("finish", "failure"))
    def Set(self, address, action, finish, failure):
        address, action = str(address), str(action)
        if not self.devices.get(address, {}).get("connected"):
            failure(dbus.DBusException("No supported earbuds connected", name=NAME + ".Unavailable"))
        elif not self.start(address, action, finish, failure):
            failure(dbus.DBusException("Earbud controls are busy", name=NAME + ".Busy"))

    @dbus.service.method(NAME, in_signature="s")
    def Disconnect(self, address):
        info = self.devices.get(address)
        if not info or not info["connected"]:
            return
        self.muted_disconnects.add(address)
        try:
            device = self.system.get_object("org.bluez", info["path"], introspect=False)
            device.Disconnect(dbus_interface=DEVICE, timeout=3)
        except dbus.DBusException:
            self.muted_disconnects.discard(address)
            raise

    @dbus.service.signal(NAME, signature="s")
    def Changed(self, snapshot):
        pass


def main():
    DBusGMainLoop(set_as_default=True)
    session = dbus.SessionBus()
    system = dbus.SystemBus()
    service = FreeBuds(session, system)
    GLib.MainLoop().run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
