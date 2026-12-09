import 'dart:math' as math;

import 'geometry.dart';
import 'home.dart';
import 'models.dart';
import 'stairs.dart';

enum DxfUnits { meters, millimeters }

/// Writes ASCII DXF (AutoCAD R12 / AC1009), which AutoCAD, BricsCAD,
/// LibreCAD, DraftSight and most CAD apps open directly.
class DxfExporter {
  final DxfUnits units;
  DxfExporter({this.units = DxfUnits.millimeters});

  double get _k => units == DxfUnits.meters ? 1 : 1000;

  static const _layers = {
    'WALLS': 7,
    'OPENINGS': 4,
    'STAIRS': 6,
    '3D_STAIRS': 30,
    'DIMENSIONS': 3,
    'TEXT': 2,
    '3D_WALLS': 8,
    '3D_FLOOR': 9,
    '3D_CEILING': 254,
  };

  /// 2D floor plan of every room in the project: walls with thickness,
  /// doors (with swing), windows, wall-length dimensions and room labels.
  /// With [home] true (default) rooms are drawn where they sit in the home
  /// plan (joined rooms share walls), so the result is one drawing of the
  /// whole home. With false, rooms are laid out separately (single-room files).
  String plan2d(Project project, {bool home = true}) {
    final e = _Ents(_k);
    final layout = _layout(project, home);
    _drawnDoors.clear();
    for (final placed in layout) {
      _others = [
        for (final o in layout)
          if (!identical(o.room, placed.room))
            [for (final v in o.room.points) o.tr(v)],
      ];
      _room2d(e, placed.room, placed.tr, placed.angle);
    }
    _others = const [];
    if (home && project.rooms.length > 1) {
      final (lo, _) = homeBounds(project);
      e.text(
        'TEXT',
        lo - const Vec2(0, 1.2),
        0.3,
        '${project.name}: ${project.rooms.length} rooms, total ${homeArea(project).toStringAsFixed(2)} m2',
        0,
      );
    }
    return _document(e);
  }

  /// 3D model: walls (with door/window holes), floor and ceiling as 3DFACEs.
  String model3d(Project project, {bool home = true}) {
    final e = _Ents(_k);
    for (final placed in _layout(project, home)) {
      _room3d(e, placed.room, placed.tr);
    }
    return _document(e);
  }

  List<({Room room, Vec2 Function(Vec2) tr, double angle})> _layout(
    Project project,
    bool home,
  ) {
    final out = <({Room room, Vec2 Function(Vec2) tr, double angle})>[];
    if (home) {
      autoPlace(project);
      for (final r in project.rooms) {
        if (r.points.length >= 3)
          out.add((room: r, tr: r.toHome, angle: r.homeAngle));
      }
      return out;
    }
    var cursor = 0.0;
    for (final r in project.rooms) {
      final p = r.points;
      if (p.length < 3) continue;
      final minX = p.map((v) => v.x).reduce(math.min);
      final maxX = p.map((v) => v.x).reduce(math.max);
      final minY = p.map((v) => v.y).reduce(math.min);
      final off = Vec2(
        cursor - minX + r.wallThickness,
        -minY + r.wallThickness,
      );
      out.add((room: r, tr: (Vec2 v) => v + off, angle: 0.0));
      cursor += (maxX - minX) + 2 * r.wallThickness + 2.0;
    }
    return out;
  }

  // Home drawing state: floors of the other rooms, and door centres already
  // drawn (a shared door is seen from both rooms but drawn once).
  List<List<Vec2>> _others = const [];
  final List<Vec2> _drawnDoors = [];

  bool _inOther(Vec2 p) => _others.any((poly) => pointInPolygon(p, poly));

  void _room2d(_Ents e, Room r, Vec2 Function(Vec2) tr, double angle) {
    final inner = [for (final p in r.points) tr(p)];
    final n = inner.length;
    final t = r.wallThickness;
    final outer = offsetPolygon(inner, t);
    final byWall = <int, List<PlacedOpening>>{};
    for (final o in r.placedOpenings) {
      (byWall[o.wall] ??= []).add(o);
    }

    for (var i = 0; i < n; i++) {
      final a = inner[i], b = inner[(i + 1) % n];
      final qa = outer[i], qb = outer[(i + 1) % n];
      final u = (b - a).unit, nrm = u.rightNormal;
      final ops = (byWall[i] ?? [])..sort((x, y) => x.start.compareTo(y.start));

      // Inner and outer wall faces, broken at the openings.
      var ci = a, co = qa;
      for (final o in ops) {
        final s = a + u * o.start, en = a + u * o.end;
        final so = s + nrm * t, eo = en + nrm * t;
        e.line('WALLS', ci, s);
        e.line('WALLS', co, so);
        e.line('WALLS', s, so); // jambs
        e.line('WALLS', en, eo);
        final centre = (s + en) * 0.5 + nrm * (t / 2);
        final shared = _drawnDoors.any((d) => (d - centre).length < t + 0.15);
        if (shared) {
          // Same door already drawn from the neighbouring room.
        } else if (o.opening.type == OpeningType.door) {
          _drawnDoors.add(centre);
          final w = o.end - o.start;
          final inward = nrm * -1;
          e.line('OPENINGS', s, s + inward * w); // door leaf (open 90°)
          final a0 = u.angle * 180 / math.pi;
          e.arc('OPENINGS', s, w, a0, a0 + 90);
        } else {
          e.line('OPENINGS', s, en);
          e.line('OPENINGS', so, eo);
          e.line('OPENINGS', s + nrm * (t / 2), en + nrm * (t / 2));
        }
        ci = en;
        co = eo;
      }
      e.line('WALLS', ci, b);
      e.line('WALLS', co, qb);

      // Dimension line outside the wall, with ticks and the length text.
      final len = (b - a).length;
      // Walls shared with another room get their dimension inside this room.
      final inside = _inOther((a + b) * 0.5 + nrm * (t + 0.3));
      final dn = inside ? nrm * -1 : nrm;
      final base = inside ? 0.0 : t;
      final dOff = base + 0.35;
      final da = a + dn * dOff, db = b + dn * dOff;
      e.line('DIMENSIONS', da, db);
      e.line('DIMENSIONS', a + dn * (base + 0.05), a + dn * (dOff + 0.1));
      e.line('DIMENSIONS', b + dn * (base + 0.05), b + dn * (dOff + 0.1));
      var rot = u.angle * 180 / math.pi;
      if (rot > 90.0001 || rot < -90) rot += 180;
      e.text(
        'DIMENSIONS',
        (da + db) * 0.5 + dn * 0.12,
        0.15,
        _fmtLen(len),
        rot,
      );
    }

    for (var si = 0; si < r.stairs.length; si++) {
      final g = StairGeometry.of(r.stairs[si], r.mapRaw);
      if (g == null) continue;
      for (var i = 0; i < g.count; i++) {
        final t = [for (final p in g.tread(i)) tr(p)];
        for (var k = 0; k < 4; k++) {
          e.line('STAIRS', t[k], t[(k + 1) % 4]);
        }
      }
      // Walking line with arrow and "UP" label.
      final gu = g.u.rotate(angle), gv = g.v.rotate(angle);
      final a = tr(g.origin + g.u * 0.1);
      final b = tr(g.origin + g.u * (g.totalRun - 0.1));
      e.line('STAIRS', a, b);
      e.line('STAIRS', b, b - gu * 0.15 + gv * 0.08);
      e.line('STAIRS', b, b - gu * 0.15 - gv * 0.08);
      var rot = gu.angle * 180 / math.pi;
      if (rot > 90.0001 || rot < -90) rot += 180;
      e.text(
        'STAIRS',
        (a + b) * 0.5 + gv * (g.width / 2 + 0.25),
        0.13,
        'UP ${g.count}x ${_fmtLen(g.avgRiser)}/${_fmtLen(g.avgTread)}',
        rot,
      );
    }

    final c = centroid(inner);
    e.text('TEXT', c + const Vec2(0, 0.15), 0.25, r.name, 0);
    e.text(
      'TEXT',
      c - const Vec2(0, 0.2),
      0.18,
      '${r.area.toStringAsFixed(2)} m2  H=${r.height.toStringAsFixed(2)} m',
      0,
    );
  }

  void _room3d(_Ents e, Room r, Vec2 Function(Vec2) tr) {
    final p = [for (final v in r.points) tr(v)];
    final n = p.length;
    final h = r.height;
    final byWall = <int, List<PlacedOpening>>{};
    for (final o in r.placedOpenings) {
      (byWall[o.wall] ??= []).add(o);
    }
    for (var i = 0; i < n; i++) {
      final a = p[i], b = p[(i + 1) % n];
      final u = (b - a).unit;
      final ops = (byWall[i] ?? [])..sort((x, y) => x.start.compareTo(y.start));
      Vec2 at(double s) => a + u * s;
      void quad(double s0, double s1, double z0, double z1) {
        if (s1 - s0 < 1e-6 || z1 - z0 < 1e-6) return;
        e.face('3D_WALLS', [
          (at(s0), z0),
          (at(s1), z0),
          (at(s1), z1),
          (at(s0), z1),
        ]);
      }

      var cur = 0.0;
      for (final o in ops) {
        quad(cur, o.start, 0, h);
        quad(o.start, o.end, 0, o.bottom.clamp(0, h));
        quad(o.start, o.end, o.top.clamp(0, h), h);
        cur = o.end;
      }
      quad(cur, (b - a).length, 0, h);
    }
    for (final st in r.stairs) {
      final g = StairGeometry.of(st, r.mapRaw);
      if (g == null) continue;
      for (var i = 0; i < g.count; i++) {
        final t = [for (final q in g.tread(i)) tr(q)];
        final z0 = i == 0 ? 0.0 : g.heights[i - 1];
        final z1 = g.heights[i];
        e.face('3D_STAIRS', [
          (t[0], z1),
          (t[1], z1),
          (t[2], z1),
          (t[3], z1),
        ]); // tread
        e.face('3D_STAIRS', [
          (t[0], z0),
          (t[1], z0),
          (t[1], z1),
          (t[0], z1),
        ]); // riser
        e.face('3D_STAIRS', [
          (t[0], 0),
          (t[3], 0),
          (t[3], z1),
          (t[0], z1),
        ]); // sides
        e.face('3D_STAIRS', [(t[1], 0), (t[2], 0), (t[2], z1), (t[1], z1)]);
      }
    }
    for (final tri in triangulate(p)) {
      e.face('3D_FLOOR', [for (final k in tri) (p[k], 0.0)]);
      e.face('3D_CEILING', [for (final k in tri.reversed) (p[k], h)]);
    }
  }

  String _fmtLen(double m) => units == DxfUnits.meters
      ? m.toStringAsFixed(2)
      : (m * 1000).round().toString();

  String _document(_Ents e) {
    final b = StringBuffer();
    void g(int code, Object v) => b
      ..writeln(code)
      ..writeln(v);

    g(0, 'SECTION');
    g(2, 'HEADER');
    g(9, r'$ACADVER');
    g(1, 'AC1009');
    g(9, r'$INSUNITS');
    g(70, units == DxfUnits.meters ? 6 : 4);
    g(9, r'$EXTMIN');
    g(10, _f(e.minX));
    g(20, _f(e.minY));
    g(30, 0);
    g(9, r'$EXTMAX');
    g(10, _f(e.maxX));
    g(20, _f(e.maxY));
    g(30, 0);
    g(0, 'ENDSEC');

    g(0, 'SECTION');
    g(2, 'TABLES');
    g(0, 'TABLE');
    g(2, 'LTYPE');
    g(70, 1);
    g(0, 'LTYPE');
    g(2, 'CONTINUOUS');
    g(70, 0);
    g(3, 'Solid line');
    g(72, 65);
    g(73, 0);
    g(40, 0.0);
    g(0, 'ENDTAB');
    g(0, 'TABLE');
    g(2, 'LAYER');
    g(70, _layers.length);
    _layers.forEach((name, color) {
      g(0, 'LAYER');
      g(2, name);
      g(70, 0);
      g(62, color);
      g(6, 'CONTINUOUS');
    });
    g(0, 'ENDTAB');
    g(0, 'TABLE');
    g(2, 'STYLE');
    g(70, 1);
    g(0, 'STYLE');
    g(2, 'STANDARD');
    g(70, 0);
    g(40, 0.0);
    g(41, 1.0);
    g(50, 0.0);
    g(71, 0);
    g(42, 2.5);
    g(3, 'txt');
    g(4, '');
    g(0, 'ENDTAB');
    g(0, 'ENDSEC');

    g(0, 'SECTION');
    g(2, 'ENTITIES');
    b.write(e.buf);
    g(0, 'ENDSEC');
    g(0, 'EOF');
    return b.toString();
  }
}

String _f(num v) => v.toStringAsFixed(4);

class _Ents {
  final double k;
  final StringBuffer buf = StringBuffer();
  double minX = double.infinity, minY = double.infinity;
  double maxX = -double.infinity, maxY = -double.infinity;
  _Ents(this.k);

  void _g(int code, Object v) => buf
    ..writeln(code)
    ..writeln(v);

  void _pt(int base, Vec2 p, [double z = 0]) {
    final x = p.x * k, y = p.y * k;
    minX = math.min(minX, x);
    minY = math.min(minY, y);
    maxX = math.max(maxX, x);
    maxY = math.max(maxY, y);
    _g(10 + base, _f(x));
    _g(20 + base, _f(y));
    _g(30 + base, _f(z * k));
  }

  void line(String layer, Vec2 a, Vec2 b) {
    if ((b - a).length < 1e-6) return;
    _g(0, 'LINE');
    _g(8, layer);
    _pt(0, a);
    _pt(1, b);
  }

  void arc(String layer, Vec2 c, double r, double startDeg, double endDeg) {
    _g(0, 'ARC');
    _g(8, layer);
    _pt(0, c);
    _g(40, _f(r * k));
    _g(50, _f(startDeg));
    _g(51, _f(endDeg));
  }

  void text(String layer, Vec2 p, double height, String s, double rotDeg) {
    _g(0, 'TEXT');
    _g(8, layer);
    _pt(0, p);
    _g(40, _f(height * k));
    _g(1, s);
    _g(50, _f(rotDeg));
    _g(72, 1); // center
    _g(73, 2); // middle
    _pt(1, p);
  }

  /// 3DFACE with 3 or 4 corners given as (planPoint, z).
  void face(String layer, List<(Vec2, double)> pts) {
    final q = pts.length == 3 ? [...pts, pts[2]] : pts;
    _g(0, '3DFACE');
    _g(8, layer);
    for (var i = 0; i < 4; i++) {
      _pt(i, q[i].$1, q[i].$2);
    }
  }
}
