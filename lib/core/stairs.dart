import 'dart:math' as math;

import 'models.dart';

/// A straight stair measured in AR: the two ends of the first step's front
/// edge (gives the width), then the front edge (nosing) of every step up to
/// the top landing. Points are raw AR plan coordinates, heights are metres
/// above the room floor.
class Stair {
  String name;
  Vec2 left, right;
  double firstHeight;
  List<Vec2> nosings; // steps 2..n (centre of each front edge)
  List<double> heights;

  Stair({
    required this.name,
    required this.left,
    required this.right,
    required this.firstHeight,
    List<Vec2>? nosings,
    List<double>? heights,
  }) : nosings = nosings ?? [],
       heights = heights ?? [];

  int get steps => 1 + nosings.length;

  Map<String, dynamic> toJson() => {
    'name': name,
    'left': left.toJson(),
    'right': right.toJson(),
    'firstHeight': firstHeight,
    'nosings': nosings.map((n) => n.toJson()).toList(),
    'heights': heights,
  };

  factory Stair.fromJson(Map<String, dynamic> j) => Stair(
    name: j['name'] as String,
    left: Vec2.fromJson(j['left'] as Map<String, dynamic>),
    right: Vec2.fromJson(j['right'] as Map<String, dynamic>),
    firstHeight: (j['firstHeight'] as num).toDouble(),
    nosings: (j['nosings'] as List)
        .map((e) => Vec2.fromJson(e as Map<String, dynamic>))
        .toList(),
    heights: (j['heights'] as List).map((e) => (e as num).toDouble()).toList(),
  );
}

/// Stair sizes in the final drawing frame.
class StairGeometry {
  final Vec2 origin; // centre of the first step's front edge
  final Vec2 u; // walking direction (up)
  final Vec2 v; // across the width
  final double width;
  final List<double> starts; // distance of each nosing along u
  final List<double> treads; // depth of each tread (last one estimated)
  final List<double> risers; // rise of each step
  final List<double> heights; // top of each tread above floor

  StairGeometry(
    this.origin,
    this.u,
    this.v,
    this.width,
    this.starts,
    this.treads,
    this.risers,
    this.heights,
  );

  int get count => risers.length;
  double get totalRise => heights.isEmpty ? 0 : heights.last;
  double get totalRun => starts.last + treads.last - starts.first;
  double get avgRiser => risers.reduce((a, b) => a + b) / count;
  double get avgTread {
    final real = treads.length > 1
        ? treads.sublist(0, treads.length - 1)
        : treads;
    return real.reduce((a, b) => a + b) / real.length;
  }

  /// Blondel rule: 2 risers + 1 tread should be 0.60–0.65 m for comfortable stairs.
  double get blondel => 2 * avgRiser + avgTread;
  double get angleDeg => math.atan2(avgRiser, avgTread) * 180 / math.pi;

  /// Tread outline (4 corners) of step i.
  List<Vec2> tread(int i) {
    final s0 = starts[i], s1 = starts[i] + treads[i];
    final h = v * (width / 2);
    return [
      origin + u * s0 - h,
      origin + u * s0 + h,
      origin + u * s1 + h,
      origin + u * s1 - h,
    ];
  }

  static StairGeometry? of(Stair st, Vec2 Function(Vec2) map) {
    final l = map(st.left), r = map(st.right);
    final width = (r - l).length;
    if (width < 0.2) return null;
    final origin = (l + r) * 0.5;
    final v = (r - l).unit;
    final noses = [origin, for (final n in st.nosings) map(n)];
    final hs = [st.firstHeight, ...st.heights];
    var u = v.rotate(math.pi / 2);
    if (noses.length > 1 && (noses.last - origin).dot(u) < 0) u = u * -1;
    final starts = [for (final n in noses) (n - origin).dot(u)];
    final treads = <double>[
      for (var i = 0; i < starts.length - 1; i++)
        math.max(0.05, starts[i + 1] - starts[i]),
    ];
    final avg = treads.isEmpty
        ? 0.28
        : treads.reduce((a, b) => a + b) / treads.length;
    treads.add(avg); // top step depth is not measured: use the average
    final risers = [
      for (var i = 0; i < hs.length; i++) hs[i] - (i == 0 ? 0 : hs[i - 1]),
    ];
    return StairGeometry(origin, u, v, width, starts, treads, risers, hs);
  }
}
