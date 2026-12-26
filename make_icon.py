#!/usr/bin/env python3
"""Generate the original 轻抖 LiteDouyin app icon + design preview.

Design (v1.2.0): an original liquid-glass eighth note on a near-black
background. The note head is a plump droplet tilted upward, the stem leans
slightly, and the flag is a soft wave ribbon -- a rounded silhouette
drawn from scratch here; it does not copy any official logo's exact shape
and carries no text or brand marks.

Glass treatment, all procedural with PIL at 4x supersampling:
  * translucent body with a restrained cyan -> pale -> pink diagonal
    refraction gradient over black (dark glass, not neon, no glow);
  * thin cyan / pink chromatic fringes offset to either side of the
    silhouette, clipped so only a hairline crescent shows;
  * inner thickness: an eroded inner volume, a darker pooled refraction
    at the bottom, and a bright rim band lit from the top-left with a
    pink environmental reflection along the bottom edge;
  * a soft specular band across the flag/stem top plus a fine streak
    down the stem and a small head highlight, clipped inside the glass.

Outputs (unchanged paths; CI runs `python3 make_icon.py`):
  Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
    1024x1024, no alpha (iOS masks the corners itself).
  docs/preview.png
    Simple design preview: the new icon, rounded, centred on pure black.
"""
import math
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.abspath(__file__))
S = 4096  # supersample canvas, downscaled to 1024 for anti-aliasing


# ---------------------------------------------------------------- helpers

def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(len(a)))


def gradient_image(size, stops, diagonal=True):
    """Small RGB gradient through `stops` [(pos, (r, g, b)), ...], upscaled.

    Computed at low resolution and resized; gradients are smooth so this is
    lossless in practice and keeps CI fast.
    """
    small = 128
    img = Image.new("RGB", (small, small))
    px = img.load()
    for y in range(small):
        for x in range(small):
            t = (0.62 * x + 0.38 * y) / (small - 1) if diagonal else y / (small - 1)
            for i in range(len(stops) - 1):
                p0, c0 = stops[i]
                p1, c1 = stops[i + 1]
                if p0 <= t <= p1:
                    c = lerp(c0, c1, (t - p0) / max(1e-6, p1 - p0))
                    break
            else:
                c = stops[-1][1]
            px[x, y] = tuple(int(round(v)) for v in c)
    return img.resize((size, size), Image.BILINEAR)


def alpha_ramp(size, top, bottom, diagonal=False):
    """Greyscale alpha map: `top` value at the top(-left), `bottom` below."""
    small = 128
    img = Image.new("L", (small, small))
    px = img.load()
    for y in range(small):
        for x in range(small):
            t = (0.62 * x + 0.38 * y) / (small - 1) if diagonal else y / (small - 1)
            px[x, y] = int(round(top + (bottom - top) * t))
    return img.resize((size, size), Image.BILINEAR)


def radial_background(size):
    """Near-black background with a barely-there centre lift."""
    small = 128
    img = Image.new("RGB", (small, small))
    px = img.load()
    centre = (12, 13, 18)
    edge = (4, 4, 6)
    for y in range(small):
        for x in range(small):
            dx = (x / (small - 1) - 0.5) * 2
            dy = (y / (small - 1) - 0.52) * 2
            d = min(1.0, math.hypot(dx, dy) / 1.25)
            px[x, y] = tuple(int(round(v)) for v in lerp(centre, edge, d ** 1.6))
    return img.resize((size, size), Image.BICUBIC).convert("RGBA")


def cubic(p0, p1, p2, p3, steps=48):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1 - t
        x = u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0]
        y = u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1]
        pts.append((x, y))
    return pts


def erode(mask, radius, threshold=185):
    """Shrink a mask smoothly (blur + high threshold), edges stay soft.

    Done at quarter resolution and upscaled: the result is a soft inner
    volume either way, and full-size large-radius blurs are slow in CI.
    """
    small = mask.resize((S // 4, S // 4), Image.BILINEAR)
    shrunk = small.filter(ImageFilter.GaussianBlur(radius / 4))
    shrunk = shrunk.point(lambda a: 255 if a > threshold else 0)
    return shrunk.resize((S, S), Image.BILINEAR).filter(ImageFilter.GaussianBlur(6))


def shifted(mask, dx, dy):
    out = Image.new("L", mask.size, 0)
    out.paste(mask, (dx, dy))
    return out


def tinted(color, alpha):
    layer = Image.new("RGBA", (S, S), color + (0,))
    layer.putalpha(alpha)
    return layer


def clipped(layer, mask):
    """Multiply a layer's alpha by `mask` so it only shows inside the glass."""
    layer.putalpha(ImageChops.multiply(layer.split()[3], mask))
    return layer


# ------------------------------------------------------------------- shape

def note_mask():
    """Original rounded eighth note: droplet head, leaning stem, wave flag.

    Coordinates are in unit space, scaled to the supersample canvas. The
    three parts are unioned by drawing them all filled onto one mask.
    """
    def P(x, y):
        return (x * S, y * S)

    mask = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(mask)

    # Flag: a wave ribbon leaving the top of the stem, sweeping right and
    # tapering to a soft point; its underside is concave, curving back up
    # to the stem so the ribbon stays slender instead of ballooning.
    flag = []
    flag += cubic(P(0.568, 0.238), P(0.648, 0.182), P(0.808, 0.238), P(0.848, 0.398))
    flag += cubic(P(0.848, 0.398), P(0.798, 0.438), P(0.712, 0.408), P(0.644, 0.386))
    flag += [P(0.588, 0.362), P(0.560, 0.300)]  # close back through the stem
    d.polygon(flag, fill=255)

    # Stem: a thick capsule leaning slightly right as it rises, its rounded
    # top merging into the flag's dome.
    stem_w = 0.106 * S
    d.line([P(0.555, 0.695), P(0.598, 0.262)], fill=255, width=int(stem_w))
    r = stem_w / 2
    for cx, cy in (P(0.555, 0.695), P(0.598, 0.262)):
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)

    # Head: a plump droplet -- a tilted ellipse whose upper-right shoulder
    # sweeps into the stem, so head and stem read as one poured shape.
    cx, cy, rx, ry, ang = 0.428, 0.712, 0.180, 0.137, math.radians(-17)
    head = []
    for i in range(96):
        t = i / 96 * 2 * math.pi
        ex, ey = rx * math.cos(t), ry * math.sin(t)
        head.append(P(cx + ex * math.cos(ang) - ey * math.sin(ang),
                      cy + ex * math.sin(ang) + ey * math.cos(ang)))
    d.polygon(head, fill=255)
    shoulder = []
    shoulder += cubic(P(0.490, 0.600), P(0.555, 0.610), P(0.590, 0.655), P(0.585, 0.715))
    shoulder += cubic(P(0.585, 0.715), P(0.530, 0.700), P(0.492, 0.652), P(0.490, 0.600))
    d.polygon(shoulder, fill=255)

    # Soften the joins so the union reads as one cast-glass piece.
    mask = mask.filter(ImageFilter.GaussianBlur(10))
    mask = mask.point(lambda a: 255 if a > 128 else 0)
    return mask.filter(ImageFilter.GaussianBlur(5))


# -------------------------------------------------------------------- icon

def make_icon():
    bg = radial_background(S)
    mask = note_mask()

    # Faint ambient colour pools behind the glass (cyan upper-left, pink
    # lower-right). Drawn small and upscaled; kept very dim -- atmosphere,
    # not glow.
    ambient = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    ad = ImageDraw.Draw(ambient)
    ad.ellipse([40, 30, 330, 320], fill=(38, 150, 190, 14))
    ad.ellipse([210, 230, 490, 500], fill=(205, 70, 125, 12))
    ambient = ambient.filter(ImageFilter.GaussianBlur(70)).resize((S, S), Image.BICUBIC)
    bg.alpha_composite(ambient)

    # Chromatic dispersion: offset silhouettes in cyan and pink, clipped to
    # the area *outside* the main shape so only a thin fringe crescent
    # remains on each side.
    outside = mask.point(lambda a: 255 - a)
    for dx, dy, color, strength in ((-24, 10, (0, 205, 232), 190),
                                    (24, -7, (255, 74, 140), 180)):
        fringe_alpha = ImageChops.multiply(shifted(mask, dx, dy), outside)
        fringe_alpha = fringe_alpha.filter(ImageFilter.GaussianBlur(7))
        fringe_alpha = fringe_alpha.point(lambda a, s=strength: a * s // 255)
        bg.alpha_composite(tinted(color, fringe_alpha))

    # Glass body: diagonal refraction gradient, translucent over black so
    # the note reads as dark tinted glass rather than a solid pastel shape.
    body_rgb = gradient_image(S, [
        (0.00, (42, 192, 232)),    # cyan, top-left
        (0.34, (118, 216, 242)),   # pale ice
        (0.62, (214, 172, 228)),   # faint violet crossover
        (1.00, (252, 112, 178)),   # pink, bottom-right
    ])
    body = body_rgb.convert("RGBA")
    body_alpha = ImageChops.multiply(mask, alpha_ramp(S, 60, 96, diagonal=True))
    body.putalpha(body_alpha)
    bg.alpha_composite(body)

    # Inner volume: an eroded copy, lighter toward the top, giving the
    # glass visible thickness instead of a flat fill.
    inner = erode(mask, 54)
    inner_rgb = gradient_image(S, [
        (0.00, (225, 250, 255)),
        (0.55, (170, 225, 245)),
        (1.00, (250, 190, 215)),
    ])
    inner_layer = inner_rgb.convert("RGBA")
    inner_alpha = ImageChops.multiply(inner, alpha_ramp(S, 42, 14))
    inner_layer.putalpha(inner_alpha.filter(ImageFilter.GaussianBlur(14)))
    bg.alpha_composite(inner_layer)

    # Pooled refraction: deeper colour settling into the bottom of the
    # head and flag underside.
    pool = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    pd = ImageDraw.Draw(pool)
    pd.ellipse([60, 300, 360, 500], fill=(18, 115, 212, 118))
    pd.ellipse([250, 330, 500, 510], fill=(222, 62, 132, 122))
    pool = pool.filter(ImageFilter.GaussianBlur(46)).resize((S, S), Image.BICUBIC)
    bg.alpha_composite(clipped(pool, mask))

    # Inner shadow just inside the lower/right edge (thickness shading).
    band = ImageChops.subtract(mask, erode(mask, 19))
    shadow_alpha = ImageChops.multiply(band, alpha_ramp(S, 0, 120, diagonal=True))
    bg.alpha_composite(tinted((8, 26, 58),
                              shadow_alpha.filter(ImageFilter.GaussianBlur(10))))

    # Rim light: the edge band lit from the top-left (white-cyan), warming
    # to pink toward the bottom-right where the environment reflects.
    rim_rgb = gradient_image(S, [
        (0.00, (245, 255, 255)),
        (0.45, (170, 235, 250)),
        (1.00, (255, 170, 205)),
    ])
    rim = rim_rgb.convert("RGBA")
    rim_alpha = ImageChops.multiply(band, alpha_ramp(S, 196, 72, diagonal=True))
    rim.putalpha(rim_alpha.filter(ImageFilter.GaussianBlur(4)))
    bg.alpha_composite(rim)

    # Bottom environmental reflection: a pink kiss along the lowest edge.
    bottom_alpha = ImageChops.multiply(band, alpha_ramp(S, 0, 92))
    bg.alpha_composite(tinted((255, 120, 175),
                              bottom_alpha.filter(ImageFilter.GaussianBlur(9))))

    # Specular band across the flag and stem top: broad and soft, clipped
    # to the glass. Drawn at quarter size so the blur has no hard edge.
    spec = Image.new("RGBA", (S // 4, S // 4), (222, 248, 255, 0))
    sd = ImageDraw.Draw(spec)
    q = S // 4
    sd.ellipse([q * 0.42, q * 0.06, q * 0.88, q * 0.36], fill=(222, 248, 255, 70))
    spec = spec.filter(ImageFilter.GaussianBlur(26)).resize((S, S), Image.BILINEAR)
    bg.alpha_composite(clipped(spec, mask))

    # Sharp streak down the stem's lit edge and a small head highlight:
    # the crisp reflections that sell polished glass.
    streak_alpha = Image.new("L", (S, S), 0)
    kd = ImageDraw.Draw(streak_alpha)
    kd.polygon([(S * 0.563, S * 0.268), (S * 0.576, S * 0.268),
                (S * 0.543, S * 0.548), (S * 0.536, S * 0.548)], fill=118)
    streak_alpha = streak_alpha.filter(ImageFilter.GaussianBlur(10))
    streak_alpha = ImageChops.multiply(streak_alpha, alpha_ramp(S, 255, 90))
    bg.alpha_composite(clipped(tinted((255, 255, 255), streak_alpha), mask))

    hl_alpha = Image.new("L", (S, S), 0)
    hd = ImageDraw.Draw(hl_alpha)
    hcx, hcy, hrx, hry, hang = 0.380, 0.645, 0.062, 0.031, math.radians(-17)
    hl_pts = []
    for i in range(64):
        t = i / 64 * 2 * math.pi
        ex, ey = hrx * math.cos(t), hry * math.sin(t)
        hl_pts.append(((hcx + ex * math.cos(hang) - ey * math.sin(hang)) * S,
                       (hcy + ex * math.sin(hang) + ey * math.cos(hang)) * S))
    hd.polygon(hl_pts, fill=64)
    hl_alpha = hl_alpha.filter(ImageFilter.GaussianBlur(30))
    bg.alpha_composite(clipped(tinted((255, 255, 255), hl_alpha), mask))

    # Inner refraction arc: a pink bounce following the head's lower
    # curve (same ellipse, inset), a depth cue inside the glass.
    arc_alpha = Image.new("L", (S, S), 0)
    arc_pts = []
    for i in range(41):
        t = math.radians(28 + i / 40 * 96)  # lower-right sweeping to lower-left
        ex, ey = 0.150 * math.cos(t), 0.112 * math.sin(t)
        hang = math.radians(-17)
        arc_pts.append(((0.428 + ex * math.cos(hang) - ey * math.sin(hang)) * S,
                        (0.712 + ex * math.sin(hang) + ey * math.cos(hang)) * S))
    ImageDraw.Draw(arc_alpha).line(arc_pts, fill=92, width=int(S * 0.011),
                                   joint="curve")
    arc_alpha = arc_alpha.filter(ImageFilter.GaussianBlur(13))
    bg.alpha_composite(clipped(tinted((255, 140, 190), arc_alpha), mask))

    icon = bg.convert("RGB").resize((1024, 1024), Image.LANCZOS)
    out = os.path.join(ROOT, "Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    icon.save(out, "PNG")
    print("wrote", out)
    return icon


def make_preview(icon):
    """Simple design preview: the new icon, rounded, on pure black."""
    W, H, size = 1600, 1000, 760
    img = Image.new("RGB", (W, H), (0, 0, 0))
    icon_big = icon.resize((size, size), Image.LANCZOS)
    rounded = Image.new("L", (size, size), 0)
    ImageDraw.Draw(rounded).rounded_rectangle(
        [0, 0, size - 1, size - 1], radius=int(size * 0.225), fill=255)
    img.paste(icon_big, ((W - size) // 2, (H - size) // 2), rounded)
    out = os.path.join(ROOT, "docs/preview.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out, "PNG")
    print("wrote", out)


if __name__ == "__main__":
    make_preview(make_icon())
