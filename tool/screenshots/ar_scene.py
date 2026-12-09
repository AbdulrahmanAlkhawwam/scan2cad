"""Draws a demo room as the phone camera would see it, with the AR guides the
app draws on top (corner dots, measured lines, expected wall surface). Used as
the camera picture for README screenshots, so no real home appears.

Usage:  python ar_scene.py <out_dir>
Writes scan_floor.png, scan_window.png and scene.json (window box for the
detection overlay), all for a 1080 x 2340 portrait screen.
"""
import json
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

W, H, SS = 1080, 2340, 2  # output size, supersampling
X0, X1, Z0, Z1, HT = -2.0, 2.2, -4.2, 0.8, 2.7  # room box (AR metres, y up)


class Cam:
    def __init__(self, pos, look, fov_v=78):
        self.p = pos
        f = [look[i] - pos[i] for i in range(3)]
        n = math.sqrt(sum(v * v for v in f))
        self.f = [v / n for v in f]
        r = [-self.f[2], 0.0, self.f[0]]  # right = f x up (y up)
        n = math.sqrt(sum(v * v for v in r))
        self.r = [v / n for v in r]
        self.u = [
            self.r[1] * self.f[2] - self.r[2] * self.f[1],
            self.r[2] * self.f[0] - self.r[0] * self.f[2],
            self.r[0] * self.f[1] - self.r[1] * self.f[0],
        ]
        if self.u[1] < 0:
            self.u = [-v for v in self.u]
        self.k = (H * SS / 2) / math.tan(math.radians(fov_v / 2))

    def view(self, q):
        d = [q[i] - self.p[i] for i in range(3)]
        return (sum(d[i] * self.r[i] for i in range(3)), sum(d[i] * self.u[i] for i in range(3)),
                sum(d[i] * self.f[i] for i in range(3)))

    def proj(self, v):
        x, y, z = v
        return (W * SS / 2 + self.k * x / z, H * SS / 2 - self.k * y / z)

    def poly(self, pts):
        """Project a 3D polygon, clipped against the near plane."""
        vs = [self.view(q) for q in pts]
        out = []
        near = 0.05
        for i in range(len(vs)):
            a, b = vs[i], vs[(i + 1) % len(vs)]
            if a[2] >= near:
                out.append(a)
            if (a[2] >= near) != (b[2] >= near):
                t = (near - a[2]) / (b[2] - a[2])
                out.append(tuple(a[j] + (b[j] - a[j]) * t for j in range(3)))
        return [self.proj(v) for v in out]

    def pt(self, q):
        v = self.view(q)
        return self.proj(v) if v[2] > 0.05 else None


class SafeDraw:
    """ImageDraw wrapper that skips polygons clipped away entirely."""

    def __init__(self, d):
        self.d = d

    def polygon(self, pts, **kw):
        if len(pts) >= 3:
            self.d.polygon(pts, **kw)

    def __getattr__(self, name):
        return getattr(self.d, name)


def shade(c, k):
    return tuple(max(0, min(255, int(v * k))) for v in c)


def draw_room(cam, d, overlay):
    wall = (226, 221, 211)
    # Ceiling, walls, floor (painter's order is fine for a convex room).
    d.polygon(cam.poly([(X0, HT, Z1), (X1, HT, Z1), (X1, HT, Z0), (X0, HT, Z0)]), fill=(240, 238, 233))
    d.polygon(cam.poly([(X0, 0, Z0), (X1, 0, Z0), (X1, HT, Z0), (X0, HT, Z0)]), fill=shade(wall, 1.0))
    d.polygon(cam.poly([(X0, 0, Z1), (X0, 0, Z0), (X0, HT, Z0), (X0, HT, Z1)]), fill=shade(wall, 0.9))
    d.polygon(cam.poly([(X1, 0, Z0), (X1, 0, Z1), (X1, HT, Z1), (X1, HT, Z0)]), fill=shade(wall, 0.82))
    d.polygon(cam.poly([(X0, 0, Z1), (X1, 0, Z1), (X1, 0, Z0), (X0, 0, Z0)]), fill=(176, 132, 92))
    # Floor planks.
    z = Z0
    i = 0
    while z < Z1:
        z2 = min(Z1, z + 0.19)
        c = (176, 132, 92) if i % 2 else (168, 125, 86)
        d.polygon(cam.poly([(X0, 0, z), (X1, 0, z), (X1, 0, z2), (X0, 0, z2)]), fill=c)
        a, b = cam.pt((X0, 0, z)), cam.pt((X1, 0, z))
        if a and b and i % 2:
            d.line([a, b], fill=(150, 108, 72), width=1 * SS)
        z, i = z2, i + 1
    # Skirting boards.
    for q in [[(X0, 0, Z0), (X1, 0, Z0), (X1, .08, Z0), (X0, .08, Z0)],
              [(X0, 0, Z1), (X0, 0, Z0), (X0, .08, Z0), (X0, .08, Z1)],
              [(X1, 0, Z0), (X1, 0, Z1), (X1, .08, Z1), (X1, .08, Z0)]]:
        d.polygon(cam.poly(q), fill=(250, 250, 248))
    # Window on the back wall.
    wx0, wx1, wy0, wy1 = 0.1, 1.3, 0.9, 2.2
    d.polygon(cam.poly([(wx0 - .06, wy0 - .06, Z0), (wx1 + .06, wy0 - .06, Z0), (wx1 + .06, wy1 + .06, Z0), (wx0 - .06, wy1 + .06, Z0)]), fill=(250, 250, 250))
    d.polygon(cam.poly([(wx0, wy0, Z0), (wx1, wy0, Z0), (wx1, wy1, Z0), (wx0, wy1, Z0)]), fill=(167, 207, 240))
    d.polygon(cam.poly([(wx0, wy0, Z0), (wx1, wy0, Z0), (wx1, (wy0 + wy1) / 2, Z0), (wx0, (wy0 + wy1) / 2, Z0)]), fill=(150, 196, 232))
    for x in [(wx0 + wx1) / 2]:
        d.line([cam.pt((x, wy0, Z0)), cam.pt((x, wy1, Z0))], fill=(250, 250, 250), width=6 * SS)
    # Door on the left wall.
    dz0, dz1 = -1.9, -1.0
    d.polygon(cam.poly([(X0, 0, dz0 - .06), (X0, 0, dz1 + .06), (X0, 2.16, dz1 + .06), (X0, 2.16, dz0 - .06)]), fill=(245, 245, 243))
    d.polygon(cam.poly([(X0, 0, dz0), (X0, 0, dz1), (X0, 2.1, dz1), (X0, 2.1, dz0)]), fill=(150, 110, 78))
    k = cam.pt((X0, 1.0, dz1 - 0.08))
    if k:
        d.ellipse([k[0] - 9 * SS, k[1] - 9 * SS, k[0] + 9 * SS, k[1] + 9 * SS], fill=(210, 200, 170))
    # A rug and a sofa block for some depth.
    d.polygon(cam.poly([(-0.8, 0.005, -2.9), (0.9, 0.005, -2.9), (0.9, 0.005, -1.7), (-0.8, 0.005, -1.7)]), fill=(118, 132, 158))
    return (wx0, wx1, wy0, wy1)


def guides(cam, img, corners, levels, wall_h, rubber_to=None, hint=None, extra_walls=()):
    """Draws the AR overlay like RoomGuides.kt: wall surfaces, lines, dots."""
    ov = Image.new('RGBA', img.size, (0, 0, 0, 0))
    d = SafeDraw(ImageDraw.Draw(ov))
    for a, b in list(zip(corners, corners[1:])) + list(extra_walls):
        d.polygon(cam.poly([(a[0], 0, a[1]), (b[0], 0, b[1]), (b[0], wall_h, b[1]), (a[0], wall_h, a[1])]),
                  fill=(60, 140, 255, 42), outline=(120, 180, 255, 190))
    for a, b in zip(corners, corners[1:]):
        seg = cam.poly([(a[0], 0, a[1]), (b[0], 0, b[1]), (b[0], 0.001, b[1])])
        if len(seg) >= 2:
            d.line(seg[:2], fill=(255, 255, 255, 255), width=7 * SS)
    if rubber_to and corners:
        a = corners[-1]
        p = cam.pt((a[0], 0, a[1]))
        q = cam.pt((rubber_to[0], 0, rubber_to[1]))
        if p and q:
            d.line([p, q], fill=(255, 214, 64, 255), width=5 * SS)
    colours = {0: (40, 220, 90, 255), 1: (255, 160, 20, 255), 2: (240, 60, 60, 255)}
    for (c, lvl) in zip(corners, levels):
        p = cam.pt((c[0], 0, c[1]))
        if p:
            r = 16 * SS
            d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=colours[lvl], outline=(255, 255, 255, 255), width=3 * SS)
    if hint:
        p = cam.pt((hint[0], 0, hint[1]))
        if p:
            for r, a in [(34, 70), (24, 140)]:
                d.ellipse([p[0] - r * SS, p[1] - r * SS, p[0] + r * SS, p[1] + r * SS], fill=(40, 220, 90, a))
            d.ellipse([p[0] - 12 * SS, p[1] - 12 * SS, p[0] + 12 * SS, p[1] + 12 * SS], fill=(40, 220, 90, 255))
            # Aim ring around the suggestion.
            d.ellipse([p[0] - 46 * SS, p[1] - 30 * SS, p[0] + 46 * SS, p[1] + 30 * SS], outline=(255, 255, 255, 230), width=4 * SS)
    img.alpha_composite(ov)


def render(cam, corners, levels, wall_h, **kw):
    img = Image.new('RGBA', (W * SS, H * SS), (230, 230, 230, 255))
    d = SafeDraw(ImageDraw.Draw(img))
    win = draw_room(cam, d, None)
    img = img.filter(ImageFilter.GaussianBlur(0.6 * SS))  # camera softness
    guides(cam, img, corners, levels, wall_h, **kw)
    return img.resize((W, H), Image.LANCZOS).convert('RGB'), win


def main():
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    scene = {}

    # 1) Floor step: A and B measured, aiming at the suggested corner C.
    c_target = (X1, Z0)
    cam = Cam((-0.6, 1.5, 0.7), (X1, 0.0, Z0))
    corners = [(X0, Z1), (X0, Z0)]
    img, _ = render(cam, corners, [0, 0], 2.6, rubber_to=c_target, hint=c_target)
    img.save(out / 'scan_floor.png')
    p = cam.pt((c_target[0], 0, c_target[1]))
    scene['floor_hint_px'] = [p[0] / SS, p[1] / SS]

    # 2) Windows step: room closed, the detector box on the window.
    cam = Cam((0.2, 1.4, 0.6), (0.55, 1.15, Z0))
    corners = [(X0, Z1), (X0, Z0), (X1, Z0), (X1, Z1), (X0, Z1)]
    img, win = render(cam, corners, [0, 0, 0, 1, 0], 2.7)
    img.save(out / 'scan_window.png')
    wx0, wx1, wy0, wy1 = win
    pts = [cam.pt((x, y, Z0)) for x in (wx0, wx1) for y in (wy0, wy1)]
    xs, ys = [q[0] / SS for q in pts], [q[1] / SS for q in pts]
    scene['window_box'] = [min(xs) / W - 0.01, min(ys) / H - 0.006, max(xs) / W + 0.01, max(ys) / H + 0.006]
    (out / 'scene.json').write_text(json.dumps(scene))


if __name__ == '__main__':
    main()
