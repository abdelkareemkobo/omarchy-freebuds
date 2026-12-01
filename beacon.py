"""Compact FreeBuds 7i proximity advertisements."""

UUID = "0000fdee-0000-1000-8000-00805f9b34fb"


def decode(data):
    # Compact FDEE service data, documented in LibreBuds FdeeBeacon.
    if len(data) < 13 or data[:2] != b"\x01\x02" or data[5:9] != b"\x00\x00\x01\x63":
        return None
    flags = int.from_bytes(data[2:4], "big")
    if flags & 0x1F != 0x1F or data[10] != 3 or data[12] != 0xAB:
        return None
    if flags & ~0x3FF or len(data) != 13 + (flags >> 5).bit_count():
        return None

    batteries = {}
    offset = 13
    for part, flag in (("case", 0x20), ("left", 0x40), ("right", 0x80)):
        if flags & flag:
            value = data[offset]
            offset += 1
            percent = value & 0x7F
            if value and percent <= 100:
                batteries[part] = {"percent": percent, "charging": bool(value & 0x80)}

    lid = None
    if flags & 0x300:
        lid = "open" if flags & 0x20 else "budsOut"
    return {"batteries": batteries, "lid": lid}
