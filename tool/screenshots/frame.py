"""Builds the README images from the rendered demo screens and CAD files.

Usage:  python frame.py <shots_dir> <out_dir>
Needs Pillow, the DejaVu/Noto fonts, and pdftoppm (poppler) for the PDF page.
"""
import math
import random
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SHOTS, OUT = Path(sys.argv[1]), Path(sys.argv[2])
OUT.mkdir(parents=True, exist_ok=True)
FONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
FONT_B = '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf'
MONO = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf'


def font(path, size):
    return ImageFont.truetype(path, size)


# ---------------------------------------------------------------- phone frames

def status_bar(w, colour):
    h = 96
    bar = Image.new('RGB', (w, h), colour)
    d = ImageDraw.Draw(bar)
    lum = sum(colour) / 3
    ink = (30, 30, 36) if lum > 140 else (240, 240, 240)
    d.text((48, h // 2), '9:41', font=font(FONT_B, 40), fill=ink, anchor='lm')
    x = w - 60
    d.rounded_rectangle([x - 62, 34, x, 62], radius=7, outline=ink, width=4)  # battery
    d.rectangle([x - 56, 40, x - 18, 56], fill=ink)
    d.rectangle([x + 3, 43, x + 8, 53], fill=ink)
    for i in range(4):  # signal bars
        bx = x - 150 + i * 14
        d.rectangle([bx, 62 - 8 - i * 7, bx + 9, 62], fill=ink)
    cx, cy = x - 210, 64  # wifi
    for r in (30, 20, 10):
        d.arc([cx - r, cy - r, cx + r, cy + r], 225, 315, fill=ink, width=5)
    return bar


def phone(name, width=420):
    shot = Image.open(SHOTS / f'app_{name}.png').convert('RGB')
    top = shot.getpixel((shot.width // 2, 4))
    screen = Image.new('RGB', (shot.width, shot.height + 96))
    screen.paste(status_bar(shot.width, top), (0, 0))
    screen.paste(shot, (0, 96))
    bez, rad = 34, 120
    W, H = screen.width + 2 * bez, screen.height + 2 * bez
    mask = Image.new('L', screen.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, screen.width - 1, screen.height - 1], radius=rad - bez, fill=255)
    body = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    d.rounded_rectangle([0, 0, W - 1, H - 1], radius=rad, fill=(28, 30, 36, 255))
    d.rounded_rectangle([6, 6, W - 7, H - 7], radius=rad - 6, outline=(70, 74, 86, 255), width=3)
    body.paste(screen, (bez, bez), mask)
    d.ellipse([W // 2 - 16, bez + 30, W // 2 + 16, bez + 62], fill=(10, 10, 12, 255))  # camera hole
    pad = 90
    canvas = Image.new('RGBA', (W + 2 * pad, H + 2 * pad), (0, 0, 0, 0))
    sh = Image.new('RGBA', canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle([pad + 10, pad + 40, pad + W - 10, pad + H + 10], radius=rad, fill=(0, 0, 0, 110))
    canvas.alpha_composite(sh.filter(ImageFilter.GaussianBlur(40)))
    canvas.alpha_composite(body, (pad, pad))
    scale = width / canvas.width
    return canvas.resize((width, int(canvas.height * scale)), Image.LANCZOS)


# ---------------------------------------------------------------- DXF reading

def read_dxf(path):
    lines = Path(path).read_text().splitlines()
    pairs = [(lines[i].strip(), lines[i + 1]) for i in range(0, len(lines) - 1, 2)]
    ents, cur, in_ents = [], None, False
    for code, val in pairs:
        if code == '2' and val == 'ENTITIES':
            in_ents = True
            continue
        if not in_ents:
            continue
        if code == '0':
            if cur:
                ents.append(cur)
            cur = {'type': val} if val not in ('ENDSEC', 'EOF') else None
            if val == 'ENDSEC':
                break
        elif cur is not None:
            cur.setdefault(code, val)
    return ents


ACI = {'WALLS': (235, 235, 235), 'OPENINGS': (90, 220, 240), 'DIMENSIONS': (110, 215, 120),
       'TEXT': (255, 214, 90), 'STAIRS': (235, 120, 235)}


def cad_plan(dxf, out, W=1600, H=1150):
    ents = read_dxf(dxf)
    xs, ys = [], []
    for e in ents:
        for a, b in (('10', '20'), ('11', '21')):
            if a in e:
                xs.append(float(e[a]))
                ys.append(float(e[b]))
    minx, maxx, miny, maxy = min(xs), max(xs), min(ys), max(ys)
    S = 2
    pad = 90 * S
    s = min((W * S - 2 * pad) / (maxx - minx), (H * S - 2 * pad - 60 * S) / (maxy - miny))
    ox = (W * S - (maxx - minx) * s) / 2
    oy = (H * S - 60 * S - (maxy - miny) * s) / 2 + 60 * S

    def T(x, y):
        return (ox + (x - minx) * s, H * S - (oy + (y - miny) * s) + 60 * S)

    img = Image.new('RGB', (W * S, H * S), (33, 40, 48))
    d = ImageDraw.Draw(img)
    for gx in range(0, W * S, 40 * S):  # faint grid like model space
        d.line([(gx, 0), (gx, H * S)], fill=(40, 48, 57), width=1)
    for gy in range(0, H * S, 40 * S):
        d.line([(0, gy), (W * S, gy)], fill=(40, 48, 57), width=1)
    for e in ents:
        col = ACI.get(e.get('8', ''), (200, 200, 200))
        if e['type'] == 'LINE':
            w = 3 * S if e.get('8') == 'WALLS' else (2 * S if e.get('8') in ('OPENINGS', 'STAIRS') else S)
            d.line([T(float(e['10']), float(e['20'])), T(float(e['11']), float(e['21']))], fill=col, width=w)
        elif e['type'] == 'ARC':
            cx, cy, r = float(e['10']), float(e['20']), float(e['40'])
            a0, a1 = float(e['50']), float(e['51'])
            c = T(cx, cy)
            R = r * s
            d.arc([c[0] - R, c[1] - R, c[0] + R, c[1] + R], -a1, -a0, fill=col, width=2 * S)
    for e in ents:
        if e['type'] != 'TEXT':
            continue
        col = ACI.get(e.get('8', ''), (200, 200, 200))
        h = float(e['40']) * s
        f = font(FONT, max(10, int(h * 1.25)))
        txt = e.get('1', '')
        rot = float(e.get('50', '0'))
        tw = int(f.getlength(txt)) + 8
        tile = Image.new('RGBA', (tw, int(h * 2.2) + 8), (0, 0, 0, 0))
        ImageDraw.Draw(tile).text((4, tile.height - 4), txt, font=f, fill=col, anchor='ls')
        tile = tile.rotate(rot, expand=True, resample=Image.BICUBIC)
        x, y = T(float(e['10']), float(e['20']))
        # TEXT insertion point is the baseline start; rotate() keeps the centre.
        ang = math.radians(rot)
        cx = x + math.cos(ang) * tw / 2 - math.sin(ang) * (-h * 0.4)
        cy = y - math.sin(ang) * tw / 2 - math.cos(ang) * (h * 0.4)
        img.paste(tile, (int(cx - tile.width / 2), int(cy - tile.height / 2)), tile)
    # Title block strip.
    d.rectangle([0, 0, W * S, 56 * S], fill=(24, 30, 37))
    d.text((24 * S, 28 * S), 'Demo apartment  ·  home_2D_plan.dxf', font=font(FONT_B, 22 * S), fill=(235, 238, 245), anchor='lm')
    x = W * S - 24 * S
    for name in ['STAIRS', 'TEXT', 'DIMENSIONS', 'OPENINGS', 'WALLS']:
        f = font(FONT, 15 * S)
        tw = f.getlength(name)
        x -= tw
        d.text((x, 28 * S), name, font=f, fill=(200, 205, 215), anchor='lm')
        x -= 22 * S
        d.rectangle([x, 22 * S, x + 12 * S, 34 * S], fill=ACI[name])
        x -= 22 * S
    img.resize((W, H), Image.LANCZOS).save(out, optimize=True)


def clip_z(pts, zmax):
    out = []
    for i in range(len(pts)):
        a, b = pts[i], pts[(i + 1) % len(pts)]
        if a[2] <= zmax:
            out.append(a)
        if (a[2] <= zmax) != (b[2] <= zmax):
            t = (zmax - a[2]) / (b[2] - a[2])
            out.append(tuple(a[j] + (b[j] - a[j]) * t for j in range(3)))
    return out


def cad_3d(dxf, out, W=1600, H=1000):
    ents = [e for e in read_dxf(dxf) if e['type'] == '3DFACE' and e.get('8') != '3D_CEILING']
    cut = None
    faces = []
    for e in ents:
        pts = [(float(e[f'1{i}']), float(e[f'2{i}']), float(e[f'3{i}'])) for i in range(4)]
        pts = [p for k, p in enumerate(pts) if k == 0 or p != pts[k - 1]]
        if cut is None:
            unit = 1000.0 if max(abs(p[0]) for p in pts) > 100 else 1.0
            cut = 1.2 * unit  # dollhouse cut-away height
        if e.get('8') == '3D_WALLS':
            pts = clip_z(pts, cut)
            if len(pts) < 3:
                continue
        faces.append((e.get('8'), pts))
    allp = [p for _, ps in faces for p in ps]
    cx = (min(p[0] for p in allp) + max(p[0] for p in allp)) / 2
    cy = (min(p[1] for p in allp) + max(p[1] for p in allp)) / 2
    yaw, pitch = math.radians(-30), math.radians(55)

    def view(p):
        x, y, z = p[0] - cx, p[1] - cy, p[2]
        xr = x * math.cos(yaw) - y * math.sin(yaw)
        yr = x * math.sin(yaw) + y * math.cos(yaw)
        sx = xr
        sy = yr * math.cos(pitch) + z * math.sin(pitch)
        depth = yr * math.sin(pitch) - z * math.cos(pitch)
        return sx, sy, depth

    V = [(layer, [view(p) for p in ps], ps) for layer, ps in faces]
    sxs = [v[0] for _, vs, _ in V for v in vs]
    sys_ = [v[1] for _, vs, _ in V for v in vs]
    S = 2
    s = min((W * S * 0.86) / (max(sxs) - min(sxs)), (H * S * 0.8) / (max(sys_) - min(sys_)))
    ox = W * S / 2 - (max(sxs) + min(sxs)) / 2 * s
    oy = H * S / 2 + (max(sys_) + min(sys_)) / 2 * s + 30 * S
    img = Image.new('RGB', (W * S, H * S))
    d = ImageDraw.Draw(img)
    for yy in range(H * S):  # soft studio background
        t = yy / (H * S)
        d.line([(0, yy), (W * S, yy)], fill=(int(236 - 26 * t), int(240 - 24 * t), int(247 - 20 * t)))
    light = (0.4, -0.5, 0.77)
    base = {'3D_WALLS': (226, 224, 218), '3D_FLOOR': (196, 160, 118), '3D_STAIRS': (170, 122, 86)}
    # Floors first, then everything else far to near.
    V.sort(key=lambda f: (f[0] != '3D_FLOOR', -sum(v[2] for v in f[1]) / len(f[1])))
    for layer, vs, ps in V:
        if len(ps) < 3:
            continue
        a, b, c = ps[0], ps[1], ps[2]
        u = [b[i] - a[i] for i in range(3)]
        w = [c[i] - a[i] for i in range(3)]
        n = [u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2], u[0] * w[1] - u[1] * w[0]]
        ln = math.sqrt(sum(x * x for x in n)) or 1
        k = 0.62 + 0.38 * abs(sum(n[i] / ln * light[i] for i in range(3)))
        col = tuple(int(x * k) for x in base.get(layer, (200, 200, 200)))
        if len(vs) < 3:
            continue
        poly = [(ox + v[0] * s, oy - v[1] * s) for v in vs]
        d.polygon(poly, fill=col, outline=tuple(int(x * 0.72) for x in col))
    d.text((28 * S, 30 * S), 'home_3D_model.dxf  ·  cut-away view: walls with openings, floors, stairs',
           font=font(FONT_B, 20 * S), fill=(60, 66, 80), anchor='lm')
    img.resize((W, H), Image.LANCZOS).save(out, optimize=True)


# ---------------------------------------------------------------- banner

UB = '/usr/share/fonts/truetype/ubuntu/'


def ubuntu(weight, size):
    f = ImageFont.truetype(UB + 'Ubuntu[wdth,wght].ttf', size)
    f.set_variation_by_name(weight)
    return f


BAYER8 = [[0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26], [12, 44, 4, 36, 14, 46, 6, 38],
          [60, 28, 52, 20, 62, 30, 54, 22], [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25],
          [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21]]


def value_noise(seed):
    rnd = random.Random(seed)
    table = [rnd.random() for _ in range(256 * 256)]

    def at(ix, iy):
        return table[(ix & 255) * 256 + (iy & 255)]

    def n(x, y):
        ix, iy = math.floor(x), math.floor(y)
        fx, fy = x - ix, y - iy
        sx, sy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
        a = at(ix, iy) + (at(ix + 1, iy) - at(ix, iy)) * sx
        b = at(ix, iy + 1) + (at(ix + 1, iy + 1) - at(ix, iy + 1)) * sx
        return a + (b - a) * sy
    return n


def pixel_blast(W2, H2, px, color=(177, 158, 239), seed=3, scale=2.0, density=1.0, edge_fade=0.25):
    """Still frame in the style of React Bits "Pixel Blast": fbm noise clouds, Bayer-dithered into square pixels."""
    n = value_noise(seed)
    layer = Image.new('RGBA', (W2, H2), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    cols, rows = W2 // px, H2 // px
    aspect = W2 / H2
    dot = max(1, px - max(1, px // 3))  # small gap between pixels
    for j in range(rows):
        v = j / rows
        for i in range(cols):
            u = i / cols
            x, y = u * aspect * scale, v * scale
            f = 0.0
            amp, freq = 0.5, 1.0
            for _ in range(5):
                f += amp * n(x * freq + 11.3, y * freq + 7.1)
                amp *= 0.5
                freq *= 2.03
            f = (f - 0.5) * 3.2 + 0.5 * density - 0.38
            e = min(u, 1 - u, v, 1 - v)  # fade at the edges
            if edge_fade > 0:
                f *= min(1.0, e / edge_fade) ** 0.8
            f *= 0.45 + 0.75 * u  # brighter towards the right, where the screens are
            if f > (BAYER8[j % 8][i % 8] + 0.5) / 64:
                a = int(120 + 135 * min(1.0, f))
                d.rectangle([i * px, j * px, i * px + dot - 1, j * px + dot - 1], fill=color + (a,))
    return layer


def banner(out, W=750, H=422, S=2):
    """Social-card style header, 750 x 422 (drawn at 2x), on a Pixel Blast background (pixel size 2)."""
    W2, H2 = W * S, H * S
    img = Image.new('RGBA', (W2, H2), (10, 22, 44, 255))
    blast = pixel_blast(W2, H2, px=2 * S, seed=21, color=(59, 130, 246))
    img.alpha_composite(blast.filter(ImageFilter.GaussianBlur(6 * S)))  # faint glow
    img.alpha_composite(blast)
    # Keep the text side calm.
    fade = Image.new('RGBA', (W2, H2), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fade)
    for x in range(int(W2 * 0.55)):
        fd.line([(x, 0), (x, H2)], fill=(10, 22, 44, int(225 * (1 - x / (W2 * 0.55)) ** 1.1)))
    img.alpha_composite(fade)

    # App screens on the right: home plan behind, live scan in front.
    back = phone('home', width=int(178 * S))
    front = phone('scan_floor', width=int(178 * S))
    img.alpha_composite(back, (int(W2 * 0.565), int(H2 * 0.115)))
    img.alpha_composite(front, (int(W2 * 0.705), int(H2 * 0.04)))

    d = ImageDraw.Draw(img)
    x0 = 40 * S
    # Badge.
    bf = ubuntu('Bold', 11 * S)
    badge = 'OPEN SOURCE  ·  ANDROID'
    tw = bf.getlength(badge)
    d.rounded_rectangle([x0, 58 * S, x0 + tw + 22 * S, 80 * S], radius=11 * S, fill=(37, 99, 235))
    d.text((x0 + 11 * S, 69 * S), badge, font=bf, fill=(255, 255, 255), anchor='lm')
    # Headline.
    hf = ubuntu('Bold', 33 * S)
    for i, line in enumerate(['Scan a room with', 'your phone, get', 'AutoCAD plans']):
        d.text((x0, (98 + i * 40) * S), line, font=hf, fill=(255, 255, 255))
    sf = ubuntu('Regular', 14 * S)
    for i, line in enumerate(['Live AR scanning, room checks, one joined home.',
                              '2D + 3D DXF and a sizes PDF, ready for CAD.']):
        d.text((x0, (232 + i * 21) * S), line, font=sf, fill=(191, 203, 224))
    mf = font(UB + 'UbuntuMono-R.ttf', 14 * S)
    d.text((x0, 352 * S), 'github.com/AbdulrahmanAlkhawwam/scan2cad', font=mf, fill=(96, 165, 250))
    cf = ubuntu('Regular', 11 * S)
    d.text((x0, 378 * S), 'Flutter · ARCore · free APK in Releases', font=cf, fill=(140, 155, 182))
    img.convert('RGB').resize((W * S, H * S), Image.LANCZOS).save(out, optimize=True)


def main():
    for n in ['home', 'home3d', 'home_draft', 'settings', 'scan_floor', 'scan_window',
              'plan_view', 'plan_edit', 'view3d', 'checks',
              'home_ar', 'scan_floor_ar', 'checks_ar', 'settings_ar']:
        phone(n).save(OUT / f'screen_{n}.png', optimize=True)
    cad_plan(SHOTS / 'demo_home_2D_plan.dxf', OUT / 'cad_plan.png')
    cad_3d(SHOTS / 'demo_home_3D_model.dxf', OUT / 'cad_3d.png')
    subprocess.run(['pdftoppm', '-r', '80', '-png', '-f', '1', '-l', '1', '-singlefile',
                    str(SHOTS / 'demo_sizes.pdf'), str(SHOTS / 'pdf_page')], check=True)
    pg = Image.open(SHOTS / 'pdf_page.png').convert('RGBA')
    pad = 40
    c = Image.new('RGBA', (pg.width + 2 * pad, pg.height + 2 * pad), (0, 0, 0, 0))
    sh = Image.new('RGBA', c.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rectangle([pad + 6, pad + 12, pad + pg.width + 6, pad + pg.height + 12], fill=(0, 0, 0, 90))
    c.alpha_composite(sh.filter(ImageFilter.GaussianBlur(14)))
    c.alpha_composite(pg, (pad, pad))
    c.save(OUT / 'pdf_report.png', optimize=True)
    banner(OUT / 'banner.png')


if __name__ == '__main__':
    main()
