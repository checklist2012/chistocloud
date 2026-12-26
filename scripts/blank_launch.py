#!/usr/bin/env python3
"""Generate solid black legacy iOS launch images without any external artwork."""
import struct
import zlib
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "app" / "launch"
SIZES = {
    "Default.png": (320, 480), "Default@2x.png": (640, 960),
    "Default-568h@2x.png": (640, 1136), "Default-667h@2x.png": (750, 1334),
    "Default-736h@3x.png": (1242, 2208), "Default-Landscape-736h@3x.png": (2208, 1242),
    "Default-Portrait.png": (768, 1024), "Default-Portrait@2x.png": (1536, 2048),
    "Default-Landscape.png": (1024, 768), "Default-Landscape@2x.png": (2048, 1536),
}

def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

OUT.mkdir(parents=True, exist_ok=True)
for name, (w, h) in SIZES.items():
    header = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
    png += chunk(b"IDAT", zlib.compress(bytes((w * 3 + 1) * h), 9))
    png += chunk(b"IEND", b"")
    (OUT / name).write_bytes(png)
