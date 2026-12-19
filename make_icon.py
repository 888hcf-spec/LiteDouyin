#!/usr/bin/env python3
"""Generate the original 轻抖 LiteDouyin app icon + design preview.

Design: a liquid-glass droplet on a deep ink background, with a soft play
triangle dissolved inside the droplet. No text, no Douyin logo. Drawn
procedurally with PIL at 4x and downscaled for smooth edges.
Outputs:
  Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
  docs/preview.png  (design preview, labelled as such)
"""
import math
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.abspath(__file__))
S = 4096  # supersample canvas


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def vertical_gradient(size, top, bottom):
    img = Image.new("RGB", (1, size))
    for y in range(size):
        img.putpixel((0, y), lerp(top, bottom, y / max(1, size - 1)))
    return img.resize((size, size))


def droplet_mask(size, cx, cy, w, h):
    """Teardrop: pointed top, round bottom."""
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    r = w / 2
    bottom_cy = cy + h / 2 - r
    d.ellipse([cx - r, bottom_cy - r, cx + r, bottom_cy + r], fill=255)
    # tapered top via polygon approximating bezier sides
    pts = []
    top = (cx, cy - h / 2)
    for i in range(41):
        t = i / 40
        # right side: from top curving out to circle right point
        x = cx + r * math.sin(t * math.pi / 2) ** 1.35
        y = top[1] + (bottom_cy - top[1]) * t
        pts.append((x, y))
    for i in range(40, -1, -1):
        t = i / 40
        x = cx - r * math.sin(t * math.pi / 2) ** 1.35
        y = top[1] + (bottom_cy - top[1]) * t
        pts.append((x, y))
    d.polygon(pts, fill=255)
    return mask


def make_icon():
    bg = vertical_gradient(S, (10, 18, 38), (4, 8, 20)).convert("RGBA")
    # soft ambient glow behind droplet
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([S * 0.18, S * 0.16, S * 0.82, S * 0.88], fill=(58, 170, 235, 90))
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.06))
    bg.alpha_composite(glow)

    cx, cy, w, h = S / 2, S * 0.52, S * 0.46, S * 0.62
    mask = droplet_mask(S, cx, cy, w, h)

    # glass body: vertical gradient white -> water blue, semi transparent
    body = vertical_gradient(S, (235, 250, 255), (64, 178, 240)).convert("RGBA")
    body.putalpha(mask.point(lambda a: int(a * 0.94)))
    bg.alpha_composite(body)

    # inner refraction: darker blue pooled at the bottom
    pool = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    pd = ImageDraw.Draw(pool)
    pd.ellipse([cx - w * 0.42, cy + h * 0.10, cx + w * 0.42, cy + h * 0.52],
               fill=(16, 96, 200, 110))
    pool = pool.filter(ImageFilter.GaussianBlur(S * 0.03))
    pool.putalpha(Image.composite(pool.split()[3], Image.new("L", (S, S), 0), mask))
    bg.alpha_composite(pool)

    # play triangle, frosted white, slightly right of center (optical)
    tri = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    td = ImageDraw.Draw(tri)
    tw, th = S * 0.155, S * 0.185
    tx, ty = cx + S * 0.012, cy + h * 0.10
    td.polygon([(tx - tw / 2, ty - th / 2), (tx - tw / 2, ty + th / 2),
                (tx + tw / 2, ty)], fill=(255, 255, 255, 235))
    tri = tri.filter(ImageFilter.GaussianBlur(S * 0.004))
    bg.alpha_composite(tri)

    # specular highlight streak upper-left
    hl = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    hd = ImageDraw.Draw(hl)
    hd.ellipse([cx - w * 0.34, cy - h * 0.34, cx - w * 0.10, cy + h * 0.02],
               fill=(255, 255, 255, 150))
    hl = hl.rotate(-18, center=(cx - w * 0.22, cy - h * 0.16), resample=Image.BICUBIC)
    hl = hl.filter(ImageFilter.GaussianBlur(S * 0.018))
    hl.putalpha(Image.composite(hl.split()[3], Image.new("L", (S, S), 0), mask))
    bg.alpha_composite(hl)

    # rim light: stroke the mask edge
    edge = mask.filter(ImageFilter.FIND_EDGES).filter(ImageFilter.GaussianBlur(S * 0.002))
    rim = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    rim.putalpha(edge.point(lambda a: min(200, a)))
    bg.alpha_composite(rim)

    icon = bg.convert("RGB").resize((1024, 1024), Image.LANCZOS)
    out = os.path.join(ROOT, "Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    icon.save(out, "PNG")
    print("wrote", out)
    return icon


def load_font(size):
    for path in ["/System/Library/Fonts/PingFang.ttc",
                 "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
                 "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"]:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except Exception:
                pass
    return ImageFont.load_default()


def make_preview(icon):
    """Design preview (not a device screenshot): icon + mascot + key screens sketch."""
    W, H = 1600, 1000
    img = vertical_gradient(H, (12, 20, 42), (6, 10, 24)).resize((W, H)).convert("RGBA")
    d = ImageDraw.Draw(img)
    title_font = load_font(72)
    sub_font = load_font(34)
    small_font = load_font(26)
    d.text((80, 70), "LiteDouyin", font=title_font, fill=(255, 255, 255))
    d.text((82, 160), "Native SwiftUI · Liquid Glass · AI Agent · No Ads",
           font=sub_font, fill=(170, 205, 235))
    # icon with rounded corners
    icon_big = icon.resize((420, 420), Image.LANCZOS)
    rounded = Image.new("L", (420, 420), 0)
    ImageDraw.Draw(rounded).rounded_rectangle([0, 0, 420, 420], radius=96, fill=255)
    img.paste(icon_big, (80, 300), rounded)
    d.text((80, 750), "App Icon (original)", font=small_font, fill=(200, 220, 240))
    # phone sketch: feed
    for i, (label, accent) in enumerate([("Feed", (64, 178, 240)),
                                         ("Agent", (120, 220, 200)),
                                         ("Profile", (240, 200, 120))]):
        x = 620 + i * 320
        d.rounded_rectangle([x, 280, x + 270, 820], radius=44,
                            outline=(255, 255, 255, 90), width=3,
                            fill=(16, 26, 48, 255))
        d.ellipse([x + 85, 330, x + 185, 430], fill=accent + (255,))
        d.polygon([(x + 122, 362), (x + 122, 398), (x + 152, 380)], fill=(255, 255, 255))
        for j in range(3):
            y = 490 + j * 64
            d.rounded_rectangle([x + 34, y, x + 236, y + 34], radius=17,
                                fill=(255, 255, 255, 38))
        d.rounded_rectangle([x + 34, 720, x + 236, 772], radius=26,
                            outline=(255, 255, 255, 70), width=2)
        d.text((x + 34, 840), label, font=small_font, fill=(200, 220, 240))
    d.text((80, 920), "Design preview — not a device screenshot. Real UI runs on iPhone (iOS 17+).",
           font=small_font, fill=(150, 175, 205))
    out = os.path.join(ROOT, "docs/preview.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.convert("RGB").save(out, "PNG")
    print("wrote", out)


if __name__ == "__main__":
    make_preview(make_icon())
