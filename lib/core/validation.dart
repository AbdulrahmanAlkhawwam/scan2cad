import 'dart:math' as math;

import 'geometry.dart';
import 'i18n.dart';
import 'models.dart';
import 'stairs.dart';

enum CheckLevel { pass, warn, fail, info }

/// What the user can do to resolve a check.
enum FixKind {
  cleanUp,
  tape,
  height,
  squaringOff,
  deleteCorner,
  moveCorners,
  deleteCheck,
  deleteStair,
}

class Fix {
  final FixKind kind;
  final int? target; // wall / corner / check / stair index
  const Fix(this.kind, [this.target]);
}

class Check {
  /// English title template ({0}, {1}... filled from [args]).
  final String key;
  final List<Object?> args;
  final String detail;
  final CheckLevel level;

  /// Final-plan corners and walls where the problem is (highlighted on the plan).
  final Set<int> corners;
  final Set<int> walls;

  /// Plain-language advice and one-tap fixes.
  final String? help;
  final List<Fix> fixes;

  /// The engineer reviewed it and accepted the result as it is.
  final bool accepted;

  const Check(
    this.key,
    this.detail,
    this.level, {
    this.args = const [],
    this.corners = const {},
    this.walls = const {},
    this.help,
    this.fixes = const [],
    this.accepted = false,
  });

  /// Stable English id (stored in Room.acceptedChecks, written in the PDF).
  String get title => fill(key, args);

  /// Title shown on screen (translated).
  String get label => tr(key, args);

  bool get isProblem =>
      !accepted && (level == CheckLevel.warn || level == CheckLevel.fail);

  Check asAccepted() => Check(
    key,
    detail,
    level,
    args: args,
    corners: corners,
    walls: walls,
    help: help,
    fixes: fixes,
    accepted: true,
  );
}

String _cm(double m) => tr('{0} cm', [(m * 100).toStringAsFixed(1)]);

/// Independent checks on a scanned room. Each looks at the measurement from a
/// different angle, so one bad corner or tracking drift is caught:
///  1. outline sanity      5. floor level drift
///  2. capture quality      6. re-measured walls (second AR measurement)
///  3. corner angles        7. tape / laser comparison (calibration)
///  4. diagonals            8. height measured
List<Check> validateRoom(Room r) => [
  for (final c in _validate(r))
    r.acceptedChecks.contains(c.title) && c.level != CheckLevel.pass
        ? c.asAccepted()
        : c,
];

String cornerLabelOf(int i) =>
    String.fromCharCode(65 + i % 26) + (i >= 26 ? '${i ~/ 26}' : '');

int _longest(List<double> l) {
  var b = 0;
  for (var i = 1; i < l.length; i++) {
    if (l[i] > l[b]) b = i;
  }
  return b;
}

List<Check> _validate(Room r) {
  final checks = <Check>[];
  final raw = r.rawPoints;
  final n = raw.length;
  if (n < 3)
    return [Check('Outline', tr('Less than 3 corners'), CheckLevel.fail)];
  final k = r.calibration;
  final rawCcw = ensureCcw([for (final v in raw) v * k]);

  // 1. Outline sanity: very short walls usually mean a double tap.
  final fin = r.points;
  final same = fin.length == n; // squaring kept every corner: indexes match
  final finLens = wallLengthsOf(fin);
  final longest = _longest(finLens);
  final shortIdx = [
    for (var i = 0; i < fin.length; i++)
      if (finLens[i] < 0.25) i,
  ];
  checks.add(
    shortIdx.isEmpty
        ? Check(
            'Outline',
            tr('{0} corners, all walls ≥ 25 cm', [fin.length]),
            CheckLevel.pass,
          )
        : Check(
            'Outline',
            tr('Very short wall(s): {0}. Possible double tap.', [
              shortIdx.map((i) => 'W${i + 1}').join(', '),
            ]),
            CheckLevel.fail,
            walls: shortIdx.toSet(),
            corners: {for (final i in shortIdx) (i + 1) % fin.length},
            help: tr(
              'Corners almost on top of each other (the same corner measured twice). '
              'Clean up removes all of them at once.',
            ),
            fixes: [
              const Fix(FixKind.cleanUp),
              Fix(FixKind.deleteCorner, (shortIdx.first + 1) % fin.length),
            ],
          ),
  );
  final straight = r.straightCorners;
  if (straight.isNotEmpty) {
    checks.add(
      Check(
        'Extra corners',
        tr('{0} corner(s) in the middle of a straight wall: {1}', [
          straight.length,
          straight.map(cornerLabelOf).join(', '),
        ]),
        CheckLevel.warn,
        corners: straight,
        help: tr(
          'A point on a straight wall splits it in two in the drawing. Clean up removes them '
          '(keep them only if a wall really bends there).',
        ),
        fixes: const [Fix(FixKind.cleanUp)],
      ),
    );
  }

  // 2. Capture quality (distance from camera, on a detected surface).
  if (r.cornerQuality.isNotEmpty) {
    final far = r.cornerQuality.where((q) => q.distance > 3.5).length;
    final weak = r.cornerQuality.where((q) => !q.inPolygon).length;
    final level = far > 0
        ? CheckLevel.warn
        : (weak > n / 2 ? CheckLevel.warn : CheckLevel.pass);
    final bad = {
      for (var i = 0; i < fin.length; i++)
        if (r.cornerLevel(i) > 0) i,
    };
    final spreads = [
      for (final q in r.cornerQuality)
        if (q.spread != null) q.spread!,
    ];
    final steady = spreads.isEmpty
        ? ''
        : tr(', {0} averaged from repeated readings (within ±{1} cm)', [
            spreads.length,
            (spreads.reduce(math.max) * 100).toStringAsFixed(1),
          ]);
    checks.add(
      Check(
        'Capture quality',
        tr('{0} of {1} corners within 3.5 m', [
              r.cornerQuality.length - far,
              r.cornerQuality.length,
            ]) +
            (weak > 0 ? tr(', {0} on extended surface', [weak]) : '') +
            steady,
        level,
        corners: bad,
        help: tr(
          'Orange/red corners were measured from far away or off a detected surface. '
          'Drag them to the right place on the plan, or confirm a wall with a tape.',
        ),
        fixes: [const Fix(FixKind.moveCorners), Fix(FixKind.tape, longest)],
      ),
    );
  }

  // 3. Corner angles.
  final angles = <double>[];
  for (var i = 0; i < n; i++) {
    final a = rawCcw[(i - 1 + n) % n], b = rawCcw[i], c = rawCcw[(i + 1) % n];
    final u = (a - b).unit, v = (c - b).unit;
    angles.add(math.acos(u.dot(v).clamp(-1.0, 1.0)) * 180 / math.pi);
  }
  final devs = [
    for (final a in angles)
      (a - 90).abs() < (a - 270).abs() ? (a - 90).abs() : (a - 270).abs(),
  ];
  final maxDev = devs.reduce(math.max);
  if (r.regularize) {
    final sq = r.shapeAt(k);
    final snapped = shapeShift(rawCcw, sq);
    final moved = {
      if (same && sq.length == n)
        for (var i = 0; i < n; i++)
          if ((rawCcw[i] - sq[i]).length > 0.03) i,
    };
    checks.add(
      Check(
        'Corner angles',
        tr(
          'Max deviation from 90°: {0}°. Squaring moved corners by up to {1}.',
          [maxDev.toStringAsFixed(1), _cm(snapped)],
        ),
        snapped < 0.03
            ? CheckLevel.pass
            : (snapped < 0.08 ? CheckLevel.warn : CheckLevel.fail),
        corners: moved,
        help: tr(
          'The room is not quite square, or a corner was placed badly. If the walls really are '
          'angled, turn off squaring. Otherwise drag the highlighted corners.',
        ),
        fixes: [const Fix(FixKind.squaringOff), const Fix(FixKind.moveCorners)],
      ),
    );
  } else {
    checks.add(
      Check(
        'Corner angles',
        tr('Measured angles: {0}', [
          angles.map((a) => '${a.toStringAsFixed(1)}°').join(', '),
        ]),
        CheckLevel.info,
      ),
    );
  }

  // 4. Diagonals (4-corner rooms): a true rectangle has equal diagonals.
  if (n == 4) {
    final d1 = (rawCcw[2] - rawCcw[0]).length,
        d2 = (rawCcw[3] - rawCcw[1]).length;
    final diff = (d1 - d2).abs();
    checks.add(
      Check(
        'Diagonals',
        tr('D1 {0} m, D2 {1} m, difference {2}', [
          d1.toStringAsFixed(3),
          d2.toStringAsFixed(3),
          _cm(diff),
        ]),
        diff < 0.03
            ? CheckLevel.pass
            : (diff < 0.08 ? CheckLevel.warn : CheckLevel.fail),
        corners: same ? {0, 1, 2, 3} : const {},
        help: tr(
          'Unequal diagonals mean one corner is off. Measure the walls with a tape, '
          'or drag the corner that looks wrong.',
        ),
        fixes: [Fix(FixKind.tape, longest), const Fix(FixKind.moveCorners)],
      ),
    );
  }

  // 5. Floor level drift: all floor corners should have the same height.
  if (r.cornerQuality.length >= 2) {
    final ys = r.cornerQuality.map((q) => q.y);
    final spread = ys.reduce(math.max) - ys.reduce(math.min);
    final sorted = ys.toList()..sort();
    final med = sorted[sorted.length ~/ 2];
    checks.add(
      Check(
        'Floor level / drift',
        tr('Corner heights differ by {0}', [_cm(spread)]),
        spread < 0.025
            ? CheckLevel.pass
            : (spread < 0.06 ? CheckLevel.warn : CheckLevel.fail),
        corners: {
          if (same)
            for (var i = 0; i < r.cornerQuality.length && i < n; i++)
              if ((r.cornerQuality[i].y - med).abs() > 0.02)
                r.finalIndexOfRaw(i),
        },
        help: tr(
          'AR tracking drifted while scanning (the highlighted corners are higher/lower). '
          'Check those walls with a tape, or re-scan the room slowly.',
        ),
        fixes: [Fix(FixKind.tape, longest), const Fix(FixKind.moveCorners)],
      ),
    );
  }

  // 6. Re-measured walls.
  final pts = r.points;
  final lens = r.wallLengths;
  for (var mi = 0; mi < r.remeasures.length; mi++) {
    final m = r.remeasures[mi];
    final a = r.mapRaw(m.a), b = r.mapRaw(m.b);
    final wall = nearestWall(pts, (a + b) * 0.5);
    final again = (b - a).length;
    final diff = (again - lens[wall]).abs();
    final ok = diff < math.max(0.015, lens[wall] * 0.005);
    checks.add(
      Check(
        'Re-measure W{0}',
        tr('Scan {0} m, second measure {1} m, difference {2}', [
          lens[wall].toStringAsFixed(3),
          again.toStringAsFixed(3),
          _cm(diff),
        ]),
        ok
            ? CheckLevel.pass
            : (diff < 0.04 ? CheckLevel.warn : CheckLevel.fail),
        args: [wall + 1],
        walls: {wall},
        corners: {wall, (wall + 1) % pts.length},
        help: tr(
          'The two AR measurements of this wall disagree. Enter the real length from a tape '
          '(this fixes the room size), or remove the second measurement if it was taken badly.',
        ),
        fixes: [
          Fix(FixKind.tape, wall),
          Fix(FixKind.deleteCheck, mi),
          const Fix(FixKind.moveCorners),
        ],
      ),
    );
  }
  if (r.remeasures.isEmpty) {
    checks.add(
      Check(
        'Re-measure',
        tr('No wall measured twice. Use "Check wall" during the scan.'),
        CheckLevel.warn,
        walls: {longest},
        help: tr(
          'Without a second measurement errors can not be seen. A tape length on any wall works too.',
        ),
        fixes: [Fix(FixKind.tape, longest)],
      ),
    );
  }

  // 7. Tape / laser comparison.
  if (r.tapeMeasures.isEmpty) {
    checks.add(
      Check(
        'Tape / laser check',
        tr(
          'No reference length entered. Add one on a wall for certified sizes.',
        ),
        CheckLevel.warn,
        walls: {longest},
        help: tr(
          'Measure the longest wall (W{0}) with a tape or laser and type it in. '
          'The whole room is scaled to match.',
          [longest + 1],
        ),
        fixes: [Fix(FixKind.tape, longest)],
      ),
    );
  } else {
    final base = r.uncalibratedLengths;
    final parts = <String>[];
    var worst = 0.0;
    final off = <int>{};
    r.tapeMeasures.forEach((i, tape) {
      if (i >= base.length) return;
      final residual = (lens[i] - tape).abs();
      worst = math.max(worst, residual);
      if (residual > 0.03) off.add(i);
      parts.add(
        tr('W{0}: tape {1}, scan {2}', [
          i + 1,
          tape.toStringAsFixed(3),
          base[i].toStringAsFixed(3),
        ]),
      );
    });
    final scaleErr = (k - 1).abs();
    checks.add(
      Check(
        'Tape / laser check',
        tr('{0}. Scale correction {1}%', [
              parts.join('; '),
              ((k - 1) * 100).toStringAsFixed(2),
            ]) +
            (r.tapeMeasures.length > 1
                ? tr(', worst residual {0}', [_cm(worst)])
                : ''),
        scaleErr > 0.03 || worst > 0.03 ? CheckLevel.warn : CheckLevel.pass,
        walls: off,
        help: tr(
          'Tape lengths disagree with each other after scaling: one wall or one tape value is wrong. '
          'Re-type the tape value, or drag that wall\'s corners.',
        ),
        fixes: [
          if (off.isNotEmpty) Fix(FixKind.tape, off.first),
          const Fix(FixKind.moveCorners),
        ],
      ),
    );
  }

  // 9. Stairs (building-code style rules).
  final geos = r.stairGeometries;
  for (var i = 0; i < geos.length; i++) {
    checks.addAll([
      for (final c in stairChecks(r.stairs[i].name, geos[i]))
        Check(
          c.key,
          c.detail,
          c.level,
          args: c.args,
          help: tr(
            'If this is a measuring mistake, delete the stair and measure it again in the Stairs step. '
            'If the stair really is like this, accept it: it is reported as a defect.',
          ),
          fixes: [Fix(FixKind.deleteStair, i)],
        ),
    ]);
  }

  // 8. Height.
  checks.add(
    r.heightMeasured || r.heightTyped
        ? Check(
            'Ceiling height',
            r.heightMeasured
                ? tr('Measured in AR: {0} m', [r.height.toStringAsFixed(2)])
                : tr('Typed in: {0} m', [r.height.toStringAsFixed(2)]),
            CheckLevel.pass,
          )
        : Check(
            'Ceiling height',
            tr('Not measured: {0} m is only a default', [
              r.height.toStringAsFixed(2),
            ]),
            CheckLevel.warn,
            help: tr(
              'This is the wall height: from the floor up to the ceiling. '
              'Measure it with a tape or laser and tap "Enter height", or measure it '
              'in the scan (Walls step: aim at the top of a wall, just under the ceiling, and press +).',
            ),
            fixes: [const Fix(FixKind.height)],
          ),
  );
  return checks;
}

List<Check> stairChecks(String name, StairGeometry g) {
  final out = <Check>[];
  final rs = g.risers;
  final spread = rs.reduce(math.max) - rs.reduce(math.min);
  out.add(
    Check(
      '{0}: riser evenness',
      tr('{0} steps, risers {1} – {2} (difference {3})', [
        g.count,
        _cm(rs.reduce(math.min)),
        _cm(rs.reduce(math.max)),
        _cm(spread),
      ]),
      spread <= 0.01
          ? CheckLevel.pass
          : (spread <= 0.02 ? CheckLevel.warn : CheckLevel.fail),
      args: [name],
    ),
  );
  final r = g.avgRiser;
  out.add(
    Check(
      '{0}: riser height',
      tr('Average {0} (comfortable 15–19 cm)', [_cm(r)]),
      r >= 0.15 && r <= 0.19
          ? CheckLevel.pass
          : (r >= 0.12 && r <= 0.21 ? CheckLevel.warn : CheckLevel.fail),
      args: [name],
    ),
  );
  if (g.count > 1) {
    final t = g.avgTread;
    out.add(
      Check(
        '{0}: tread depth',
        tr('Average {0} (at least 25 cm, 28 cm recommended)', [_cm(t)]),
        t >= 0.25
            ? CheckLevel.pass
            : (t >= 0.22 ? CheckLevel.warn : CheckLevel.fail),
        args: [name],
      ),
    );
    final b = g.blondel;
    out.add(
      Check(
        '{0}: 2R + T rule',
        tr('{0} (comfortable 60–65 cm), slope {1}°', [
          _cm(b),
          g.angleDeg.toStringAsFixed(1),
        ]),
        b >= 0.60 && b <= 0.65
            ? CheckLevel.pass
            : (b >= 0.57 && b <= 0.68 ? CheckLevel.warn : CheckLevel.fail),
        args: [name],
      ),
    );
  }
  out.add(
    Check(
      '{0}: width',
      tr('{0} m (at least 0.90 m for homes)', [g.width.toStringAsFixed(2)]),
      g.width >= 0.9
          ? CheckLevel.pass
          : (g.width >= 0.75 ? CheckLevel.warn : CheckLevel.fail),
      args: [name],
    ),
  );
  return out;
}

CheckLevel overallLevel(List<Check> checks) {
  if (checks.any((c) => !c.accepted && c.level == CheckLevel.fail))
    return CheckLevel.fail;
  if (checks.any((c) => !c.accepted && c.level == CheckLevel.warn))
    return CheckLevel.warn;
  return CheckLevel.pass;
}

/// Largest distance a corner moved between two versions of the same polygon.
double shapeShift(List<Vec2> a, List<Vec2> b) {
  var m = 0.0;
  for (var i = 0; i < math.min(a.length, b.length); i++) {
    m = math.max(m, (a[i] - b[i]).length);
  }
  return m;
}

int nearestWall(List<Vec2> poly, Vec2 p) {
  var best = 0;
  var bestD = double.infinity;
  for (var i = 0; i < poly.length; i++) {
    final a = poly[i], b = poly[(i + 1) % poly.length];
    final u = (b - a).unit;
    final t = (p - a).dot(u).clamp(0.0, (b - a).length);
    final d = (p - (a + u * t)).length;
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  return best;
}
