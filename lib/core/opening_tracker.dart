import 'dart:math' as math;

import 'models.dart';

/// One door/window seen by the camera AI in one frame, placed on the wall in
/// plan coordinates (raw AR plan frame: x, -z) with heights above the floor.
class Observation {
  final OpeningType type;
  final Vec2 a, b;
  final double bottom, top, score;
  Observation(this.type, this.a, this.b, this.bottom, this.top, this.score);
  double get width => (b - a).length;
  Vec2 get mid => (a + b) * 0.5;

  /// From the 4 world corners (BL, BR, TR, TL; [x, y, z] metres) the
  /// detector projected onto the wall. Returns null if the size is not
  /// plausible for that kind of opening (filters false detections).
  static Observation? fromCorners(
    String label,
    List<List<double>> c,
    double floorY,
    double score,
  ) {
    if (c.length != 4) return null;
    final type = label == 'door' ? OpeningType.door : OpeningType.window;
    final a = Vec2(c[0][0], -c[0][2]);
    final b = Vec2(c[1][0], -c[1][2]);
    final bottom = (c[0][1] + c[1][1]) / 2 - floorY;
    final top = (c[2][1] + c[3][1]) / 2 - floorY;
    final w = (b - a).length;
    final h = top - bottom;
    if (type == OpeningType.door) {
      if (w < 0.55 || w > 1.9 || top < 1.7 || top > 2.8 || bottom > 0.35)
        return null;
      return Observation(type, a, b, 0, top, score);
    }
    if (w < 0.3 || w > 3.5 || h < 0.3 || h > 2.6 || bottom < 0.05 || top > 3.2)
      return null;
    return Observation(type, a, b, bottom, top, score);
  }
}

class Candidate {
  final OpeningType type;
  Vec2 a, b;
  double bottom, top;
  int hits = 1;
  bool added = false;
  Candidate(Observation o)
    : type = o.type,
      a = o.a,
      b = o.b,
      bottom = o.bottom,
      top = o.top;

  Vec2 get mid => (a + b) * 0.5;
  double get width => (b - a).length;

  Opening toOpening() =>
      Opening(type: type, a: a, b: b, bottom: bottom, top: top, auto: true);
}

/// Accumulates detections over frames. An opening is confirmed only after it
/// was seen [needed] times at the same place with a consistent size, which
/// removes one-frame false positives and averages out the position noise.
class OpeningTracker {
  final int needed;
  final List<Candidate> candidates = [];
  OpeningTracker({this.needed = 3});

  /// Adds an observation; returns the candidate if it just became confirmed.
  Candidate? observe(Observation o) {
    for (final c in candidates) {
      if (c.type != o.type) continue;
      if ((c.mid - o.mid).length > 0.3 || (c.width - o.width).abs() > 0.25)
        continue;
      // Running mean; keep a/b order consistent with the candidate.
      final swap = (o.a - c.a).length > (o.b - c.a).length;
      final oa = swap ? o.b : o.a, ob = swap ? o.a : o.b;
      final k = 1 / (c.hits + 1);
      c.a = c.a * (1 - k) + oa * k;
      c.b = c.b * (1 - k) + ob * k;
      c.bottom = c.bottom * (1 - k) + o.bottom * k;
      c.top = c.top * (1 - k) + o.top * k;
      c.hits = math.min(c.hits + 1, 1000);
      return (c.hits == needed && !c.added) ? c : null;
    }
    candidates.add(Candidate(o));
    return needed <= 1 ? candidates.last : null;
  }

  List<Candidate> get confirmed => [
    for (final c in candidates)
      if (c.hits >= needed) c,
  ];
}
