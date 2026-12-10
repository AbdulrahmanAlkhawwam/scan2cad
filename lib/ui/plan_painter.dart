import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/geometry.dart';
// Prefixed: `tr` is also the plan-to-screen mapping in paint().
import '../core/i18n.dart' as i18n;
import '../core/models.dart';

/// Fits plan coordinates (metres, Y up) into a canvas (pixels, Y down).
class PlanFit {
  final double minX, minY, s, ox, oy, height;
  PlanFit._(this.minX, this.minY, this.s, this.ox, this.oy, this.height);

  factory PlanFit(List<Vec2> points, Size size, {double pad = 28}) {
    final minX = points.map((p) => p.x).reduce(math.min);
    final maxX = points.map((p) => p.x).reduce(math.max);
    final minY = points.map((p) => p.y).reduce(math.min);
    final maxY = points.map((p) => p.y).reduce(math.max);
    final s = math.min(
      (size.width - 2 * pad) / math.max(maxX - minX, 0.5),
      (size.height - 2 * pad) / math.max(maxY - minY, 0.5),
    );
    return PlanFit._(
      minX,
      minY,
      s,
      (size.width - (maxX - minX) * s) / 2,
      (size.height - (maxY - minY) * s) / 2,
      size.height,
    );
  }

  Offset call(Vec2 p) =>
      Offset(ox + (p.x - minX) * s, height - (oy + (p.y - minY) * s));
}

String cornerLabel(int i) =>
    String.fromCharCode(65 + i % 26) + (i >= 26 ? '${i ~/ 26}' : '');

/// Draws a room plan (top view) fitted to the canvas, with wall lengths.
class PlanPainter extends CustomPainter {
  final List<Vec2> points;
  final bool closed;
  final List<PlacedOpening> openings;
  final bool showLengths;
  final bool showLabels;

  /// Final corner indices that have a camera photo (drawn as camera badges).
  final Set<int> photoCorners;
  final int? selectedCorner;

  /// Point quality per corner: 0 good (green), 1 weak (orange), 2 poor (red).
  final Map<int, int> cornerLevels;

  /// Problem highlights from the checks (red halo on corners, red band on walls).
  final Set<int> highlightCorners;
  final Set<int> highlightWalls;
  final Color highlightColor;

  /// Stair tread outlines (plan coordinates) to draw.
  final List<List<Vec2>> stairs;
  final Color color;
  final bool showCorners;

  /// Other rooms drawn faintly in the same coordinates (scan mini-map).
  final List<List<Vec2>> others;

  PlanPainter({
    this.others = const [],
    required this.points,
    this.closed = true,
    this.openings = const [],
    this.showLengths = true,
    this.showLabels = false,
    this.photoCorners = const {},
    this.selectedCorner,
    this.cornerLevels = const {},
    this.highlightCorners = const {},
    this.highlightWalls = const {},
    this.highlightColor = Colors.red,
    this.stairs = const [],
    this.color = Colors.black,
    this.showCorners = true,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    // Thumbnails (room cards) need a small margin and thinner lines.
    final small = size.shortestSide < 120;
    final all = others.isEmpty
        ? points
        : [...points, for (final o in others) ...o];
    final tr = small ? PlanFit(all, size, pad: 3) : PlanFit(all, size);
    if (others.isNotEmpty) {
      final ghost = Paint()..color = Colors.grey.withValues(alpha: 0.25);
      final edge = Paint()
        ..color = Colors.grey
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke;
      for (final o in others) {
        if (o.length < 3) continue;
        final path = Path()..addPolygon([for (final v in o) tr(v)], true);
        canvas.drawPath(path, ghost);
        canvas.drawPath(path, edge);
      }
    }

    final wall = Paint()
      ..color = color
      ..strokeWidth = small ? 2 : 3
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final path = Path()..moveTo(tr(points.first).dx, tr(points.first).dy);
    for (final p in points.skip(1)) {
      path.lineTo(tr(p).dx, tr(p).dy);
    }
    if (closed) path.close();
    final hw = Paint()
      ..color = highlightColor.withValues(alpha: 0.45)
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    for (final i in highlightWalls) {
      if (i >= points.length) continue;
      canvas.drawLine(tr(points[i]), tr(points[(i + 1) % points.length]), hw);
    }
    canvas.drawPath(path, wall);
    final st = Paint()
      ..color = Colors.purple
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    for (final t in stairs) {
      canvas.drawPath(Path()..addPolygon([for (final v in t) tr(v)], true), st);
    }

    final op = Paint()
      ..color = Colors.blue
      ..strokeWidth = 6;
    final door = Paint()
      ..color = Colors.brown
      ..strokeWidth = 6;
    for (final o in openings) {
      final a = points[o.wall], b = points[(o.wall + 1) % points.length];
      final u = (b - a).unit;
      canvas.drawLine(
        tr(a + u * o.start),
        tr(a + u * o.end),
        o.opening.type == OpeningType.door ? door : op,
      );
    }

    for (var i = 0; i < (showCorners ? points.length : 0); i++) {
      final c = tr(points[i]);
      final selected = i == selectedCorner;
      final lvlColor = switch (cornerLevels[i]) {
        0 => Colors.green.shade600,
        1 => Colors.orange.shade700,
        2 => Colors.red.shade700,
        _ => Colors.red,
      };
      if (highlightCorners.contains(i)) {
        canvas.drawCircle(
          c,
          15,
          Paint()
            ..color = highlightColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
      }
      if (selected)
        canvas.drawCircle(
          c,
          11,
          Paint()..color = Colors.blue.withValues(alpha: 0.35),
        );
      canvas.drawCircle(
        c,
        selected ? 7 : 5,
        Paint()..color = selected ? Colors.blue : lvlColor,
      );
      if (photoCorners.contains(i)) {
        canvas.drawCircle(
          c + const Offset(12, -12),
          9,
          Paint()..color = Colors.indigo,
        );
        final icon = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(Icons.photo_camera.codePoint),
            style: TextStyle(
              fontFamily: Icons.photo_camera.fontFamily,
              fontSize: 12,
              color: Colors.white,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        icon.paint(
          canvas,
          c + const Offset(12, -12) - Offset(icon.width / 2, icon.height / 2),
        );
      }
      if (showLabels) {
        _text(
          canvas,
          cornerLabel(i),
          c + const Offset(-14, 6),
          Colors.red.shade800,
          12,
        );
      }
    }

    if (!showLengths) return;
    final edges = closed ? points.length : points.length - 1;
    for (var i = 0; i < edges; i++) {
      final a = points[i], b = points[(i + 1) % points.length];
      final len = (b - a).length;
      if (len < 0.05) continue;
      final out = (b - a).unit.rightNormal;
      final mid = tr((a + b) * 0.5) + Offset(out.x * 16, -out.y * 16);
      _text(
        canvas,
        i18n.tr('{0} m', [len.toStringAsFixed(2)]),
        mid,
        color,
        11,
        center: true,
        bg: Colors.white70,
      );
    }
  }

  void _text(
    Canvas canvas,
    String s,
    Offset at,
    Color c,
    double size, {
    bool center = false,
    Color? bg,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontFamilyFallback: ['DejaVu'],
          color: c,
          fontSize: size,
          backgroundColor: bg,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center ? at - Offset(tp.width / 2, tp.height / 2) : at);
  }

  @override
  bool shouldRepaint(covariant PlanPainter old) => true;
}
