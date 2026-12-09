"""Builds assets/models/door_window.onnx for Room Scan CAD.

1. Downloads Ultralytics YOLOv8n trained on Open Images V7 (600 classes).
2. Exports it to ONNX (640x640 input).
3. Trims the output to 6 rows: cx, cy, w, h, Door score, Window score,
   so the phone decodes 6 x 8400 values instead of 604 x 8400.

Licence: Ultralytics models are AGPL-3.0 (or an Ultralytics Enterprise licence).

Usage:  python export_door_window_model.py <work_dir> <output.onnx>
"""
import json
import shutil
import sys
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper
from ultralytics import YOLO

work = Path(sys.argv[1]).resolve()
out_path = Path(sys.argv[2]).resolve()
work.mkdir(parents=True, exist_ok=True)

model = YOLO(str(work / "yolov8n-oiv7.pt"))  # downloads from Ultralytics GitHub assets
names = model.names
door = next(i for i, n in names.items() if n == "Door")
window = next(i for i, n in names.items() if n == "Window")
print("classes:", len(names), "Door =", door, "Window =", window)

onnx_file = Path(model.export(format="onnx", imgsz=640, opset=17, simplify=True, dynamic=False))

m = onnx.load(str(onnx_file))
g = m.graph
old_out = g.output[0]
idx = helper.make_tensor("keep_rows", TensorProto.INT64, [6], [0, 1, 2, 3, 4 + door, 4 + window])
g.initializer.append(idx)
g.node.append(helper.make_node("Gather", [old_out.name, "keep_rows"], ["dets"], axis=1))
n_anchors = old_out.type.tensor_type.shape.dim[2].dim_value
del g.output[:]
g.output.append(helper.make_tensor_value_info("dets", TensorProto.FLOAT, [1, 6, n_anchors]))
m.metadata_props.append(onnx.StringStringEntryProto(key="roomscan_classes", value=json.dumps(["door", "window"])))
onnx.checker.check_model(m)
out_path.parent.mkdir(parents=True, exist_ok=True)
onnx.save(m, str(out_path))
print("saved", out_path, f"{out_path.stat().st_size / 1e6:.1f} MB", "anchors", n_anchors)
shutil.copy(onnx_file, work / "full_600_classes.onnx")
