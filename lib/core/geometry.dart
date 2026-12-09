import 'dart:math' as math;

import 'models.dart';

double signedArea(List<Vec2> p) {
  var s = 0.0;
  for (var i = 0; i < p.length; i++) {
    s += p[i].cross(p[(i + 1) % p.length]);
  }
  return s / 2;
}

double polygonArea(List<Vec2> p) => signedArea(p).abs();

List<double> wallLengthsOf(List<Vec2> p) => [
  for (var i = 0; i < p.length; i++) (p[(i + 1) % p.length] - p[i]).length,
];

double polygonPerimeter(List<Vec2> p) =>
    p.length < 2 ? 0 : wallLengthsOf(p).fold(0.0, (a, b) => a + b);

List<Vec2> ensureCcw(List<Vec2> p) =>
    signedArea(p) < 0 ? p.reversed.toList() : List.of(p);

Vec2 centroid(List<Vec2> p) {
  final a = signedArea(p);
  if (a.abs() < 1e-9) {
    final s = p.fold(const Vec2(0, 0), (acc, v) => acc + v);
    return s * (1 / p.length);
  }
  var cx = 0.0, cy = 0.0;
  for (var i = 0; i < p.length; i++) {
    final c = p[i].cross(p[(i + 1) % p.length]);
    cx += (p[i].x + p[(i + 1) % p.length].x) * c;
    cy += (p[i].y + p[(i + 1) % p.length].y) * c;
  }
  return Vec2(cx / (6 * a), cy / (6 * a));
}

/// Intersection of line (p, dir d) and line (q, dir e). Null if parallel.
Vec2? lineIntersect(Vec2 p, Vec2 d, Vec2 q, Vec2 e) {
  final den = d.cross(e);
  if (den.abs() < 1e-9) return null;
  final t = (q - p).cross(e) / den;
  return p + d * t;
}

/// Snaps edges that are within [tolDeg] of the main axis (the longest wall)
/// or its perpendicular to exact 0°/90°, then rebuilds corners as the
/// intersections of consecutive walls. Edges far from the grid stay as measured.
List<Vec2> regularizePolygon(List<Vec2> p, {double tolDeg = 12}) {
  final n = p.length;
  final tol = tolDeg * math.pi / 180;
  var longest = 0;
  for (var i = 1; i < n; i++) {
    if ((p[(i + 1) % n] - p[i]).length >
        (p[(longest + 1) % n] - p[longest]).length) {
      longest = i;
    }
  }
  final ref = (p[(longest + 1) % n] - p[longest]).angle;

  final mids = <Vec2>[];
  final dirs = <Vec2>[];
  for (var i = 0; i < n; i++) {
    final a = p[i], b = p[(i + 1) % n];
    final d = b - a;
    var ang = d.angle;
    final rel = ang - ref;
    final k = (rel / (math.pi / 2)).round();
    final snapped = ref + k * math.pi / 2;
    if ((rel - k * math.pi / 2).abs() <= tol) ang = snapped;
    mids.add((a + b) * 0.5);
    dirs.add(Vec2(math.cos(ang), math.sin(ang)));
  }

  final out = <Vec2>[];
  for (var i = 0; i < n; i++) {
    final prev = (i - 1 + n) % n;
    out.add(lineIntersect(mids[prev], dirs[prev], mids[i], dirs[i]) ?? p[i]);
  }
  return out;
}

/// Rotation that puts the longest wall along the X axis (clean CAD drawing).
double alignAngle(List<Vec2> p) {
  if (p.length < 2) return 0;
  var best = 0;
  for (var i = 1; i < p.length; i++) {
    if ((p[(i + 1) % p.length] - p[i]).length >
        (p[(best + 1) % p.length] - p[best]).length) {
      best = i;
    }
  }
  final ang = (p[(best + 1) % p.length] - p[best]).angle;
  // Smallest rotation that makes that wall horizontal or vertical.
  final k = (ang / (math.pi / 2)).round();
  return k * math.pi / 2 - ang;
}

/// Offsets a CCW polygon outward by [d] (mitred corners).
List<Vec2> offsetPolygon(List<Vec2> p, double d) {
  final n = p.length;
  final out = <Vec2>[];
  for (var i = 0; i < n; i++) {
    final prev = (i - 1 + n) % n;
    final d0 = (p[i] - p[prev]).unit, d1 = (p[(i + 1) % n] - p[i]).unit;
    final a = p[prev] + d0.rightNormal * d;
    final b = p[i] + d1.rightNormal * d;
    out.add(lineIntersect(a, d0, b, d1) ?? p[i] + d1.rightNormal * d);
  }
  return out;
}

/// Ear-clipping triangulation of a simple CCW polygon. Returns index triples.
List<List<int>> triangulate(List<Vec2> p) {
  final idx = List<int>.generate(p.length, (i) => i);
  final tris = <List<int>>[];
  bool inside(Vec2 q, Vec2 a, Vec2 b, Vec2 c) =>
      (b - a).cross(q - a) >= 0 &&
      (c - b).cross(q - b) >= 0 &&
      (a - c).cross(q - c) >= 0;
  var guard = 0;
  while (idx.length > 3 && guard++ < 10000) {
    var clipped = false;
    for (var i = 0; i < idx.length; i++) {
      final ia = idx[(i - 1 + idx.length) % idx.length],
          ib = idx[i],
          ic = idx[(i + 1) % idx.length];
      final a = p[ia], b = p[ib], c = p[ic];
      if ((b - a).cross(c - b) <= 1e-12) continue; // reflex
      final ear = !idx.any(
        (j) => j != ia && j != ib && j != ic && inside(p[j], a, b, c),
      );
      if (ear) {
        tris.add([ia, ib, ic]);
        idx.removeAt(i);
        clipped = true;
        break;
      }
    }
    if (!clipped) break;
  }
  if (idx.length == 3) tris.add(List.of(idx));
  return tris;
}

/// An opening resolved onto a wall: distances [start, end] from the wall start.
class PlacedOpening {
  final Opening opening;
  final int wall;
  final double start, end, bottom, top;
  PlacedOpening(
    this.opening,
    this.wall,
    this.start,
    this.end,
    this.bottom,
    this.top,
  );
}

List<PlacedOpening> placeOpenings(List<Vec2> poly, List<Opening> openings) {
  final n = poly.length;
  if (n < 3) return [];
  final result = <PlacedOpening>[];
  for (final o in openings) {
    final mid = (o.a + o.b) * 0.5;
    var best = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < n; i++) {
      final a = poly[i], b = poly[(i + 1) % n];
      final u = (b - a).unit;
      final t = (mid - a).dot(u).clamp(0.0, (b - a).length);
      final dist = (mid - (a + u * t)).length;
      if (dist < bestDist) {
        bestDist = dist;
        best = i;
      }
    }
    final a = poly[best], b = poly[(best + 1) % n];
    final len = (b - a).length;
    final u = (b - a).unit;
    var s = (o.a - a).dot(u), e = (o.b - a).dot(u);
    if (s > e) {
      final t = s;
      s = e;
      e = t;
    }
    s = s.clamp(0.0, len);
    e = e.clamp(0.0, len);
    if (e - s < 0.05) continue;
    result.add(PlacedOpening(o, best, s, e, o.bottom, o.top));
  }
  return result;
}
