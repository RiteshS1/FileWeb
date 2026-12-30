#!/usr/bin/env python3
"""Fills a new folder with fake files to practise on:  make-practice.py <new folder>"""
import colorsys, os, struct, sys, time, zlib


def png(w, h, rgb):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    bar = bytes((235, 235, 235)) * w
    body = bytes(rgb) * w
    raw = b"".join(b"\0" + (bar if y < h // 6 else body) for y in range(h))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def colour(i):
    return [int(c * 255) for c in colorsys.hsv_to_rgb((i * 0.137) % 1, 0.55, 0.8)]


def write(home, path, data=b"practice\n", days_old=0):
    full = os.path.join(home, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "xb") as f:
        f.write(data)
    when = time.time() - days_old * 86400
    os.utime(full, (when, when))


home = sys.argv[1]
os.makedirs(home)  # fails if it exists, so real files are never touched
for name in ("Desktop/Projects", "Desktop/Screenshots", "Downloads", "Documents"):
    os.makedirs(os.path.join(home, name))
for i in range(40):
    write(home, f"Desktop/Screenshot practice {i + 1:03}.png", png(96, 64, colour(i)), days_old=i)
for i, name in enumerate(("acme-logo.png", "Logo final.png", "club logo v2.png", "holiday.png")):
    write(home, f"Desktop/Screenshots/{name}", png(96, 64, colour(i + 5)))
for i, name in enumerate(("Resume Sept.pdf", "Resume Oct.pdf", "Resume latest.pdf", "invoice march.pdf",
                          "invoice april.pdf")):
    write(home, f"Downloads/{name}", days_old=i * 40)
write(home, "Downloads/Some App.dmg", b"0" * 3_000_000, days_old=200)
write(home, "Downloads/college notes.zip", b"0" * 200_000, days_old=2)
write(home, "Desktop/notes.txt")
print(f"Practice home ready: {home}")
