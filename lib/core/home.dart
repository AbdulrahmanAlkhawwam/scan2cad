import 'dart:math' as math;

import 'geometry.dart';
import 'models.dart';

/// Rooms are scanned in separate AR sessions, so each has its own
/// coordinates. The home plan puts them together: rooms joined through a
/// shared door sit exactly on both sides of the same wall; rooms not yet
/// joined are lined up to the right until the user connects or drags them.
void autoPlace(Project p) {
  double? maxX;
  double minY = 0;
  for (final r in p.rooms.where((r) => r.placed && r.rawPoints.length >= 3)) {
    for (final v in r.homePoints) {
      maxX = maxX == null ? v.x : math.max(maxX, v.x);
      minY = math.min(minY, v.y);
    }
  }
  var cursor = maxX == null ? 0.0 : maxX + 1.5;
  for (final r in p.rooms.where((r) => !r.placed && r.rawPoints.length >= 3)) {
    final pts = r.points.map((v) => v.rotate(r.homeAngle)).toList();
    final minX = pts.map((v) => v.x).reduce(math.min);
    final width = pts.map((v) => v.x).reduce(math.max) - minX;
    final my = pts.map((v) => v.y).reduce(math.min);
    r.homeOffset = Vec2(cursor - minX + r.wallThickness, minY - my);
    cursor += width + 2 * r.wallThickness + 1.5;
  }
}

/// A door of room [a] that may be the same door as one of room [b].
class DoorMatch {
  final Room a, b;
  final PlacedOpening da, db;
  const DoorMatch(this.a, this.da, this.b, this.db);
  double get widthA => da.end - da.start;
  double get widthB => db.end - db.start;
  double get widthDiff => (widthA - widthB).abs();
}

/// Door pairs between [room] and every other room, best match first.
List<DoorMatch> doorMatches(Project p, Room room) {
  final out = <DoorMatch>[];
  final mine = room.placedOpenings
      .where((o) => o.opening.type == OpeningType.door)
      .toList();
  for (final other in p.rooms) {
    if (identical(other, room)) continue;
    for (final da in other.placedOpenings.where(
      (o) => o.opening.type == OpeningType.door,
    )) {
      for (final db in mine) {
        out.add(DoorMatch(other, da, room, db));
      }
    }
  }
  out.sort((x, y) => x.widthDiff.compareTo(y.widthDiff));
  return out;
}

/// Centre and outward normal of an opening in its room's plan.
(Vec2, Vec2) _doorFrame(Room r, PlacedOpening o) {
  final pts = r.points;
  final a = pts[o.wall], b = pts[(o.wall + 1) % pts.length];
  final u = (b - a).unit;
  return (
    a + u * ((o.start + o.end) / 2),
    u.rightNormal,
  ); // CCW: right = outside
}

/// Moves room m.b so its door is the same door as m.a's, on the other side
/// of the wall (wall thickness apart, facing each other).
void connectByDoor(DoorMatch m) {
  final (ca, na) = _doorFrame(m.a, m.da);
  final (cb, nb) = _doorFrame(m.b, m.db);
  final naHome = na.rotate(m.a.homeAngle);
  final t = (m.a.wallThickness + m.b.wallThickness) / 2;
  final target = m.a.toHome(ca) + naHome * t;
  final want = (naHome * -1).angle;
  m.b.homeAngle = _norm(want - nb.angle);
  m.b.homeOffset = target - cb.rotate(m.b.homeAngle);
  m.a.placed = true;
  m.b.placed = true;
}

double _norm(double a) {
  while (a > math.pi) {
    a -= 2 * math.pi;
  }
  while (a <= -math.pi) {
    a += 2 * math.pi;
  }
  return a;
}

/// Total home figures.
double homeArea(Project p) => p.rooms.fold(0.0, (s, r) => s + r.area);

/// Bounding box of the whole home plan.
(Vec2, Vec2) homeBounds(Project p) {
  final all = [
    for (final r in p.rooms)
      if (r.rawPoints.length >= 3) ...r.homePoints,
  ];
  if (all.isEmpty) return (const Vec2(0, 0), const Vec2(1, 1));
  return (
    Vec2(
      all.map((v) => v.x).reduce(math.min),
      all.map((v) => v.y).reduce(math.min),
    ),
    Vec2(
      all.map((v) => v.x).reduce(math.max),
      all.map((v) => v.y).reduce(math.max),
    ),
  );
}

/// Room whose floor contains [p] (home coordinates), if any.
Room? roomAt(Project project, Vec2 p) {
  for (final r in project.rooms.reversed) {
    if (r.rawPoints.length >= 3 && pointInPolygon(p, r.homePoints)) return r;
  }
  return null;
}

bool pointInPolygon(Vec2 p, List<Vec2> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    if ((a.y > p.y) != (b.y > p.y) &&
        p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
      inside = !inside;
    }
  }
  return inside;
}

/// Places [r] in the home exactly where it was scanned, relative to [anchor]
/// (both rooms come from one AR session, so their raw points share one frame).
void placeFromScan(Room anchor, Room r) {
  if (anchor.rawPoints.length < 3 || r.rawPoints.length < 3) return;
  Vec2 home(Vec2 world) => anchor.toHome(anchor.mapRaw(world));
  double dir(Vec2 v) => math.atan2(v.y, v.x);
  const o = Vec2(0, 0), x = Vec2(1, 0);
  r.homeAngle = dir(home(x) - home(o)) - dir(r.mapRaw(x) - r.mapRaw(o));
  // Match the room's centre, so a small difference in tape scale stays local.
  final c = centroid(r.rawPoints);
  r.homeOffset = home(c) - r.mapRaw(c).rotate(r.homeAngle);
  r.placed = true;
}

/// Adds the rooms of one scan: the first goes next to the home (or alone),
/// the others keep their scanned positions around it.
void addScannedRooms(Project p, List<Room> rooms) {
  rooms = [
    for (final r in rooms)
      if (r.rawPoints.length >= 3) r,
  ];
  if (rooms.isEmpty) return;
  p.rooms.addAll(rooms);
  if (rooms.length == 1) return;
  autoPlace(p);
  rooms.first.placed = true;
  for (final r in rooms.skip(1)) {
    placeFromScan(rooms.first, r);
  }
}
