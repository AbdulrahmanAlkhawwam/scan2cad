"""Render grey test pictures of a room for CornerFinder.kt.

Writes <out>/NNN.pgm and <out>/cases.txt with one line per picture:
  file kind aimX aimY upX upY gtX gtY
kind: corner (a wall/floor corner is near the aim, gt = its pixel),
      none (no corner near the aim), rug (a rug corner on the floor).

Usage: python render.py OUT_DIR [count]
"""
import math
import os
import sys

import numpy as np

W, H, F = 640, 480, 480.0
ROOM = (4.0, 2.7, 3.5)  # x, y (height), z


def look_at(eye, target):
    fwd = target - eye
    fwd /= np.linalg.norm(fwd)
    right = np.cross(fwd, [0, 1, 0])
    right /= np.linalg.norm(right)
    up = np.cross(right, fwd)
    return right, up, fwd


def project(p, eye, basis):
    r, u, f = basis
    d = p - eye
    z = d @ f
    return np.array([W / 2 + F * (d @ r) / z, H / 2 - F * (d @ u) / z])


def render(eye, basis, rng, floor_kind, rug, walls):
    r, u, f = basis
    xs, ys = np.meshgrid(np.arange(W) - W / 2 + 0.5, np.arange(H) - H / 2 + 0.5)
    d = (f[None, None] * F + r[None, None] * xs[..., None] - u[None, None] * ys[..., None])
    d /= np.linalg.norm(d, axis=-1, keepdims=True)
    t = np.full((H, W), np.inf)
    surf = np.zeros((H, W), int)
    for axis, val, sid in [(0, 0, 1), (0, ROOM[0], 2), (1, 0, 0), (1, ROOM[1], 5), (2, 0, 3), (2, ROOM[2], 4)]:
        with np.errstate(divide='ignore', invalid='ignore'):
            tt = (val - eye[axis]) / d[..., axis]
        ok = (tt > 0) & (tt < t)
        t = np.where(ok, tt, t)
        surf = np.where(ok, sid, surf)
    p = eye[None, None] + d * t[..., None]
    img = np.zeros((H, W))
    img[surf == 1] = walls[0]
    img[surf == 3] = walls[1]
    img[surf == 2] = walls[2]
    img[surf == 4] = walls[2] - 6
    img[surf == 5] = 228
    fl = surf == 0
    if floor_kind == 'wood':
        tex = 128 + 14 * np.sin(p[..., 0] * 9 + 2 * np.sin(p[..., 2] * 3)) + 8 * ((p[..., 2] * 6.5) % 1 < 0.03)
    elif floor_kind == 'tiles':
        tex = 165 - 55 * (((p[..., 0] % 0.6) < 0.012) | ((p[..., 2] % 0.6) < 0.012))
    else:
        tex = np.full((H, W), 150.0)
    img[fl] = tex[fl]
    if rug is not None:
        x0, z0, x1, z1 = rug
        on = fl & (p[..., 0] > x0) & (p[..., 0] < x1) & (p[..., 2] > z0) & (p[..., 2] < z1)
        img[on] = 95
    # Baseboard on the walls.
    wall = (surf >= 1) & (surf <= 4)
    img[wall & (p[..., 1] < 0.08)] = 236
    # Light fall-off and a soft shadow near the corner.
    dist = np.linalg.norm(p - eye[None, None], axis=-1)
    img *= 1 - 0.05 * dist
    img *= 1 - 0.10 * np.exp(-(p[..., 0] ** 2 + p[..., 2] ** 2) / 0.5)
    img += rng.normal(0, 3.5, img.shape)
    # Camera blur.
    k = np.array([1, 4, 6, 4, 1]) / 16
    img = np.apply_along_axis(lambda v: np.convolve(v, k, 'same'), 1, img)
    img = np.apply_along_axis(lambda v: np.convolve(v, k, 'same'), 0, img)
    return np.clip(img, 0, 255).astype(np.uint8)


def main():
    out = sys.argv[1]
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 60
    os.makedirs(out, exist_ok=True)
    rng = np.random.default_rng(7)
    lines = []
    for i in range(n):
        kind = ['corner', 'corner', 'corner', 'none', 'rug'][i % 5]
        floor_kind = ['wood', 'tiles', 'plain'][i % 3]
        walls = [rng.uniform(178, 205), rng.uniform(170, 200), rng.uniform(180, 200)]
        if kind == 'corner':
            ang = rng.uniform(15, 75) * math.pi / 180
            dist = rng.uniform(1.1, 2.6)
            eye = np.array([dist * math.cos(ang), rng.uniform(1.1, 1.6), dist * math.sin(ang)])
            target = np.array([0.0, 0.0, 0.0]) + rng.uniform(-0.12, 0.12, 3) * [1, 0, 1]
            gt3 = np.array([0.0, 0.0, 0.0])
            rug = None
        elif kind == 'none':
            # Aim at the wall/floor line in the middle of a wall.
            eye = np.array([rng.uniform(1.2, 2.8), rng.uniform(1.1, 1.6), rng.uniform(1.2, 2.5)])
            target = np.array([rng.uniform(1.4, 2.6), 0.0, 0.0])
            gt3 = None
            rug = None
        else:
            eye = np.array([rng.uniform(2.0, 3.0), rng.uniform(1.1, 1.6), rng.uniform(1.8, 2.8)])
            rug = (1.0, 0.8, 2.2, 1.6)
            target = np.array([1.0, 0.0, 0.8])
            gt3 = None
        basis = look_at(eye, target)
        img = render(eye, basis, rng, floor_kind, rug, walls)
        aim = project(target, eye, basis)
        up = project(target + [0, 0.3, 0], eye, basis) - aim
        gt = project(gt3, eye, basis) if gt3 is not None else (-1, -1)
        rot = i % 2 == 1  # portrait phone: the sensor image is rotated 90 degrees
        if rot:
            img = np.rot90(img)  # counter-clockwise: (x, y) -> (y, W-1-x)
            def rp(v):
                return np.array([v[1], W - 1 - v[0]])
            aim = rp(aim)
            up = np.array([up[1], -up[0]])
            if gt3 is not None:
                gt = rp(gt)
        h, w = img.shape
        name = f'{i:03d}.pgm'
        with open(os.path.join(out, name), 'wb') as fh:
            fh.write(f'P5 {w} {h} 255\n'.encode())
            fh.write(np.ascontiguousarray(img).tobytes())
        lines.append(f'{name} {kind} {aim[0]:.1f} {aim[1]:.1f} {up[0]:.3f} {up[1]:.3f} {gt[0]:.1f} {gt[1]:.1f} {floor_kind}')
    with open(os.path.join(out, 'cases.txt'), 'w') as fh:
        fh.write('\n'.join(lines) + '\n')


if __name__ == '__main__':
    main()
