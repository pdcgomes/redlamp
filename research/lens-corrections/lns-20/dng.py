"""Compares Adobe's DNG of a Nikon Z raw with the maker note it keeps (LNS-20 research): the DNG's
OpcodeList3 (or 2) holds Adobe's reading of the same blocks.   python3 dng.py FILE"""
import struct, sys
import numpy as np
from nikon import Tiff, rational

data = open(sys.argv[1], "rb").read(); t = Tiff(data)
for e in t.directories():
    size = [t.ints(e[k])[0] if k in e else None for k in (0x100, 0x101)]
    print("IFD", size, "subtype", t.ints(e[254]) if 254 in e else None, "crop", [t.raw(e[k]).hex() for k in (0xC61F, 0xC620) if k in e], [hex(k) for k in e if k in (0xC740,0xC741,0xC74E,0xC7D5,0xC634,0x8769)])
    if 0xC61F in e: print("  active", t.ints(e[0xC68D]) if 0xC68D in e else None)
    for tag in (0xC740, 0xC741, 0xC74E):
        if tag not in e: continue
        b = t.raw(e[tag]); n, = struct.unpack_from(">I", b); at = 4
        for _ in range(n):
            i, v, f, s = struct.unpack_from(">4I", b, at); p = at + 16
            if i == 1:
                c, = struct.unpack_from(">I", b, p)
                for k in range(c): print("  %x warp plane %d" % (tag, k), struct.unpack_from(">6d", b, p + 4 + 48 * k))
                print("   centre", struct.unpack_from(">2d", b, p + 4 + 48 * c))
            elif i == 3: print("  %x vignette" % tag, struct.unpack_from(">7d", b, p))
            else: print("  %x opcode" % tag, i, "size", s)
            at = p + s
    if 0xC634 in e:
        b = t.raw(e[0xC634]); print("  private", b[:40], len(b))
        k = b.find(b"Nikon\0\x02")
        if k >= 0:
            m = Tiff(b[k + 10:]); es = m.entries(m.u32(4))
            print("  maker note tags", [hex(x) for x in es if x in (0x45, 0x53, 0x54, 0x55, 0x2a, 0x2b)])
            for x in (0x53, 0x54, 0x45, 0x2b):
                if x in es:
                    r = m.raw(es[x]); print("  ", hex(x), len(r), r[:6])
                    if x == 0x53: print("   dist", r[4], [rational(m, r, a) for a in (0x14, 0x1C, 0x24)], "sets", [[rational(m, r, a + q) for q in (0, 8, 16)] for a in (0x40, 0x6C)], "scale", rational(m, r, 0x98))
                    if x == 0x54: print("   centre", rational(m, r, 4), rational(m, r, 12))
                    if x == 0x45: print("   crop", m.ints(es[x]))
