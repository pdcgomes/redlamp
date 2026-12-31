"""Reads the lens corrections a Nikon Z NEF carries (LNS-20 research).

NEFInfo (tag 0xC7D5, in a SubIFD) is "Nikon\\0", four bytes, then a TIFF of its own whose offsets
count from its byte-order mark. Its entries are blocks: 0x05 distortion, 0x06 vignetting, 0x07
colour fringes, 0x08 the optical centre, 0x0B the crop the camera's JPEG shows. The layouts are the
ones ExifTool documents; the code is Redlamp's own.

    python3 nikon.py FILE...
"""

import struct
import sys


class Tiff:
    def __init__(self, data):
        self.data = data
        self.order = {b"II": "<", b"MM": ">"}[bytes(data[:2])]

    def u16(self, at):
        return struct.unpack_from(self.order + "H", self.data, at)[0]

    def u32(self, at):
        return struct.unpack_from(self.order + "I", self.data, at)[0]

    def entries(self, at):
        found = {}
        for index in range(self.u16(at)):
            e = at + 2 + index * 12
            kind, count = self.u16(e + 2), self.u32(e + 4)
            size = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, 13: 4}.get(kind, 1) * count
            found[self.u16(e)] = (kind, count, e + 8 if size <= 4 else self.u32(e + 8), size)
        return found

    def raw(self, entry):
        return self.data[entry[2]: entry[2] + entry[3]]

    def ints(self, entry):
        code = {3: "H", 4: "I", 13: "I"}[entry[0]]
        return list(struct.unpack_from(self.order + str(entry[1]) + code, self.data, entry[2]))

    def directories(self):
        pending, seen = [self.u32(4)], set()
        while pending:
            at = pending.pop(0)
            if at in seen or not 0 < at < len(self.data) - 2:
                continue
            seen.add(at)
            entries = self.entries(at)
            yield entries
            if 330 in entries:
                pending += self.ints(entries[330])
            pending.append(self.u32(at + 2 + self.u16(at) * 12))


def rational(tiff, block, at):
    if at + 8 > len(block):
        return None
    n, d = struct.unpack_from(tiff.order + "ii", block, at)
    return n / d if d else None


def info(data):
    outer = Tiff(data)
    for entries in outer.directories():
        if 0xC7D5 in entries:
            whole = outer.raw(entries[0xC7D5])
            assert whole[:6] == b"Nikon\0", whole[:16]
            inner = Tiff(whole[10:])
            return inner, {tag: inner.raw(e) for tag, e in inner.entries(inner.u32(4)).items()}
    return None, {}


def corrections(data):
    t, blocks = info(data)
    if not blocks:
        return None
    out = {"blocks": {hex(k): len(v) for k, v in blocks.items()}}
    r = lambda b, at: rational(t, blocks[b], at)
    if 5 in blocks:
        out["switch"] = blocks[5][4]
        out["distortion"] = [r(5, a) for a in (0x14, 0x1C, 0x24)]
        out["scale"] = r(5, 0x40)
    if 6 in blocks:
        out["vignetting"] = [r(6, a) for a in (0x14, 0x24, 0x34, 0x44)]
        out["strength"] = r(6, 0x60)
    if 7 in blocks:
        out["red"] = [r(7, a) for a in (0x14, 0x1C, 0x2C)]
        out["blue"] = [r(7, a) for a in (0x38, 0x40, 0x50)]
    if 8 in blocks:
        out["centre"] = [r(8, a) for a in (4, 12)]
    if 0xB in blocks:
        out["crop"] = list(struct.unpack_from(t.order + "4H", blocks[0xB], 4))
    return out


if __name__ == "__main__":
    for path in sys.argv[1:]:
        data = open(path, "rb").read()
        print(path)
        for key, value in (corrections(data) or {"none": True}).items():
            print("  %-11s %s" % (key, value))
        names = {}
        for e in Tiff(data).directories():
            for tag, name in ((0x110, "model"), (0x100, "width"), (0x101, "height"), (0x112, "orientation")):
                if tag in e:
                    names.setdefault(name, []).append(Tiff(data).raw(e[tag])[:24].strip(b"\0 ") if tag == 0x110 else Tiff(data).ints(e[tag])[0])
        print("  ", names)
