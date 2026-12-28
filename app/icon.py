"""画像素小鸭子图标，生成 icon.iconset 和菜单栏用的 duck.png。只用标准库。"""
import struct, sys, zlib
from pathlib import Path

DUCK = """
......HHHHHH........
.....HTTTTTTHK......
....HHYYYYYYYYK.....
...KHYYLLYYYYYYK....
...KHYLLYYYYYYYK....
...KHYYYYYYEEYYK....
...HHHHYYYYEWYYKKK..
..HTTTTHYYYEEYOOOOK.
..HTRRTHYYYYPPOOOOOK
..HTTTTHYYYYPPRRRRK.
...HHHHYYYYYYYYKKK..
KK..KYYYYYYYYYK.....
KYKKYYYYYYYYYYYK....
KYYYYYYDDDDYYYYYK...
KYYYYYDYYYYDYYYYK...
.KYYYYYDYYYDYYYYK...
.KYYYYYYDDDYYYYYK...
..KDYYYYYYYYYYDK....
...KKDDDDDDDDKK.....
.....KKKKKKKK.......
""".strip("\n").splitlines()
COLOR = {"K": "5b3a1e", "Y": "ffd23f", "L": "fff0a3", "D": "f0ac1f", "O": "ff8c2e", "R": "e06a14",
         "E": "2b1b10", "W": "ffffff", "P": "ff9d9d", "H": "2f4a6d", "T": "ff6f61"}
rgba = lambda h: tuple(bytes.fromhex(h)) + (255,)


def png(path, rows):
    raw = b"".join(b"\0" + b"".join(bytes(p) for p in r) for r in rows)
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", len(rows[0]), len(rows), 8, 6, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def scale(rows, n):
    return [[p for p in r for _ in range(n)] for r in rows for _ in range(n)]


clear = (0, 0, 0, 0)
duck = [[rgba(COLOR[c]) if c in COLOR else clear for c in r.ljust(20, ".")] for r in DUCK]
# 32×32 的画布：天蓝底、水面，四角做成像素圆角
size, edge, cut = 32, 3, [4, 2, 1, 1]
icon = [[clear] * size for _ in range(size)]
for y in range(edge, size - edge):
    d = min(y - edge, size - edge - 1 - y)
    k = cut[d] if d < len(cut) else 0
    for x in range(edge + k, size - edge - k):
        water = y >= 23
        icon[y][x] = rgba("4aa8e0" if water else "bfe8ff")
        if y in (25, 27) and (x + y) % 7 < 3:
            icon[y][x] = rgba("8fd0f5")
for y, r in enumerate(duck):
    for x, p in enumerate(r):
        if p[3]:
            icon[y + 5][x + 6] = p

out = Path(sys.argv[1]); s = out / "icon.iconset"; s.mkdir(parents=True, exist_ok=True)
png(out / "icon-1024.png", scale(icon, 32))
png(out / "duck.png", scale(duck, 2))
