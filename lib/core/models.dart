import 'dart:math' as math;

import 'geometry.dart';
import 'stairs.dart';

/// A 2D point / vector on the floor plan, in meters.
/// Plan X = AR world x, plan Y = -AR world z (top-down view, right-handed).
class Vec2 {
  final double x, y;
  const Vec2(this.x, this.y);

  Vec2 operator +(Vec2 o) => Vec2(x + o.x, y + o.y);
  Vec2 operator -(Vec2 o) => Vec2(x - o.x, y - o.y);
  Vec2 operator *(double k) => Vec2(x * k, y * k);
  double dot(Vec2 o) => x * o.x + y * o.y;
  double cross(Vec2 o) => x * o.y - y * o.x;
  double get length => math.sqrt(x * x + y * y);
  double get angle => math.atan2(y, x);
  Vec2 get unit {
    final l = length;
    return l == 0 ? const Vec2(0, 0) : Vec2(x / l, y / l);
  }

  Vec2 rotate(double a) {
    final c = math.cos(a), s = math.sin(a);
    return Vec2(x * c - y * s, x * s + y * c);
  }

  /// Rotated -90° (right-hand normal). For a CCW polygon edge this points outward.
  Vec2 get rightNormal => Vec2(y, -x);

  Map<String, dynamic> toJson() => {'x': x, 'y': y};
  factory Vec2.fromJson(Map<String, dynamic> j) =>
      Vec2((j['x'] as num).toDouble(), (j['y'] as num).toDouble());

  @override
  String toString() => '(${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)})';
}

enum OpeningType { door, window }

/// A door or window, captured as two points on a wall (its two sides),
/// plus bottom/top heights above the floor in meters.
class Opening {
  OpeningType type;
  Vec2 a, b;
  double bottom, top;

  /// Found by the camera AI (true) or marked by the user (false).
  bool auto;

  Opening({
    required this.type,
    required this.a,
    required this.b,
    required this.bottom,
    required this.top,
    this.auto = false,
  });

  double get width => (b - a).length;

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'a': a.toJson(),
    'b': b.toJson(),
    'bottom': bottom,
    'top': top,
    'auto': auto,
  };

  factory Opening.fromJson(Map<String, dynamic> j) => Opening(
    type: OpeningType.values.byName(j['type'] as String),
    a: Vec2.fromJson(j['a'] as Map<String, dynamic>),
    b: Vec2.fromJson(j['b'] as Map<String, dynamic>),
    bottom: (j['bottom'] as num).toDouble(),
    top: (j['top'] as num).toDouble(),
    auto: j['auto'] as bool? ?? false,
  );
}

/// Camera snapshot taken while measuring (shown only in the edit screens,
/// never written into the CAD files).
class RoomPhoto {
  final String path;
  final String label;

  /// Raw corner index this photo belongs to, or null (height / opening / check).
  final int? corner;
  RoomPhoto({required this.path, required this.label, this.corner});

  Map<String, dynamic> toJson() => {
    'path': path,
    'label': label,
    'corner': corner,
  };
  factory RoomPhoto.fromJson(Map<String, dynamic> j) => RoomPhoto(
    path: j['path'] as String,
    label: j['label'] as String,
    corner: j['corner'] as int?,
  );
}

/// A second, independent AR measurement of one wall (validation).
class Remeasure {
  final Vec2 a, b;
  Remeasure(this.a, this.b);
  Map<String, dynamic> toJson() => {'a': a.toJson(), 'b': b.toJson()};
  factory Remeasure.fromJson(Map<String, dynamic> j) => Remeasure(
    Vec2.fromJson(j['a'] as Map<String, dynamic>),
    Vec2.fromJson(j['b'] as Map<String, dynamic>),
  );
}

/// How a corner was captured: camera distance, whether the aim was inside a
/// detected plane (strong) or on its extension (weaker), and its height
/// relative to the first corner (floor drift check).
class CornerQuality {
  final double distance;
  final bool inPolygon;
  final double y;

  /// How far apart the readings averaged into this point were (metres);
  /// null for points not measured by repeated readings.
  final double? spread;
  CornerQuality({
    required this.distance,
    required this.inPolygon,
    required this.y,
    this.spread,
  });
  Map<String, dynamic> toJson() => {
    'distance': distance,
    'inPolygon': inPolygon,
    'y': y,
    if (spread != null) 'spread': spread,
  };
  factory CornerQuality.fromJson(Map<String, dynamic> j) => CornerQuality(
    distance: (j['distance'] as num).toDouble(),
    inPolygon: j['inPolygon'] as bool,
    y: (j['y'] as num).toDouble(),
    spread: (j['spread'] as num?)?.toDouble(),
  );
}

/// 0 good (green), 1 weak (orange), 2 poor (red).
int qualityLevel(CornerQuality q) {
  if (q.distance > 4.0) return 2;
  if (!q.inPolygon || q.distance > 3.0) return 1;
  return 0;
}

class Room {
  String id;
  String name;

  /// Floor corners as captured in AR (inner face of the walls), in metres.
  List<Vec2> rawPoints;
  double height;
  bool heightMeasured;

  /// The height was typed in from a tape or laser (counts as checked).
  bool heightTyped;
  double wallThickness;

  /// Snap nearly-square corners to exact 90° ("regular" room).
  bool regularize;
  List<Opening> openings;
  List<RoomPhoto> photos;
  List<Remeasure> remeasures;
  List<CornerQuality> cornerQuality;

  /// Tape / laser lengths typed by the engineer: final wall index -> metres.
  /// When present, the whole room is scaled to match them (calibration).
  Map<int, double> tapeMeasures;
  List<Stair> stairs;

  /// Check titles the engineer reviewed and accepted.
  Set<String> acceptedChecks;

  /// Where this room sits in the whole home: rotation (radians) then offset,
  /// applied to the room's own plan. [placed] is false until positioned.
  double homeAngle;
  Vec2 homeOffset;
  bool placed;

  Room({
    String? id,
    required this.name,
    required this.rawPoints,
    this.height = 2.8,
    this.heightMeasured = false,
    this.heightTyped = false,
    this.wallThickness = 0.2,
    this.regularize = true,
    List<Opening>? openings,
    List<RoomPhoto>? photos,
    List<Remeasure>? remeasures,
    List<CornerQuality>? cornerQuality,
    Map<int, double>? tapeMeasures,
    List<Stair>? stairs,
    Set<String>? acceptedChecks,
    this.homeAngle = 0,
    this.homeOffset = const Vec2(0, 0),
    this.placed = false,
  }) : stairs = stairs ?? [],
       acceptedChecks = acceptedChecks ?? {},
       id = id ?? DateTime.now().microsecondsSinceEpoch.toString(),
       openings = openings ?? [],
       photos = photos ?? [],
       remeasures = remeasures ?? [],
       cornerQuality = cornerQuality ?? [],
       tapeMeasures = tapeMeasures ?? {};

  List<Vec2> shapeAt(double k) {
    var p = ensureCcw([for (final v in rawPoints) v * k]);
    if (regularize && p.length >= 3) p = regularizePolygon(p);
    return p;
  }

  /// Wall lengths before any tape calibration.
  List<double> get uncalibratedLengths => wallLengthsOf(shapeAt(1));

  /// Scale factor from the tape measures (1 = none).
  double get calibration {
    if (tapeMeasures.isEmpty || rawPoints.length < 3) return 1;
    final base = uncalibratedLengths;
    final ratios = [
      for (final e in tapeMeasures.entries)
        if (e.key < base.length && base[e.key] > 0.05) e.value / base[e.key],
    ];
    if (ratios.isEmpty) return 1;
    return ratios.reduce((a, b) => a + b) / ratios.length;
  }

  double get _align => alignAngle(shapeAt(calibration));

  /// Maps a raw AR point into the final drawing frame.
  Vec2 mapRaw(Vec2 v) => (v * calibration).rotate(_align);

  /// The final polygon used for drawings: CCW, calibrated, optionally squared,
  /// longest wall along X.
  List<Vec2> get points {
    final p = shapeAt(calibration);
    final a = alignAngle(p);
    return [for (final v in p) v.rotate(a)];
  }

  /// Final polygon index of a raw corner index (polygon may be reversed to CCW).
  int finalIndexOfRaw(int i) {
    final n = rawPoints.length;
    return signedArea(rawPoints) < 0 ? n - 1 - i : i;
  }

  List<StairGeometry> get stairGeometries =>
      [for (final s in stairs) StairGeometry.of(s, mapRaw)]
          .whereType<StairGeometry>()
          .toList();

  /// Point quality of final corner i: 0 good, 1 weak, 2 poor (no data = good).
  int cornerLevel(int finalIndex) {
    for (var r = 0; r < cornerQuality.length && r < rawPoints.length; r++) {
      if (finalIndexOfRaw(r) != finalIndex) continue;
      return qualityLevel(cornerQuality[r]);
    }
    return 0;
  }

  /// Replaces the shape with [edited] (final-frame corners, CCW) after a
  /// manual edit, and moves everything else (openings, checks, stairs,
  /// photos, quality) into the same frame so it stays in place.
  void applyEdit(List<Vec2> edited) {
    final k = calibration;
    final a = _align;
    Vec2 tr(Vec2 v) => v.rotate(a);
    final n = rawPoints.length;
    if (edited.length == n) {
      final q = List<CornerQuality?>.filled(n, null);
      for (var r = 0; r < cornerQuality.length && r < n; r++) {
        q[finalIndexOfRaw(r)] = cornerQuality[r];
      }
      cornerQuality = q.whereType<CornerQuality>().length == n
          ? q.cast<CornerQuality>()
          : [];
      photos = [
        for (final p in photos)
          RoomPhoto(
            path: p.path,
            label: p.label,
            corner: p.corner != null && p.corner! < n
                ? finalIndexOfRaw(p.corner!)
                : null,
          ),
      ];
    } else {
      cornerQuality = [];
      photos = [
        for (final p in photos) RoomPhoto(path: p.path, label: p.label),
      ];
    }
    openings = [
      for (final o in openings)
        Opening(
          type: o.type,
          a: tr(o.a),
          b: tr(o.b),
          bottom: o.bottom,
          top: o.top,
          auto: o.auto,
        ),
    ];
    remeasures = [for (final m in remeasures) Remeasure(tr(m.a), tr(m.b))];
    stairs = [
      for (final st in stairs)
        Stair(
          name: st.name,
          left: tr(st.left),
          right: tr(st.right),
          firstHeight: st.firstHeight,
          nosings: [for (final x in st.nosings) tr(x)],
          heights: List.of(st.heights),
        ),
    ];
    rawPoints = [for (final p in edited) p * (1 / k)];
  }

  /// Sets wall [i] (final frame) to [length] metres by moving its end corner
  /// and the next one along the wall, so square rooms stay square.
  void setWallLength(int i, double length) {
    final p = List.of(points);
    final n = p.length;
    final a = p[i], b = p[(i + 1) % n];
    final u = (b - a).unit;
    final d = u * (length - (b - a).length);
    p[(i + 1) % n] = p[(i + 1) % n] + d;
    if (n > 3) p[(i + 2) % n] = p[(i + 2) % n] + d;
    if (tapeMeasures.containsKey(i)) tapeMeasures[i] = length;
    applyEdit(p);
  }

  void moveCorner(int i, Vec2 to) {
    final p = List.of(points);
    p[i] = to;
    regularize = false;
    applyEdit(p);
  }

  /// Final-plan corners that sit on a straight wall (not a real corner).
  Set<int> get straightCorners {
    final p = points;
    final n = p.length;
    return {
      for (var i = 0; i < n; i++)
        if (_isStraight(p[(i - 1 + n) % n], p[i], p[(i + 1) % n])) i,
    };
  }

  static bool _isStraight(Vec2 a, Vec2 b, Vec2 c) {
    final u = (b - a).unit, v = (c - b).unit;
    return u.dot(v) > 0 &&
        (u.x * v.y - u.y * v.x).abs() < math.sin(10 * math.pi / 180);
  }

  /// Removes repeated corners (walls under 25 cm) and corners in the middle
  /// of a straight wall. Returns how many were removed.
  int cleanUp() {
    final p = List.of(points);
    var removed = 0;
    var changed = true;
    while (changed && p.length > 3) {
      changed = false;
      for (var i = 0; i < p.length && p.length > 3; i++) {
        final n = p.length;
        final a = p[(i - 1 + n) % n], b = p[i], c = p[(i + 1) % n];
        if ((c - b).length < 0.25 || _isStraight(a, b, c)) {
          p.removeAt(i);
          removed++;
          changed = true;
          break;
        }
      }
    }
    if (removed > 0) {
      tapeMeasures.clear();
      applyEdit(p);
    }
    return removed;
  }

  void deleteCorner(int i) {
    if (rawPoints.length <= 3) return;
    final p = List.of(points)..removeAt(i);
    tapeMeasures.clear();
    applyEdit(p);
  }

  double get area => polygonArea(points);
  double get perimeter => polygonPerimeter(points);
  double get volume => area * height;
  List<double> get wallLengths => wallLengthsOf(points);
  List<PlacedOpening> get placedOpenings => placeOpenings(points, [
    for (final o in openings)
      Opening(
        type: o.type,
        a: mapRaw(o.a),
        b: mapRaw(o.b),
        bottom: o.bottom,
        top: o.top,
        auto: o.auto,
      ),
  ]);

  double get openingsArea => placedOpenings.fold(
    0.0,
    (s, o) => s + (o.end - o.start) * (o.top - o.bottom),
  );
  double get netWallArea => perimeter * height - openingsArea;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'rawPoints': rawPoints.map((p) => p.toJson()).toList(),
    'height': height,
    'heightMeasured': heightMeasured,
    'heightTyped': heightTyped,
    'wallThickness': wallThickness,
    'regularize': regularize,
    'openings': openings.map((o) => o.toJson()).toList(),
    'photos': photos.map((o) => o.toJson()).toList(),
    'remeasures': remeasures.map((o) => o.toJson()).toList(),
    'cornerQuality': cornerQuality.map((o) => o.toJson()).toList(),
    'tapeMeasures': {for (final e in tapeMeasures.entries) '${e.key}': e.value},
    'stairs': stairs.map((s) => s.toJson()).toList(),
    'acceptedChecks': acceptedChecks.toList(),
    'homeAngle': homeAngle,
    'homeOffset': homeOffset.toJson(),
    'placed': placed,
  };

  /// Room plan point -> home plan point.
  Vec2 toHome(Vec2 v) => v.rotate(homeAngle) + homeOffset;
  List<Vec2> get homePoints => [for (final p in points) toHome(p)];

  static List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) =>
      (v as List? ?? []).map((e) => f(e as Map<String, dynamic>)).toList();

  factory Room.fromJson(Map<String, dynamic> j) => Room(
    id: j['id'] as String?,
    name: j['name'] as String,
    rawPoints: _list(j['rawPoints'], Vec2.fromJson),
    height: (j['height'] as num).toDouble(),
    heightMeasured: j['heightMeasured'] as bool? ?? false,
    heightTyped: j['heightTyped'] as bool? ?? false,
    wallThickness: (j['wallThickness'] as num?)?.toDouble() ?? 0.2,
    regularize: j['regularize'] as bool? ?? true,
    openings: _list(j['openings'], Opening.fromJson),
    photos: _list(j['photos'], RoomPhoto.fromJson),
    remeasures: _list(j['remeasures'], Remeasure.fromJson),
    cornerQuality: _list(j['cornerQuality'], CornerQuality.fromJson),
    tapeMeasures: {
      for (final e in (j['tapeMeasures'] as Map? ?? {}).entries)
        int.parse(e.key as String): (e.value as num).toDouble(),
    },
    stairs: _list(j['stairs'], Stair.fromJson),
    acceptedChecks: {
      for (final e in (j['acceptedChecks'] as List? ?? [])) e as String,
    },
    homeAngle: (j['homeAngle'] as num?)?.toDouble() ?? 0,
    homeOffset: j['homeOffset'] == null
        ? const Vec2(0, 0)
        : Vec2.fromJson(j['homeOffset'] as Map<String, dynamic>),
    placed: j['placed'] == true,
  );
}

class Project {
  String name;
  List<Room> rooms;

  Project({required this.name, List<Room>? rooms}) : rooms = rooms ?? [];

  double get totalArea => rooms.fold(0.0, (s, r) => s + r.area);

  Map<String, dynamic> toJson() => {
    'name': name,
    'rooms': rooms.map((r) => r.toJson()).toList(),
  };

  factory Project.fromJson(Map<String, dynamic> j) => Project(
    name: j['name'] as String,
    rooms: (j['rooms'] as List)
        .map((e) => Room.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}
