#!/usr/bin/env python3
"""Generate a clean 1024x1024 iOS AppIcon PNG using macOS CoreGraphics / AppKit or pure zlib."""
import math
import os
import struct
import zlib


def write_png(path: str, width: int, height: int, rgba_bytes: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw.extend(rgba_bytes[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    compressed = zlib.compress(bytes(raw), level=6)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png)


def clamp(v: float, lo: float = 0.0, hi: float = 255.0) -> int:
    return int(max(lo, min(hi, round(v))))


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def generate_icon(size: int = 1024, rounded: bool = False) -> bytes:
    """Layered camera aperture + concentric Live Photo ring on dark graphite surface."""
    buf = bytearray(size * size * 4)
    cx = cy = size * 0.5
    inv_size = 1.0 / size
    half = size * 0.5
    aa_width = 1.5 / half
    rim_outer = 1.0 - 1.0 / half
    rim_inner = 1.0 - 3.5 / half
    p = 4.6

    for y in range(size):
        dy = y - cy
        row_offset = y * size * 4
        for x in range(size):
            dx = x - cx
            dist = math.hypot(dx, dy)
            ny = y * inv_size

            # Dark anodized graphite metallic backdrop (no purple gradient)
            r = 24.0 + (1.0 - ny) * 14.0
            g = 25.0 + (1.0 - ny) * 14.0
            b = 27.0 + (1.0 - ny) * 14.0

            # Outer subtle machined metal ring
            outer_ring = math.exp(-((dist - size * 0.355) ** 2) / (2.0 * (size * 0.012) ** 2))
            r += outer_ring * 38.0
            g += outer_ring * 39.0
            b += outer_ring * 42.0

            # Live Photo segmented dashed outer halo (amber shutter accent #E87D2F)
            halo_band = math.exp(-((dist - size * 0.295) ** 2) / (2.0 * (size * 0.016) ** 2))
            if halo_band > 0.01:
                angle = math.atan2(dy, dx)
                dash = 0.5 + 0.5 * math.cos(angle * 16.0)
                dash_mask = smoothstep(0.38, 0.65, dash)
                blend = halo_band * dash_mask * 0.92
                r = r * (1.0 - blend) + 235.0 * blend
                g = g * (1.0 - blend) + 124.0 * blend
                b = b * (1.0 - blend) + 46.0 * blend

            # Middle crisp continuous Live ring
            mid_ring = math.exp(-((dist - size * 0.228) ** 2) / (2.0 * (size * 0.013) ** 2))
            if mid_ring > 0.01:
                blend = mid_ring * 0.95
                r = r * (1.0 - blend) + 245.0 * blend
                g = g * (1.0 - blend) + 242.0 * blend
                b = b * (1.0 - blend) + 236.0 * blend

            # Inner shutter glass lens core
            if dist < size * 0.168:
                t_lens = 1.0 - (dist / (size * 0.168))
                edge_aa = smoothstep(size * 0.168, size * 0.162, dist)
                lr = 34.0 + 36.0 * t_lens
                lg = 38.0 + 32.0 * t_lens
                lb = 44.0 + 28.0 * t_lens
                # Subtle optical reflection highlight at upper-left
                spec_d = math.hypot(dx + size * 0.055, dy + size * 0.055)
                spec = math.exp(-(spec_d ** 2) / (2.0 * (size * 0.048) ** 2)) * 0.35
                lr += spec * 255.0
                lg += spec * 220.0
                lb += spec * 185.0
                r = r * (1.0 - edge_aa) + lr * edge_aa
                g = g * (1.0 - edge_aa) + lg * edge_aa
                b = b * (1.0 - edge_aa) + lb * edge_aa

            # Center shutter amber dot
            if dist < size * 0.068:
                dot_aa = smoothstep(size * 0.068, size * 0.063, dist)
                r = r * (1.0 - dot_aa) + 232.0 * dot_aa
                g = g * (1.0 - dot_aa) + 118.0 * dot_aa
                b = b * (1.0 - dot_aa) + 38.0 * dot_aa

            alpha = 255
            if rounded:
                sx = abs(dx) / half
                sy = abs(dy) / half
                s = (sx ** p + sy ** p) ** (1.0 / p)
                mask = smoothstep(1.0 + aa_width * 0.5, 1.0 - aa_width * 0.5, s)
                if mask <= 0.0:
                    idx = row_offset + x * 4
                    buf[idx] = 0
                    buf[idx + 1] = 0
                    buf[idx + 2] = 0
                    buf[idx + 3] = 0
                    continue
                rim = smoothstep(rim_inner, rim_outer, s) * 0.12
                r = r * (1.0 - rim) + 255.0 * rim
                g = g * (1.0 - rim) + 255.0 * rim
                b = b * (1.0 - rim) + 255.0 * rim
                alpha = clamp(mask * 255.0)

            idx = row_offset + x * 4
            buf[idx] = clamp(r)
            buf[idx + 1] = clamp(g)
            buf[idx + 2] = clamp(b)
            buf[idx + 3] = alpha
    return bytes(buf)


if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    app_icon_path = os.path.join(
        root,
        "LiveTake",
        "Assets.xcassets",
        "AppIcon.appiconset",
        "AppIcon-1024.png",
    )
    readme_icon_path = os.path.join(root, "docs", "icon.png")

    write_png(app_icon_path, 1024, 1024, generate_icon(1024, rounded=False))
    print(f"Generated {app_icon_path}")

    write_png(readme_icon_path, 512, 512, generate_icon(512, rounded=True))
    print(f"Generated {readme_icon_path}")
