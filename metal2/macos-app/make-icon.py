#!/usr/bin/env python3
"""Genera AppIcon.icns nativo (estilo macOS squircle + ThinkPad TrackPoint + onda HDMI)
usando únicamente librería estándar de Python + sips + iconutil de macOS."""

import math
import os
import struct
import subprocess
import sys
import tempfile
import zlib


def write_png(path, w, h, rgba_bytes):
    def chunk(tag, data):
        return struct.pack("!I", len(data)) + tag + data + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw.extend(rgba_bytes[y * stride : (y + 1) * stride])

    ihdr = struct.pack("!IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def clamp(v):
    return 0 if v < 0 else (255 if v > 255 else int(v))


def render_icon(size=512):
    buf = bytearray(size * size * 4)
    cx = cy = size / 2.0
    margin = size * 0.08
    half = size / 2.0 - margin
    r_corner = half * 0.44

    for y in range(size):
        ny = (y - cy) / half
        for x in range(size):
            nx = (x - cx) / half
            # Rounded rectangle SDF (squircle-like macOS icon)
            ax = abs(x - cx) - (half - r_corner)
            ay = abs(y - cy) - (half - r_corner)
            dx = max(ax, 0.0)
            dy = max(ay, 0.0)
            dist = math.hypot(dx, dy) + min(max(ax, ay), 0.0) - r_corner
            if dist > 1.5:
                continue
            alpha = 1.0 if dist < -1.0 else max(0.0, min(1.0, (1.0 - dist) / 2.5))

            # Fondo azul marino -> grafito elegante
            t = (y / float(size))
            r = 22 + t * 14
            g = 34 + t * 18
            b = 58 + t * 24

            # Borde sutil brillante superior
            if dist > -size * 0.015:
                r += 35
                g += 55
                b += 85

            # Silueta estilizada de pantalla ThinkPad (arriba centro)
            if -0.62 <= nx <= 0.62 and -0.52 <= ny <= 0.14:
                # Marco negro de pantalla
                r, g, b = 18, 22, 30
                if -0.55 <= nx <= 0.55 and -0.45 <= ny <= 0.07:
                    # Pantalla encendida degradado cian-azul macOS
                    st = (nx + 0.55) / 1.10
                    sv = (ny + 0.45) / 0.52
                    r = 14 + st * 28
                    g = 115 + (1.0 - sv) * 65
                    b = 205 + st * 40
                    # Ondas de audio HDMI dentro de la pantalla
                    wave_y = -0.19 + 0.10 * math.sin(nx * 14.0) * math.exp(-nx * nx * 4.5)
                    if abs(ny - wave_y) < 0.028:
                        r, g, b = 120, 255, 195

            # Base del teclado ThinkPad (abajo)
            if -0.68 <= nx <= 0.68 and 0.18 <= ny <= 0.48:
                r, g, b = 34, 40, 50
                if abs(ny - 0.195) < 0.015:
                    r, g, b = 75, 88, 105

            # Punto rojo clásico ThinkPad TrackPoint en el centro del teclado
            tp_dist = math.hypot(nx, ny - 0.33)
            if tp_dist < 0.095:
                shade = 1.0 - (tp_dist / 0.095) * 0.35
                r = 230 * shade
                g = 32 * shade
                b = 45 * shade

            idx = (y * size + x) * 4
            buf[idx] = clamp(r)
            buf[idx + 1] = clamp(g)
            buf[idx + 2] = clamp(b)
            buf[idx + 3] = clamp(alpha * 255)

    return bytes(buf)


def main():
    if len(sys.argv) < 2:
        print("Uso: make-icon.py <salida.icns>")
        sys.exit(1)
    out_icns = os.path.abspath(sys.argv[1])
    with tempfile.TemporaryDirectory() as tmp:
        base_png = os.path.join(tmp, "base512.png")
        write_png(base_png, 512, 512, render_icon(512))

        # Formato oficial Apple ICNS con PNG embebidos (ic07=128, ic08=256, ic09=512, ic10=1024)
        chunks = bytearray()
        for tag, px in [(b"ic07", 128), (b"ic08", 256), (b"ic09", 512), (b"ic10", 1024)]:
            dst = os.path.join(tmp, f"icon_{px}.png")
            subprocess.run(["sips", "-s", "format", "png", "-z", str(px), str(px), base_png, "--out", dst], check=True, stdout=subprocess.DEVNULL)
            with open(dst, "rb") as f:
                data = f.read()
            chunks.extend(tag)
            chunks.extend(struct.pack("!I", len(data) + 8))
            chunks.extend(data)

        with open(out_icns, "wb") as f:
            f.write(b"icns")
            f.write(struct.pack("!I", len(chunks) + 8))
            f.write(chunks)
    print(f"Icono generado: {out_icns}")


if __name__ == "__main__":
    main()
