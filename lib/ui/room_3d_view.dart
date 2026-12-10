import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/geometry.dart';
import '../core/models.dart';

/// Interactive 3D preview of one room: drag to orbit, pinch to zoom.
/// Walls are drawn with their door / window holes, painter's-algorithm sorted.
class Room3DView extends StatefulWidget {
  final Room room;
  const Room3DView({super.key, required this.room});

  @override
  State<Room3DView> createState() => _Room3DViewState();
}

class _Room3DViewState extends State<Room3DView> {
  double _yaw = -0.7, _pitch = 0.6, _zoom = 1, _startZoom = 1;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onScaleStart: (_) => _startZoom = _zoom,
      onScaleUpdate: (d) => setState(() {
        if (d.pointerCount == 1) {
          _yaw += d.focalPointDelta.dx * 0.01;
          _pitch = (_pitch + d.focalPointDelta.dy * 0.01).clamp(0.05, 1.45);
        } else {
          _zoom = (_startZoom * d.scale).clamp(0.4, 4.0);
        }
      }),
      child: CustomPaint(
        painter: _Room3DPainter(widget.room, _yaw, _pitch, _zoom),
        size: Size.infinite,
      ),
    );
  }
}

class _Quad {
  final List<List<double>> pts; // 3D (x, y-plan, z-up)
  final Color fill;
  final Color stroke;
  _Quad(this.pts, this.fill, this.stroke);
}

class _Room3DPainter extends CustomPainter {
  final Room room;
  final double yaw, pitch, zoom;
  _Room3DPainter(this.room, this.yaw, this.pitch, this.zoom);

  @override
  void paint(Canvas canvas, Size size) {
    final pts = room.points;
    if (pts.length < 3) return;
    final h = room.height;
    final c = centroid(pts);
    final ops = room.placedOpenings;

    final quads = <_Quad>[];
    final floor = [
      for (final p in pts) [p.x - c.x, p.y - c.y, 0.0],
    ];

    for (var i = 0; i < pts.length; i++) {
      final a = pts[i] - c, b = pts[(i + 1) % pts.length] - c;
      final u = (b - a).unit;
      final len = (b - a).length;
      List<double> at(double s, double z) => [a.x + u.x * s, a.y + u.y * s, z];
      void quad(double s0, double s1, double z0, double z1, Color fill) {
        if (s1 - s0 < 1e-4 || z1 - z0 < 1e-4) return;
        quads.add(
          _Quad(
            [at(s0, z0), at(s1, z0), at(s1, z1), at(s0, z1)],
            fill,
            Colors.black54,
          ),
        );
      }

      const wall = Color(0xCCB0BEC5);
      final mine = ops.where((o) => o.wall == i).toList()
        ..sort((x, y) => x.start.compareTo(y.start));
      var cur = 0.0;
      for (final o in mine) {
        quad(cur, o.start, 0, h, wall);
        quad(o.start, o.end, 0, o.bottom, wall);
        quad(o.start, o.end, o.top, h, wall);
        // Glass / door leaf, closed, slightly tinted.
        quads.add(
          _Quad(
            [
              at(o.start, o.bottom),
              at(o.end, o.bottom),
              at(o.end, o.top),
              at(o.start, o.top),
            ],
            o.opening.type == OpeningType.window
                ? const Color(0x5539A0E0)
                : const Color(0xAA8D6E63),
            o.opening.type == OpeningType.window ? Colors.blue : Colors.brown,
          ),
        );
        cur = o.end;
      }
      quad(cur, len, 0, h, wall);
    }

    for (final g in room.stairGeometries) {
      for (var i = 0; i < g.count; i++) {
        final t = [for (final p in g.tread(i)) p - c];
        final z0 = i == 0 ? 0.0 : g.heights[i - 1];
        final z1 = g.heights[i];
        List<double> p3(Vec2 v, double z) => [v.x, v.y, z];
        const step = Color(0xFFD7CCC8);
        quads.add(
          _Quad(
            [p3(t[0], z1), p3(t[1], z1), p3(t[2], z1), p3(t[3], z1)],
            step,
            Colors.brown,
          ),
        );
        quads.add(
          _Quad(
            [p3(t[0], z0), p3(t[1], z0), p3(t[1], z1), p3(t[0], z1)],
            const Color(0xFFBCAAA4),
            Colors.brown,
          ),
        );
        quads.add(
          _Quad(
            [p3(t[0], 0), p3(t[3], 0), p3(t[3], z1), p3(t[0], z1)],
            const Color(0xFFA1887F),
            Colors.brown,
          ),
        );
        quads.add(
          _Quad(
            [p3(t[1], 0), p3(t[2], 0), p3(t[2], z1), p3(t[1], z1)],
            const Color(0xFFA1887F),
            Colors.brown,
          ),
        );
      }
    }

    // Camera: orbit around the centre.
    final extent = pts.map((p) => (p - c).length).reduce(math.max) + h;
    final scale = math.min(size.width, size.height) / (extent * 1.55) * zoom;
    final cy = math.cos(yaw),
        sy = math.sin(yaw),
        cp = math.cos(pitch),
        sp = math.sin(pitch);
    // Returns (screenX, screenY, depth).
    List<double> proj(List<double> p) {
      final x1 = p[0] * cy - p[1] * sy;
      final y1 = p[0] * sy + p[1] * cy;
      final z = p[2] - h / 2;
      final yv = y1 * cp - z * sp; // depth axis
      final zv = y1 * sp + z * cp; // up on screen
      return [size.width / 2 + x1 * scale, size.height / 2 - zv * scale, yv];
    }

    // Floor first (always behind).
    final fp = Path();
    for (var i = 0; i < floor.length; i++) {
      final q = proj(floor[i]);
      i == 0 ? fp.moveTo(q[0], q[1]) : fp.lineTo(q[0], q[1]);
    }
    fp.close();
    canvas.drawPath(fp, Paint()..color = const Color(0xFFEFE6D8));
    canvas.drawPath(
      fp,
      Paint()
        ..color = Colors.black87
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Far to near.
    final projected =
        [
          for (final q in quads) (q, [for (final p in q.pts) proj(p)]),
        ]..sort((a, b) {
          double depth(List<List<double>> v) =>
              v.map((e) => e[2]).reduce((x, y) => x + y) / v.length;
          return depth(b.$2).compareTo(depth(a.$2));
        });

    for (final (q, v) in projected) {
      final path = Path()..moveTo(v[0][0], v[0][1]);
      for (final p in v.skip(1)) {
        path.lineTo(p[0], p[1]);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = q.fill);
      canvas.drawPath(
        path,
        Paint()
          ..color = q.stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    final tp = TextPainter(
      text: TextSpan(
        text:
            '${room.name}  ·  H ${h.toStringAsFixed(2)} m  ·  drag to rotate, pinch to zoom',
        style: const TextStyle(
          fontFamily: 'Roboto',
          color: Colors.black54,
          fontSize: 12,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width - 16);
    // No caption in small previews (scan mini-map).
    if (size.width >= 200) tp.paint(canvas, const Offset(8, 8));
  }

  @override
  bool shouldRepaint(covariant _Room3DPainter old) => true;
}
