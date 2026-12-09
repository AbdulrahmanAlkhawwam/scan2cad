"""Runs door_window.onnx on photos exactly like the phone does (letterbox to
640, RGB/255, NCHW, threshold, NMS) and writes annotated copies.

Usage:  python check_door_window_model.py <model.onnx> <out_dir> <image> [<image> ...]
"""
import sys
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image, ImageDraw

model, out_dir, images = sys.argv[1], Path(sys.argv[2]), sys.argv[3:]
out_dir.mkdir(parents=True, exist_ok=True)
sess = ort.InferenceSession(model, providers=["CPUExecutionProvider"])
name = sess.get_inputs()[0].name
S = sess.get_inputs()[0].shape[2]


def iou(a, b):
    iw = max(0, min(a[2], b[2]) - max(a[0], b[0]))
    ih = max(0, min(a[3], b[3]) - max(a[1], b[1]))
    inter = iw * ih
    u = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / u if u > 0 else 0


for path in images:
    img = Image.open(path).convert("RGB")
    w, h = img.size
    scale = min(S / w, S / h)
    nw, nh = int(w * scale), int(h * scale)
    px, py = (S - nw) // 2, (S - nh) // 2
    canvas = Image.new("RGB", (S, S), (114, 114, 114))
    canvas.paste(img.resize((nw, nh)), (px, py))
    x = (np.asarray(canvas, dtype=np.float32) / 255.0).transpose(2, 0, 1)[None]
    out = sess.run(None, {name: x})[0][0]  # [6, N]
    dets = []
    for i in range(out.shape[1]):
        d, wi = out[4, i], out[5, i]
        cls, score = (0, d) if d >= wi else (1, wi)
        if score < 0.35:
            continue
        cx, cy, bw, bh = out[:4, i]
        dets.append([(cx - bw / 2 - px) / scale, (cy - bh / 2 - py) / scale,
                     (cx + bw / 2 - px) / scale, (cy + bh / 2 - py) / scale, float(score), cls])
    dets.sort(key=lambda d: -d[4])
    keep = []
    for d in dets:
        if all(k[5] != d[5] or iou(k, d) <= 0.5 for k in keep):
            keep.append(d)
    draw = ImageDraw.Draw(img)
    for d in keep:
        color = (255, 110, 40) if d[5] == 0 else (60, 170, 255)
        draw.rectangle(d[:4], outline=color, width=max(3, w // 200))
        draw.text((d[0] + 5, d[1] + 5), f"{'door' if d[5] == 0 else 'window'} {d[4]:.2f}", fill=color)
    print(Path(path).name, [(("door" if d[5] == 0 else "window"), round(d[4], 2)) for d in keep])
    img.save(out_dir / (Path(path).stem + "_det.jpg"))
