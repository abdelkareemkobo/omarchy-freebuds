"""Huawei FreeBuds control over Bluetooth RFCOMM."""

import argparse
import binascii
from contextlib import contextmanager
import json
import re
from select import select
import socket
import sys
import time


# Huawei packet format: https://mmk.pw/en/posts/freebuds-4i-proto/
BATTERY = bytes.fromhex("0108")
EVENT_DRAIN_MAX_READS = 8
EVENT_DRAIN_TIMEOUT = 0.05
READ_MODE = bytes.fromhex("2b2a")
WRITE_MODE = bytes.fromhex("2b04")
MODES = {"off": (0, 0), "anc": (1, 255), "awareness": (2, 255)}
# Per-model mappings and 7i feature selectors: https://github.com/Nshpiter/HuaweiPods
LEVELS_7I = {"cozy": 0, "dynamic": 1, "general": 2, "ultra": 3}
LEVELS_6I = {"cozy": 1, "dynamic": 3, "general": 0, "ultra": 2}
MODELS = {
    "freebuds7i": (1, LEVELS_7I, 255),
    "freebuds5i": (16, LEVELS_6I, 255),
    "freebuds6i": (1, LEVELS_6I, 2),
    "freebudspro2": (1, LEVELS_6I, 2),
    "freebudspro3": (1, LEVELS_7I, 255),
    "freebudspro5": (1, LEVELS_6I, 2),
}
FEATURE = bytes.fromhex("2bb4")
SETTINGS = {
    "spatial": (FEATURE, bytes.fromhex("01011802000300"), 2, FEATURE, bytes.fromhex("0101180201"), (0, 1, 2)),
    "headMotion": (FEATURE, bytes.fromhex("01010b"), 2, FEATURE, bytes.fromhex("01010b0201"), (0, 1)),
    "wear": (bytes.fromhex("2b11"), b"\x01\x00", 1, bytes.fromhex("2b10"), b"\x01\x01", (0, 1)),
    "singleAnc": (FEATURE, bytes.fromhex("0101050200"), 2, FEATURE, bytes.fromhex("0101050201"), (0, 1)),
}


def model_key(name):
    return re.sub(r"\s+", "", name.lower()).removeprefix("huawei")


def checksum(data):
    return binascii.crc_hqx(data, 0).to_bytes(2, "big")


def frame(command, fields):
    payload = b"\x00" + command + fields
    message = b"\x5a" + len(payload).to_bytes(2, "big") + payload
    return message + checksum(message)


class ControlLink:
    def __init__(self, connection, wear_event=None):
        self.connection = connection
        self.buffer = bytearray()
        self.wear_event = wear_event

    def packets(self):
        while len(self.buffer) >= 3:
            size = int.from_bytes(self.buffer[1:3], "big")
            if self.buffer[0] != 0x5A or not 3 <= size <= 1024:
                del self.buffer[0]
                continue
            if len(self.buffer) < size + 5:
                break
            packet = bytes(self.buffer[:size + 5])
            if packet[-2:] != checksum(packet[:-2]):
                del self.buffer[0]
                continue
            del self.buffer[:size + 5]
            if packet[3] != 0:
                continue
            command = packet[4:6]
            payload = packet[6:-2]
            if command == b"\x2b\x25" and self.wear_event is not None:
                values = decode_fields(payload)
                pair = values.get(1), values.get(2)
                if all(value in (b"\x00", b"\x01") for value in pair):
                    self.wear_event(pair == (b"\x01", b"\x01"))
            yield command, payload

    def receive(self, timeout):
        self.connection.settimeout(timeout)
        data = self.connection.recv(1024)
        if not data:
            raise OSError("Earbuds closed the control connection")
        self.buffer.extend(data)

    def drain(self):
        """Process one bounded batch so the shared worker can run controls."""
        deadline = time.monotonic() + EVENT_DRAIN_TIMEOUT
        for reads in range(EVENT_DRAIN_MAX_READS + 1):
            for _ in self.packets():
                pass
            if reads == EVENT_DRAIN_MAX_READS or not select([self.connection], [], [], 0)[0]:
                return
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return
            try:
                self.receive(remaining)
            except TimeoutError:
                return

    def request(self, command, fields, *, timeout=2):
        self.connection.settimeout(timeout)
        self.connection.sendall(frame(command, fields))
        deadline = time.monotonic() + timeout
        while (remaining := deadline - time.monotonic()) > 0:
            for packet_command, payload in self.packets():
                if packet_command == command:
                    response = decode_fields(payload)
                    if command != FEATURE or response.get(1) == fields[2:3]:
                        return response
            self.receive(remaining)
        raise TimeoutError(f"No response for {command.hex()}")


def decode_fields(data):
    fields = {}
    while len(data) >= 2:
        key, size = data[:2]
        if len(data) < size + 2:
            raise ValueError("Truncated Huawei response")
        fields[key] = data[2:2 + size]
        data = data[2 + size:]
    if data:
        raise ValueError("Truncated Huawei field")
    return fields


def read_mode(link):
    state = link.request(READ_MODE, b"\x01\x00").get(1, b"")
    if len(state) != 2 or state[1] not in (0, 1, 2):
        raise ValueError("Unknown noise-control state")
    return {"mode": state[1], "level": state[0]}


def read_battery(link):
    response = link.request(BATTERY, b"\x01\x00\x02\x00\x03\x00")
    charging = response.get(3, b"")
    return {
        part: {"percent": level, "charging": i < len(charging) and bool(charging[i])}
        for i, (part, level) in enumerate(zip(("left", "right", "case"), response.get(2, b"")))
        if level <= 100
    }


def read_setting(link, key):
    command, query, field, _, _, allowed = SETTINGS[key]
    try:
        result = link.request(command, query, timeout=0.65).get(field, b"")
    except TimeoutError:
        return None
    return result[0] if len(result) == 1 and result[0] in allowed else None


@contextmanager
def open_link(address, model, wear_event=None):
    with socket.socket(socket.AF_BLUETOOTH, socket.SOCK_STREAM, socket.BTPROTO_RFCOMM) as connection:
        connection.settimeout(2)
        connection.connect((address, MODELS[model][0]))
        yield ControlLink(connection, wear_event)


def request(address, model, action="status", link=None):
    if link is None:
        with open_link(address, model) as connection:
            return request(address, model, action, connection)
    _, levels, awareness = MODELS[model]
    settings_write = None
    mode_write = None
    if action in MODES or action in levels:
        mode, level = MODES[action] if action in MODES else (1, levels[action])
        if action == "awareness":
            level = awareness
        link.request(WRITE_MODE, bytes((1, 2, mode, level)))
        mode_write = mode, level
    elif action != "status":
        key, separator, raw = action.partition(":")
        if model != "freebuds7i" or key not in SETTINGS or not separator or raw not in ("0", "1", "2"):
            raise ValueError("Unknown control for this model")
        _, _, _, command, fields, allowed = SETTINGS[key]
        value = int(raw)
        if value not in allowed or read_setting(link, key) is None:
            raise ValueError("This setting is unavailable")
        try:
            link.request(command, fields + bytes((value,)), timeout=0.65)
        except TimeoutError:
            pass  # The subsequent read is authoritative even if the write has no reply.
        settings_write = key, value
    state = read_mode(link)
    try:
        batteries = read_battery(link)
    except (TimeoutError, ValueError):
        batteries = {}
    settings = {key: read_setting(link, key) for key in SETTINGS} if model == "freebuds7i" else {}
    confirmed = True
    if mode_write:
        mode, level = mode_write
        confirmed = state["mode"] == mode and (action not in levels or state["level"] == level)
    if settings_write:
        key, value = settings_write
        confirmed = settings[key] == value
    return {**state, "batteries": batteries, "settings": settings, "levels": levels, "confirmed": confirmed}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("address")
    parser.add_argument("action")
    parser.add_argument("--model", choices=MODELS, default="freebuds7i")
    args = parser.parse_args()
    if not re.fullmatch(r"(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}", args.address):
        parser.error("Expected a Bluetooth address")
    try:
        print(json.dumps(request(args.address, args.model, args.action)))
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
