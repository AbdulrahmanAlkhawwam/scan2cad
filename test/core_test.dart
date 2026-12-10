import 'dart:math' as math;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:room_scan_cad/core/dxf_writer.dart';
import 'package:room_scan_cad/core/geometry.dart';
import 'package:room_scan_cad/core/models.dart';
import 'package:room_scan_cad/core/settings.dart';
import 'package:room_scan_cad/core/opening_tracker.dart';
import 'package:room_scan_cad/core/report.dart';
import 'package:room_scan_cad/core/stairs.dart';
import 'package:room_scan_cad/core/home.dart';
import 'package:room_scan_cad/core/validation.dart';

/// A slightly crooked 4 x 3 m room, as a shaky AR scan would give it (clockwise).
Room sampleRoom() => Room(
  name: 'Living room',
  rawPoints: const [
    Vec2(0.00, 0.00),
    Vec2(0.03, 3.01),
    Vec2(4.02, 2.97),
    Vec2(3.98, -0.02),
  ],
  height: 2.75,
  openings: [
    Opening(
      type: OpeningType.door,
      a: const Vec2(1.0, -0.01),
      b: const Vec2(1.9, 0.0),
      bottom: 0,
      top: 2.1,
    ),
    Opening(
      type: OpeningType.window,
      a: const Vec2(4.0, 1.0),
      b: const Vec2(4.0, 2.2),
      bottom: 0.9,
      top: 2.1,
    ),
  ],
);

Room lShaped() => Room(
  name: 'L room',
  rawPoints: const [
    Vec2(0, 0),
    Vec2(5, 0),
    Vec2(5, 2),
    Vec2(2, 2),
    Vec2(2, 4),
    Vec2(0, 4),
  ],
);

void main() {
  test('regularize makes square corners and keeps size', () {
    final r = sampleRoom();
    final p = r.points;
    expect(signedArea(p), greaterThan(0)); // CCW
    for (var i = 0; i < p.length; i++) {
      final a = p[(i - 1 + p.length) % p.length],
          b = p[i],
          c = p[(i + 1) % p.length];
      expect((b - a).unit.dot((c - b).unit).abs(), lessThan(1e-9));
      expect(
        ((b - a).x.abs() < 1e-9) || ((b - a).y.abs() < 1e-9),
        isTrue,
      ); // axis aligned
    }
    expect(r.area, closeTo(12.0, 0.15));
    expect(r.perimeter, closeTo(14.0, 0.1));
  });

  test('L-shaped area and triangulation', () {
    final r = lShaped();
    expect(r.area, closeTo(14, 1e-9));
    final tris = triangulate(r.points);
    expect(tris.length, 4);
    final sum = tris.fold(
      0.0,
      (s, t) => s + polygonArea([for (final k in t) r.points[k]]),
    );
    expect(sum, closeTo(14, 1e-9));
  });

  test('offset polygon is outside by wall thickness', () {
    final p = lShaped().points;
    final o = offsetPolygon(p, 0.2);
    expect(polygonArea(o), greaterThan(polygonArea(p)));
    expect(o.first.x, closeTo(-0.2, 1e-9));
    expect(o.first.y, closeTo(-0.2, 1e-9));
  });

  test('openings snap to the right walls', () {
    final ops = sampleRoom().placedOpenings;
    expect(ops.length, 2);
    final door = ops.firstWhere((o) => o.opening.type == OpeningType.door);
    expect(door.end - door.start, closeTo(0.9, 0.03));
  });

  test('DXF output is well formed and files are written', () async {
    final project = Project(
      name: 'Sample',
      rooms: [
        sampleRoom(),
        lShaped()
          ..stairs.add(
            Stair(
              name: 'Stair 1',
              left: const Vec2(3.0, 0.3),
              right: const Vec2(4.0, 0.3),
              firstHeight: 0.17,
              nosings: [for (var i = 1; i < 5; i++) Vec2(3.5, 0.3 + 0.28 * i)],
              heights: [for (var i = 2; i <= 5; i++) 0.17 * i],
            ),
          ),
      ],
    );
    // L room has the other side of the living room's door: join them into one home.
    project.rooms[1].openings.add(
      Opening(
        type: OpeningType.door,
        a: const Vec2(0.6, 0),
        b: const Vec2(1.5, 0),
        bottom: 0,
        top: 2.1,
      ),
    );
    connectByDoor(doorMatches(project, project.rooms[1]).first);
    final d2 = DxfExporter().plan2d(project);
    final d3 = DxfExporter().model3d(project);
    for (final d in [d2, d3]) {
      final lines = d.trimRight().split('\n');
      expect(lines.length.isEven, isTrue);
      expect(lines.last, 'EOF');
    }
    expect(d2.contains('ARC'), isTrue);
    expect(d3.contains('3DFACE'), isTrue);
    final out = Platform.environment['DXF_OUT'];
    if (out != null) {
      File('$out/sample_plan.dxf').writeAsStringSync(d2);
      File('$out/sample_3d.dxf').writeAsStringSync(d3);
      File('$out/sample_sizes.pdf')
          .writeAsBytesSync(await buildReportPdf(project));
    }
  });

  test('validation: good square room passes key checks', () {
    final r = lShaped()
      ..remeasures.add(Remeasure(const Vec2(0, 0), const Vec2(5.005, 0)))
      ..tapeMeasures[0] = 5.0
      ..heightMeasured = true
      ..cornerQuality.addAll([
        for (var i = 0; i < 6; i++)
          CornerQuality(distance: 2, inPolygon: true, y: 0.004 * i),
      ]);
    final checks = validateRoom(r);
    expect(checks.where((c) => c.level == CheckLevel.fail), isEmpty);
    expect(overallLevel(checks), CheckLevel.pass);
  });

  test('validation catches bad diagonals, drift and a bad re-measure', () {
    final r =
        Room(
            name: 'bad',
            rawPoints: const [Vec2(0, 0), Vec2(4, 0), Vec2(4.3, 3), Vec2(0, 3)],
          )
          ..remeasures.add(Remeasure(const Vec2(0, 0), const Vec2(3.8, 0)))
          ..cornerQuality.addAll([
            for (var i = 0; i < 4; i++)
              CornerQuality(distance: 2, inPolygon: true, y: 0.03 * i),
          ]);
    final checks = validateRoom(r);
    String lvl(String t) =>
        checks.firstWhere((c) => c.title.startsWith(t)).level.name;
    expect(lvl('Diagonals'), 'fail');
    expect(lvl('Floor level'), 'fail');
    expect(lvl('Re-measure'), 'fail');
    expect(overallLevel(checks), CheckLevel.fail);
  });

  test('tape calibration scales the room', () {
    final r = Room(
      name: 'cal',
      rawPoints: const [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)],
      regularize: false,
    );
    final w = r.wallLengths.indexWhere((l) => (l - 4).abs() < 1e-6);
    r.tapeMeasures[w] = 4.04; // scan is 1% short
    expect(r.calibration, closeTo(1.01, 1e-9));
    expect(r.area, closeTo(12 * 1.01 * 1.01, 1e-6));
  });

  test('json round trip keeps photos, checks and tape', () {
    final r = sampleRoom()
      ..photos.add(RoomPhoto(path: '/x.jpg', label: 'Corner A', corner: 0))
      ..tapeMeasures[1] = 3.0
      ..remeasures.add(Remeasure(const Vec2(0, 0), const Vec2(1, 0)));
    final back = Room.fromJson(r.toJson());
    expect(back.photos.single.corner, 0);
    expect(back.tapeMeasures[1], 3.0);
    expect(back.remeasures.length, 1);
    expect(back.area, closeTo(r.area, 1e-9));
  });

  group('door/window tracker', () {
    // A door 0.9 m wide, 2.05 m high, on the wall z = -2 (plan y = 2), floor at y = 0.
    List<List<double>> door(double dx, double noise) => [
      [1.0 + dx + noise, 0.01, -2.0],
      [1.9 + dx - noise, 0.0, -2.0],
      [1.9 + dx, 2.05 + noise, -2.0],
      [1.0 + dx, 2.04, -2.0],
    ];

    test('size filters reject implausible boxes', () {
      expect(Observation.fromCorners('door', door(0, 0), 0, 0.8), isNotNull);
      // 3 m wide "door" -> rejected
      expect(
        Observation.fromCorners(
          'door',
          [
            [0, 0, -2],
            [3, 0, -2],
            [3, 2, -2],
            [0, 2, -2],
          ],
          0,
          0.8,
        ),
        isNull,
      );
      // window touching the floor -> rejected
      expect(
        Observation.fromCorners(
          'window',
          [
            [0, 0, -2],
            [1, 0, -2],
            [1, 1.2, -2],
            [0, 1.2, -2],
          ],
          0,
          0.8,
        ),
        isNull,
      );
    });

    test('confirms only after 3 consistent sightings and averages them', () {
      final t = OpeningTracker();
      expect(
        t.observe(Observation.fromCorners('door', door(0, 0.02), 0, 0.7)!),
        isNull,
      );
      expect(
        t.observe(Observation.fromCorners('door', door(0.01, -0.02), 0, 0.7)!),
        isNull,
      );
      final c = t.observe(
        Observation.fromCorners('door', door(-0.01, 0), 0, 0.7)!,
      );
      expect(c, isNotNull);
      expect(c!.width, closeTo(0.9, 0.03));
      expect(c.bottom, 0);
      expect(c.top, closeTo(2.05, 0.02));
      // a different door 2 m away is a new candidate
      expect(
        t.observe(Observation.fromCorners('door', door(2.0, 0), 0, 0.7)!),
        isNull,
      );
      expect(t.candidates.length, 2);
    });
  });

  group('stairs', () {
    // 5 steps: riser 17.5 cm, tread 28 cm, width 1.0 m, walking towards +y.
    Stair good() => Stair(
      name: 'S1',
      left: const Vec2(0, 0),
      right: const Vec2(1, 0),
      firstHeight: 0.175,
      nosings: [for (var i = 1; i < 5; i++) Vec2(0.5, 0.28 * i)],
      heights: [for (var i = 2; i <= 5; i++) 0.175 * i],
    );

    test('geometry: risers, treads, run, Blondel', () {
      final g = StairGeometry.of(good(), (v) => v)!;
      expect(g.count, 5);
      expect(g.width, closeTo(1.0, 1e-9));
      for (final r in g.risers) {
        expect(r, closeTo(0.175, 1e-9));
      }
      expect(g.avgTread, closeTo(0.28, 1e-9));
      expect(g.totalRise, closeTo(0.875, 1e-9));
      expect(g.blondel, closeTo(0.63, 1e-9));
      expect(g.u.y, closeTo(1, 1e-9)); // walks up towards +y
    });

    test('checks pass for a good stair and fail for a bad one', () {
      final ok = stairChecks('S1', StairGeometry.of(good(), (v) => v)!);
      expect(ok.where((c) => c.level != CheckLevel.pass), isEmpty);
      final bad = good()..heights[1] = 0.175 * 3 + 0.04; // one riser 4 cm off
      final checks = stairChecks('S1', StairGeometry.of(bad, (v) => v)!);
      expect(checks.first.level, CheckLevel.fail);
    });

    test('stairs appear in DXF 2D and 3D', () {
      final room = lShaped()..stairs.add(good());
      final p = Project(name: 'S', rooms: [room]);
      expect(DxfExporter().plan2d(p).contains('STAIRS'), isTrue);
      expect(DxfExporter().model3d(p).contains('3D_STAIRS'), isTrue);
    });
  });

  group('editing', () {
    test('setting a wall length keeps the room square', () {
      final r = Room(
        name: 'e',
        rawPoints: const [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)],
      );
      final i = r.wallLengths.indexWhere((l) => (l - 4).abs() < 1e-6);
      r.setWallLength(i, 4.5);
      expect(r.wallLengths[i], closeTo(4.5, 1e-6));
      expect(r.area, closeTo(4.5 * 3, 1e-6));
    });

    test('moving and deleting corners keeps openings and photos', () {
      final r = sampleRoom()
        ..photos.add(RoomPhoto(path: 'p', label: 'A', corner: 0));
      final before = r.placedOpenings.length;
      final p0 = r.points[0];
      r.moveCorner(0, p0 + const Vec2(0.1, 0));
      expect(r.points[0].x, closeTo(p0.x + 0.1, 1e-6));
      expect(r.placedOpenings.length, before);
      expect(r.photos.single.corner, isNotNull);
      final r2 = lShaped();
      r2.deleteCorner(0);
      expect(r2.points.length, 5);
    });

    test('point quality levels', () {
      expect(
        qualityLevel(CornerQuality(distance: 2, inPolygon: true, y: 0)),
        0,
      );
      expect(
        qualityLevel(CornerQuality(distance: 2, inPolygon: false, y: 0)),
        1,
      );
      expect(
        qualityLevel(CornerQuality(distance: 4.5, inPolygon: true, y: 0)),
        2,
      );
    });
  });

  group('one home', () {
    test('joining by a shared door puts rooms on both sides of the wall', () {
      // Room A 4x3 with a door on its right wall; room B 3x3 (scanned in its
      // own, rotated frame) with a door on one wall.
      final a = Room(
        name: 'A',
        rawPoints: const [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)],
        openings: [
          Opening(
            type: OpeningType.door,
            a: const Vec2(4, 1),
            b: const Vec2(4, 1.9),
            bottom: 0,
            top: 2.1,
          ),
        ],
      );
      final b = Room(
        name: 'B',
        rawPoints: const [Vec2(10, 10), Vec2(10, 13), Vec2(7, 13), Vec2(7, 10)],
        openings: [
          Opening(
            type: OpeningType.door,
            a: const Vec2(8, 10),
            b: const Vec2(8.9, 10),
            bottom: 0,
            top: 2.1,
          ),
        ],
      );
      final p = Project(name: 'H', rooms: [a, b]);
      final m = doorMatches(p, b);
      expect(m, isNotEmpty);
      connectByDoor(m.first);
      // Door centres face each other one wall thickness apart, and floors don't overlap.
      Vec2 doorMid(Room r) {
        final o = r.placedOpenings.first;
        final pts = r.points;
        final u = (pts[(o.wall + 1) % pts.length] - pts[o.wall]).unit;
        return r.toHome(pts[o.wall] + u * ((o.start + o.end) / 2));
      }

      expect((doorMid(a) - doorMid(b)).length, closeTo(a.wallThickness, 1e-6));
      for (final v in b.homePoints) {
        expect(
          pointInPolygon(v + (centroid(b.homePoints) - v) * 0.01, a.homePoints),
          isFalse,
        );
      }
      expect(a.placed && b.placed, isTrue);
      final dxf = DxfExporter().plan2d(p);
      expect(dxf.contains('2 rooms'), isTrue);
    });
  });

  group('check fixes', () {
    test('problems carry location and fixes; accepting clears them', () {
      final r = Room(
        name: 'x',
        rawPoints: const [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)],
      );
      final tape = validateRoom(r)
          .firstWhere((c) => c.title == 'Tape / laser check');
      expect(tape.isProblem, isTrue);
      expect(tape.fixes.first.kind, FixKind.tape);
      expect(tape.walls, isNotEmpty);
      r.acceptedChecks.addAll(
        validateRoom(r).where((c) => c.isProblem).map((c) => c.title),
      );
      expect(validateRoom(r).where((c) => c.isProblem), isEmpty);
      expect(overallLevel(validateRoom(r)), CheckLevel.pass);
    });

    test('double tap gives a delete-corner fix', () {
      final r = Room(
        name: 'x',
        regularize: false,
        rawPoints: const [
          Vec2(0, 0),
          Vec2(4, 0),
          Vec2(4.1, 0.05),
          Vec2(4, 3),
          Vec2(0, 3),
        ],
      );
      final o = validateRoom(r).firstWhere((c) => c.title == 'Outline');
      expect(o.level, CheckLevel.fail);
      final del = o.fixes.firstWhere((f) => f.kind == FixKind.deleteCorner);
      r.deleteCorner(del.target!);
      expect(
        validateRoom(r).firstWhere((c) => c.title == 'Outline').level,
        CheckLevel.pass,
      );
    });
  });

  test('clean up removes repeated and straight-line corners', () {
    final r = Room(
      name: 'c',
      regularize: false,
      rawPoints: const [
        Vec2(0, 0),
        Vec2(2, 0.01),
        Vec2(4, 0),
        Vec2(4.05, 0.02),
        Vec2(4, 3),
        Vec2(0, 3),
      ],
    );
    expect(
      validateRoom(r).any((c) => c.fixes.any((f) => f.kind == FixKind.cleanUp)),
      isTrue,
    );
    expect(r.cleanUp(), 2);
    expect(r.points.length, 4);
    expect(r.area, closeTo(12, 0.15));
  });

  test('a typed ceiling height clears the height check', () {
    final r = sampleRoom()
      ..heightMeasured = false
      ..heightTyped = false;
    Check h() => validateRoom(r).firstWhere((c) => c.title == 'Ceiling height');
    expect(h().level, CheckLevel.warn);
    r
      ..height = 2.65
      ..heightTyped = true;
    expect(h().level, CheckLevel.pass);
    expect(Room.fromJson(r.toJson()).heightTyped, true);
  });

  test('rooms from one scan are placed together as scanned', () {
    const a = 0.35; // the scan is at an angle in AR space
    List<Vec2> rot(List<Vec2> p) => [
      for (final v in p) v.rotate(a) + const Vec2(1.5, -2),
    ];
    final living = Room(
      name: 'Living',
      rawPoints: rot(const [Vec2(0, 0), Vec2(5, 0), Vec2(5, 4), Vec2(0, 4)]),
    );
    final kitchen = Room(
      name: 'Kitchen',
      rawPoints: rot(const [
        Vec2(5.2, 0),
        Vec2(8.2, 0),
        Vec2(8.2, 3),
        Vec2(5.2, 3),
      ]),
    );
    final p = Project(name: 'x', rooms: []);
    addScannedRooms(p, [living, kitchen]);
    expect(p.rooms.length, 2);
    expect(kitchen.placed, true);
    // Every kitchen corner lands where the living room's frame puts that world point.
    for (final w in kitchen.rawPoints) {
      final viaKitchen = kitchen.toHome(kitchen.mapRaw(w));
      final viaLiving = living.toHome(living.mapRaw(w));
      expect((viaKitchen - viaLiving).length, lessThan(0.01));
    }
    // The 20 cm wall between them is kept.
    final gap =
        kitchen.homePoints.map((v) => v.x).reduce(math.min) -
        living.homePoints.map((v) => v.x).reduce(math.max);
    expect(gap, closeTo(0.2, 0.02));
    expect(p.totalArea, closeTo(20 + 9, 0.01));
  });

  test('corner spread is saved and shown in the capture check', () {
    final q = CornerQuality(
      distance: 1.5,
      inPolygon: true,
      y: 0,
      spread: 0.008,
    );
    final back = CornerQuality.fromJson(q.toJson());
    expect(back.spread, closeTo(0.008, 1e-9));
    expect(
      CornerQuality.fromJson({'distance': 1, 'inPolygon': true, 'y': 0}).spread,
      isNull,
    );
    final r = Room(
      name: 'R',
      rawPoints: [Vec2(0, 0), Vec2(3, 0), Vec2(3, 2), Vec2(0, 2)],
      cornerQuality: List.generate(4, (_) => q),
    );
    final c = validateRoom(r).firstWhere((c) => c.title == 'Capture quality');
    expect(c.detail, contains('within ±0.8 cm'));
  });

  test('settings survive a save/load round trip, bad values are clamped', () {
    final a = AppSettings()
      ..autoDetect = false
      ..detectLevel = 2
      ..steadyCm = 3
      ..defaultHeight = 2.6
      ..units = DxfUnits.meters;
    final b = AppSettings.fromJson(a.toJson());
    expect(b.autoDetect, isFalse);
    expect(b.detectThreshold, 0.25);
    expect(b.steadyCm, 3);
    expect(b.defaultHeight, 2.6);
    expect(b.units, DxfUnits.meters);
    final c = AppSettings.fromJson({'steadyCm': 50, 'defaultHeight': 'x'});
    expect(c.steadyCm, 5);
    expect(c.defaultHeight, 2.8);
  });
}
