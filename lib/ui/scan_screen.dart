import 'dart:io';
import 'dart:math' as math;

import 'package:ar_flutter_plugin_2/ar_flutter_plugin.dart';
import 'package:ar_flutter_plugin_2/datatypes/config_planedetection.dart';
import 'package:ar_flutter_plugin_2/managers/ar_anchor_manager.dart';
import 'package:ar_flutter_plugin_2/managers/ar_location_manager.dart';
import 'package:ar_flutter_plugin_2/managers/ar_object_manager.dart';
import 'package:ar_flutter_plugin_2/managers/ar_session_manager.dart';
import 'package:ar_flutter_plugin_2/models/ar_hittest_result.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/geometry.dart';
import '../core/models.dart';
import '../core/opening_tracker.dart';
import '../core/stairs.dart';
import 'plan_painter.dart';

/// The guided order of a room scan.
enum ScanStep { floor, walls, doors, windows, stairs }

/// What the + button does inside the Walls step.
enum WallTool { height, check }

/// A point in AR world space (metres).
class P3 {
  final double x, y, z;
  const P3(this.x, this.y, this.z);
  Vec2 get plan => Vec2(x, -z);
  List<double> get list => [x, y, z];
}

/// Live result of the aim at the screen centre.
class Aim {
  final bool hit;
  final P3? p;
  final String plane;
  final bool inPolygon;
  final double distance;
  final String tracking;
  final String failure;
  final double brightness;
  final List<P3> hints;
  const Aim({
    this.hit = false,
    this.p,
    this.plane = '',
    this.inPolygon = false,
    this.distance = 0,
    this.tracking = 'PAUSED',
    this.failure = 'NONE',
    this.brightness = -1,
    this.hints = const [],
  });

  factory Aim.fromMap(Map<String, dynamic> m) {
    P3 p3(List l) => P3(
      (l[0] as num).toDouble(),
      (l[1] as num).toDouble(),
      (l[2] as num).toDouble(),
    );
    return Aim(
      hit: m['hit'] == true,
      p: m['hit'] == true
          ? P3(
              (m['x'] as num).toDouble(),
              (m['y'] as num).toDouble(),
              (m['z'] as num).toDouble(),
            )
          : null,
      plane: m['plane'] as String? ?? '',
      inPolygon: m['inPolygon'] == true,
      distance: (m['distance'] as num?)?.toDouble() ?? 0,
      tracking: m['tracking'] as String? ?? 'PAUSED',
      failure: m['failure'] as String? ?? 'NONE',
      brightness: (m['brightness'] as num?)?.toDouble() ?? -1,
      hints: [for (final h in (m['hints'] as List? ?? [])) p3(h as List)],
    );
  }
}

/// Stair being measured: width ends, then step edges.
class _StairDraft {
  P3? left, right;
  final List<P3> noses = [];
}

/// Live camera AR scan of one room, in steps:
/// 1 Floor (corners) → 2 Walls (height, checks) → 3 Doors → 4 Windows → 5 Stairs.
/// Fixed scan state for README screenshots (no camera, no AR session).
class ScanDemo {
  final ImageProvider background;
  final ScanStep step;
  final List<P3> corners;
  final List<int> levels;
  final Aim aim;
  final List<Map<String, dynamic>> boxes;
  final String status;
  final bool closed;
  final List<Opening> openings;
  const ScanDemo({
    this.openings = const [],
    required this.background,
    required this.step,
    required this.corners,
    required this.levels,
    required this.aim,
    this.boxes = const [],
    required this.status,
    this.closed = false,
  });
}

class ScanScreen extends StatefulWidget {
  final String roomName;
  final ScanDemo? demo;
  const ScanScreen({super.key, required this.roomName, this.demo});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  static const _previewHeight = 2.6;
  static const _dupDistance = 0.15;
  static const _snapDistance = 0.2;
  final String _roomId = DateTime.now().microsecondsSinceEpoch.toString();

  ARSessionManager? _session;
  ScanStep _step = ScanStep.floor;
  WallTool _wallTool = WallTool.height;
  Aim _aim = const Aim();
  final List<P3> _corners = [];
  final List<CornerQuality> _quality = [];
  final List<Opening> _openings = [];
  final List<Remeasure> _checks = [];
  final List<RoomPhoto> _photos = [];
  final List<Stair> _stairs = [];
  _StairDraft _stair = _StairDraft();
  double? _floorY;
  double _height = 2.8;
  bool _heightMeasured = false;
  bool _closed = false;
  P3? _pending; // first point of an opening / check
  int? _fixCorner; // corner being re-placed
  bool _torch = false;
  bool _autoTorchTried = false;
  bool? _torchSupported;
  bool _planeFound = false;
  String _status =
      'Step 1 · Floor: move the phone slowly over the floor to detect it…';

  bool _autoDetect = true;
  bool? _detectorReady;
  List<Map<String, dynamic>> _boxes = const [];
  final OpeningTracker _tracker = OpeningTracker();

  /// Undo history entries: corner | fix:<i>:<x>:<y>:<z> | close | height | opening | check | stair.
  final List<String> _history = [];
  final List<CornerQuality> _fixQualityBackup = [];
  double _heightBefore = 2.8;
  bool _heightMeasuredBefore = false;

  @override
  void initState() {
    super.initState();
    final d = widget.demo;
    if (d == null) return;
    _step = d.step;
    _closed = d.closed;
    _corners.addAll(d.corners);
    _floorY = d.corners.isEmpty ? null : d.corners.first.y;
    for (final l in d.levels) {
      _quality.add(
        CornerQuality(
          distance: l == 0 ? 1.5 : (l == 1 ? 3.5 : 4.5),
          inPolygon: l == 0,
          y: 0,
        ),
      );
    }
    _aim = d.aim;
    _boxes = d.boxes;
    _status = d.status;
    _openings.addAll(d.openings);
    _planeFound = true;
    _detectorReady = true;
  }

  @override
  void dispose() {
    _session?.setDetection(false);
    _session?.setAimEnabled(false);
    _session?.dispose();
    super.dispose();
  }

  void _onARViewCreated(
    ARSessionManager session,
    ARObjectManager objects,
    ARAnchorManager anchors,
    ARLocationManager location,
  ) {
    _session = session;
    session.onInitialize(
      showFeaturePoints: false,
      showPlanes: true,
      showWorldOrigin: false,
      handleTaps: true,
      showAnimatedGuide: true,
    );
    objects.onInitialize();
    session.onPlaneOrPointTap = _onTap;
    session.onPlaneDetected = (count) {
      if (!_planeFound && mounted) {
        setState(() {
          _planeFound = true;
          _status =
              'Step 1 · Floor: aim the ring at the first floor corner and press +. '
              'Green dots are suggested corners.';
        });
      }
    };
    session.onAim = (m) {
      if (!mounted) return;
      final aim = Aim.fromMap(m);
      _maybeAutoTorch(aim);
      setState(() => _aim = aim);
    };
    session.onDetections = _onDetections;
    session.onDetectorStatus = (st) {
      if (!mounted) return;
      setState(() {
        _detectorReady = st['ready'] == true;
        if (_detectorReady == false) {
          // No model in this build (or it failed): switch auto-detect off
          // quietly; doors/windows are marked by hand.
          _autoDetect = false;
          _boxes = const [];
        }
      });
    };
    session.setAimEnabled(true);
    session.setDetection(_autoDetect);
  }

  // ---------------- light / tracking ----------------

  bool get _tooDark =>
      _aim.failure == 'INSUFFICIENT_LIGHT' ||
      (_aim.brightness >= 0 && _aim.brightness < 45);

  Future<void> _maybeAutoTorch(Aim aim) async {
    final dark =
        aim.failure == 'INSUFFICIENT_LIGHT' ||
        (aim.brightness >= 0 && aim.brightness < 45);
    if (dark && !_torch && !_autoTorchTried) {
      _autoTorchTried = true;
      await _setTorch(true);
    }
  }

  Future<void> _setTorch(bool on) async {
    final ok = await _session?.setTorch(on) ?? false;
    if (!mounted) return;
    setState(() {
      _torchSupported = ok;
      if (ok) _torch = on;
    });
  }

  String? get _trackingTip {
    if (_tooDark) {
      if (_torch) return 'Still dark: turn on the room lights too.';
      if (_torchSupported == false)
        return 'Too dark: turn on the room lights (flash not available).';
      return 'Too dark: press the flash button or turn on the lights.';
    }
    switch (_aim.failure) {
      case 'EXCESSIVE_MOTION':
        return 'Moving too fast: move the phone slowly.';
      case 'INSUFFICIENT_FEATURES':
        return 'Surface has no texture: aim at the floor edge, or add an object as reference.';
      case 'CAMERA_UNAVAILABLE':
        return 'Camera busy: close other camera apps.';
      case 'BAD_STATE':
        return 'AR restarting: hold still for a moment.';
    }
    if (_aim.tracking != 'TRACKING')
      return 'Looking for surfaces: move slowly side to side.';
    return null;
  }

  // ---------------- quality / snapping ----------------

  /// Suggested corner near the aim (floor step only), or null.
  P3? get _snapHint {
    final p = _aim.p;
    if (p == null ||
        !(_step == ScanStep.floor && !_closed || _fixCorner != null))
      return null;
    P3? best;
    var bestD = _snapDistance;
    for (final h in _aim.hints) {
      final d = (h.plan - p.plan).length;
      if (d < bestD) {
        bestD = d;
        best = h;
      }
    }
    return best;
  }

  /// 0 good, 1 weak, 2 poor, for the current aim.
  int get _aimLevel {
    if (!_aim.hit) return 2;
    if (_snapHint != null) return 0;
    return qualityLevel(
      CornerQuality(distance: _aim.distance, inPolygon: _aim.inPolygon, y: 0),
    );
  }

  Color _levelColor(int l) => switch (l) {
    0 => Colors.greenAccent,
    1 => Colors.orangeAccent,
    _ => Colors.redAccent,
  };

  // ---------------- automatic doors / windows ----------------

  void _onDetections(Map<String, dynamic> m) {
    if (!mounted || !_autoDetect) return;
    final items = [
      for (final e in (m['items'] as List? ?? []))
        Map<String, dynamic>.from(e as Map),
    ];
    setState(() => _boxes = items);
    final f = _floorY;
    if (f == null) return;
    for (final it in items) {
      final corners = it['corners'] as List?;
      if (corners == null) continue;
      final obs = Observation.fromCorners(
        it['label'] as String,
        [
          for (final c in corners)
            [for (final v in c as List) (v as num).toDouble()],
        ],
        f,
        (it['score'] as num).toDouble(),
      );
      if (obs == null) continue;
      final confirmed = _tracker.observe(obs);
      if (confirmed != null) _maybeAutoAdd(confirmed);
    }
  }

  /// Doors are added in the Doors step, windows in the Windows step
  /// (in that order); earlier sightings wait until their step.
  void _maybeAutoAdd(Candidate c) {
    final wanted = c.type == OpeningType.door
        ? ScanStep.doors
        : ScanStep.windows;
    if (!_closed || _step != wanted || c.added) return;
    _autoAdd(c);
  }

  void _autoAdd(Candidate c) {
    c.added = true;
    final poly = ensureCcw([for (final p in _corners) p.plan]);
    if (poly.length < 3) return;
    var near = double.infinity;
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final u = (b - a).unit;
      final t = (c.mid - a).dot(u).clamp(0.0, (b - a).length);
      near = math.min(near, (c.mid - (a + u * t)).length);
    }
    if (near > 0.4) return; // not on a wall (furniture, other room)
    for (final o in _openings) {
      if (((o.a + o.b) * 0.5 - c.mid).length < 0.35) return; // already there
    }
    final o = c.toOpening();
    setState(() {
      _openings.add(o);
      _history.add('opening');
      _status =
          '${o.type == OpeningType.door ? 'Door' : 'Window'} found automatically: '
          '${o.width.toStringAsFixed(2)} × ${(o.top - o.bottom).toStringAsFixed(2)} m. Undo removes it.';
    });
    _snap('Auto ${o.type.name} ${_openings.length}');
    _updateGuides();
  }

  void _toggleAuto() {
    if (_detectorReady == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Automatic doors/windows are not available in this version. '
            'Mark them by hand: bottom corner, then the opposite top corner.',
          ),
        ),
      );
      return;
    }
    setState(() {
      _autoDetect = !_autoDetect;
      if (!_autoDetect) _boxes = const [];
    });
    _session?.setDetection(_autoDetect);
  }

  // ---------------- capturing ----------------

  void _onTap(List<ARHitTestResult> hits) {
    if (hits.isEmpty) return;
    final t = hits.first.worldTransform.getTranslation();
    _addPoint(
      P3(t.x, t.y, t.z),
      inPolygon: true,
      distance: hits.first.distance,
    );
  }

  void _addFromAim() {
    final hint = _snapHint;
    if (hint != null) {
      _addPoint(hint, inPolygon: true, distance: _aim.distance, snapped: true);
      return;
    }
    final p = _aim.p;
    if (!_aim.hit || p == null) {
      setState(
        () => _status = 'The ring is not on a surface. Move until it appears.',
      );
      return;
    }
    _addPoint(p, inPolygon: _aim.inPolygon, distance: _aim.distance);
  }

  String _letter(int i) => cornerLabel(i);

  void _addPoint(
    P3 p, {
    required bool inPolygon,
    required double distance,
    bool snapped = false,
  }) {
    if (distance > 5) {
      setState(
        () => _status =
            'Too far (${distance.toStringAsFixed(1)} m). Move closer than 4 m.',
      );
      return;
    }
    final quality = CornerQuality(
      distance: distance,
      inPolygon: inPolygon,
      y: p.y - (_floorY ?? p.y),
    );

    // Re-placing an existing corner.
    final fix = _fixCorner;
    if (fix != null) {
      final old = _corners[fix];
      _corners[fix] = P3(p.x, _floorY ?? p.y, p.z);
      _fixQualityBackup.add(_quality[fix]);
      _quality[fix] = quality;
      _history.add('fix:$fix:${old.x}:${old.y}:${old.z}');
      _photos.removeWhere((ph) => ph.corner == fix);
      _snap('Corner ${_letter(fix)}', corner: fix);
      setState(() {
        _fixCorner = null;
        _status =
            'Corner ${_letter(fix)} moved${snapped ? ' to the suggested corner' : ''}.';
      });
      _updateGuides();
      return;
    }

    switch (_step) {
      case ScanStep.floor:
        if (_closed) return;
        if (_corners.length >= 3 &&
            (p.plan - _corners.first.plan).length < 0.2) {
          setState(_close);
          _updateGuides();
          return;
        }
        for (var i = 0; i < _corners.length; i++) {
          if ((p.plan - _corners[i].plan).length < _dupDistance) {
            setState(
              () => _status =
                  'Corner ${_letter(i)} is already measured here. '
                  'Aim at a new corner, or tap it on the mini-map to move it.',
            );
            return;
          }
        }
        _floorY ??= p.y;
        _corners.add(P3(p.x, _floorY!, p.z));
        _quality.add(quality);
        _history.add('corner');
        final n = _corners.length;
        _snap('Corner ${_letter(n - 1)}', corner: n - 1);
        final lvl = qualityLevel(quality);
        _status = n == 1
            ? 'Corner A set. Aim at the next corner.'
            : 'Corner ${_letter(n - 1)}: wall '
                  '${(_corners[n - 1].plan - _corners[n - 2].plan).length.toStringAsFixed(3)} m'
                  '${snapped ? '  (snapped to suggested corner)' : ''}'
                  '${lvl == 1 ? '  ⚠ weak point, move closer' : ''}${lvl == 2 ? '  ✗ poor point' : ''}';
      case ScanStep.walls:
        if (_wallTool == WallTool.height) {
          final h = p.y - (_floorY ?? p.y);
          if (h < 1.5 || h > 8) {
            _status =
                'Height ${h.toStringAsFixed(2)} m looks wrong. Aim at the top of a wall.';
          } else {
            _heightBefore = _height;
            _heightMeasuredBefore = _heightMeasured;
            _history.add('height');
            _height = h;
            _heightMeasured = true;
            _snap('Height ${h.toStringAsFixed(2)} m');
            _status =
                'Height = ${h.toStringAsFixed(3)} m. Optional: "Check wall" to measure a wall '
                'again, then Next.';
          }
        } else {
          final first = _pending;
          if (first == null) {
            _pending = p;
            _status = 'Check: now aim at the other end of the same wall.';
          } else {
            final rm = Remeasure(first.plan, p.plan);
            _checks.add(rm);
            _history.add('check');
            _pending = null;
            _snap('Check ${_checks.length}');
            _status = _checkResult(rm);
          }
        }
      case ScanStep.doors:
      case ScanStep.windows:
        final door = _step == ScanStep.doors;
        final first = _pending;
        if (first == null) {
          _pending = p;
          _status =
              'Now the opposite top corner of the ${door ? 'door' : 'window'}.';
        } else {
          final f = _floorY ?? p.y;
          var bottom = (math.min(first.y, p.y) - f).clamp(0.0, 10.0).toDouble();
          var top = (math.max(first.y, p.y) - f).clamp(0.0, 10.0).toDouble();
          if (door) bottom = 0;
          if (top - bottom < 0.3) top = bottom + (door ? 2.1 : 1.2);
          final o = Opening(
            type: door ? OpeningType.door : OpeningType.window,
            a: first.plan,
            b: p.plan,
            bottom: bottom,
            top: top,
          );
          _pending = null;
          if (_openings.any(
            (x) => ((x.a + x.b) * 0.5 - (o.a + o.b) * 0.5).length < 0.3,
          )) {
            _status = 'This ${door ? 'door' : 'window'} is already marked.';
          } else {
            _openings.add(o);
            _history.add('opening');
            _snap('${door ? 'Door' : 'Window'} ${_openings.length}');
            _status =
                '${door ? 'Door' : 'Window'} added: ${o.width.toStringAsFixed(2)} × '
                '${(o.top - o.bottom).toStringAsFixed(2)} m';
          }
        }
      case ScanStep.stairs:
        _addStairPoint(p);
    }
    setState(() {});
    _updateGuides();
  }

  void _addStairPoint(P3 p) {
    final d = _stair;
    final h = p.y - (_floorY ?? p.y);
    if (d.left == null) {
      d.left = p;
      _status = 'Stairs: now the RIGHT end of the first step\'s front edge.';
    } else if (d.right == null) {
      if ((p.plan - d.left!.plan).length < 0.3) {
        _status = 'Too close to the left end. Aim at the right end of the first step.';
        return;
      }
      d.right = p;
      _status =
          'Step 1: ${(h * 100).toStringAsFixed(1)} cm high, width '
          '${(p.plan - d.left!.plan).length.toStringAsFixed(2)} m. Now the front edge of step 2.';
    } else {
      final last = d.noses.isEmpty
          ? P3(
              (d.left!.x + d.right!.x) / 2,
              (d.left!.y + d.right!.y) / 2,
              (d.left!.z + d.right!.z) / 2,
            )
          : d.noses.last;
      if ((p.plan - last.plan).length < 0.1 && (p.y - last.y).abs() < 0.05) {
        _status = 'That step is already measured. Aim at the next step.';
        return;
      }
      d.noses.add(p);
      final rise = (p.y - last.y) * 100;
      _status =
          'Step ${d.noses.length + 1}: riser ${rise.toStringAsFixed(1)} cm, tread '
          '${((p.plan - last.plan).length * 100).toStringAsFixed(1)} cm. Next step, or "Finish stair".';
    }
    _history.add('stair');
  }

  void _finishStair() {
    final d = _stair;
    if (d.left == null || d.right == null) return;
    final f = _floorY ?? d.left!.y;
    _stairs.add(
      Stair(
        name: 'Stair ${_stairs.length + 1}',
        left: d.left!.plan,
        right: d.right!.plan,
        firstHeight: (d.left!.y + d.right!.y) / 2 - f,
        nosings: [for (final n in d.noses) n.plan],
        heights: [for (final n in d.noses) n.y - f],
      ),
    );
    final g = StairGeometry.of(_stairs.last, (v) => v);
    setState(() {
      _stair = _StairDraft();
      _status = g == null
          ? 'Stair saved.'
          : 'Stair ${_stairs.length} saved: ${g.count} steps, riser ${(g.avgRiser * 100).toStringAsFixed(1)} cm'
                '${g.count > 1 ? ', tread ${(g.avgTread * 100).toStringAsFixed(1)} cm' : ''}.';
    });
    _snap('Stair ${_stairs.length}');
    _updateGuides();
  }

  String _checkResult(Remeasure rm) {
    final poly = ensureCcw([for (final c in _corners) c.plan]);
    final len = (rm.b - rm.a).length;
    var best = 0;
    var bestD = double.infinity;
    final mid = (rm.a + rm.b) * 0.5;
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final u = (b - a).unit;
      final t = (mid - a).dot(u).clamp(0.0, (b - a).length);
      final d = (mid - (a + u * t)).length;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    final scan = (poly[(best + 1) % poly.length] - poly[best]).length;
    final diff = (len - scan).abs() * 100;
    final ok = diff < 1.5
        ? '✓ OK'
        : (diff < 4 ? '⚠ check again' : '✗ re-place those corners');
    return 'Check: ${len.toStringAsFixed(3)} m vs scan ${scan.toStringAsFixed(3)} m '
        '(${diff.toStringAsFixed(1)} cm) $ok';
  }

  Future<void> _snap(String label, {int? corner}) async {
    final bytes = await _session?.snapshotBytes();
    if (bytes == null) return;
    final dir = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/photos/$_roomId',
    );
    await dir.create(recursive: true);
    final f = File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg');
    await f.writeAsBytes(bytes);
    _photos.add(RoomPhoto(path: f.path, label: label, corner: corner));
  }

  void _close() {
    _closed = true;
    _history.add('close');
    _goTo(ScanStep.walls);
  }

  // ---------------- steps ----------------

  static const _stepNames = ['Floor', 'Walls', 'Doors', 'Windows', 'Stairs'];

  void _goTo(ScanStep s) {
    _step = s;
    _pending = null;
    _fixCorner = null;
    _status = switch (s) {
      ScanStep.floor => 'Step 1 · Floor: aim at each floor corner and press +.',
      ScanStep.walls => 'Step 2 · Walls: aim at the top of a wall (just under the ceiling) and press +.',
      ScanStep.doors =>
        _autoDetect
            ? 'Step 3 · Doors: look at each door for a moment, it is found automatically. '
                  'Or mark it: bottom corner, then the opposite top corner.'
            : 'Step 3 · Doors: aim at a door\'s bottom corner, press +, then the opposite top corner.',
      ScanStep.windows =>
        _autoDetect
            ? 'Step 4 · Windows: look at each window, it is found automatically. '
                  'Or mark it: bottom corner, then the opposite top corner.'
            : 'Step 4 · Windows: aim at a window\'s bottom corner, press +, then the opposite top corner.',
      ScanStep.stairs => 'Step 5 · Stairs (optional): aim at the LEFT end of the first step\'s front edge.',
    };
    if (s == ScanStep.doors || s == ScanStep.windows) {
      final type = s == ScanStep.doors ? OpeningType.door : OpeningType.window;
      for (final c in _tracker.confirmed) {
        if (c.type == type && !c.added) _autoAdd(c);
      }
    }
    _updateGuides();
  }

  void _next() {
    setState(() {
      switch (_step) {
        case ScanStep.floor:
          if (_corners.length >= 3) _close();
        case ScanStep.walls:
          _goTo(ScanStep.doors);
        case ScanStep.doors:
          _goTo(ScanStep.windows);
        case ScanStep.windows:
          _goTo(ScanStep.stairs);
        case ScanStep.stairs:
          if (_stair.right != null) _finishStair();
      }
    });
  }

  void _undo() {
    setState(() {
      if (_fixCorner != null) {
        _fixCorner = null;
        _status = 'Move cancelled.';
        return;
      }
      if (_pending != null) {
        _pending = null;
        _status = 'Undone.';
        return;
      }
      if (_history.isEmpty) return;
      final h = _history.removeLast();
      if (h.startsWith('fix:')) {
        final parts = h.split(':');
        final i = int.parse(parts[1]);
        _corners[i] = P3(
          double.parse(parts[2]),
          double.parse(parts[3]),
          double.parse(parts[4]),
        );
        if (_fixQualityBackup.isNotEmpty)
          _quality[i] = _fixQualityBackup.removeLast();
      } else {
        switch (h) {
          case 'corner':
            _corners.removeLast();
            _quality.removeLast();
            _photos.removeWhere((p) => p.corner == _corners.length);
            if (_corners.isEmpty) _floorY = null;
          case 'close':
            _closed = false;
            _step = ScanStep.floor;
          case 'height':
            _height = _heightBefore;
            _heightMeasured = _heightMeasuredBefore;
          case 'opening':
            _openings.removeLast();
          case 'check':
            _checks.removeLast();
          case 'stair':
            if (_stair.noses.isNotEmpty) {
              _stair.noses.removeLast();
            } else if (_stair.right != null) {
              _stair.right = null;
            } else {
              _stair.left = null;
            }
        }
      }
      _status = 'Undone.';
    });
    _updateGuides();
  }

  void _updateGuides() {
    final f = _floorY ?? 0;
    final d = _stair;
    _session?.setGuides(
      points: [for (final c in _corners) c.list],
      closed: _closed,
      wallHeight: _corners.length >= 2
          ? (_heightMeasured ? _height : _previewHeight)
          : 0,
      floorY: f,
      rubberBand: _step == ScanStep.floor && !_closed && _fixCorner == null,
      levels: [for (final q in _quality) qualityLevel(q)],
      selected: _fixCorner ?? -1,
      extraPoints: [
        if (d.left != null) d.left!.list,
        if (d.right != null) d.right!.list,
        for (final n in d.noses) n.list,
      ],
      extraLines: true,
      openings: [
        for (final o in _openings)
          {
            'a': [o.a.x, f, -o.a.y],
            'b': [o.b.x, f, -o.b.y],
            'bottom': o.bottom,
            'top': o.top,
          },
      ],
    );
  }

  void _done() {
    if (_stair.right != null) _finishStair();
    Navigator.of(context).pop(
      Room(
        id: _roomId,
        name: widget.roomName,
        rawPoints: [for (final c in _corners) c.plan],
        height: _height,
        heightMeasured: _heightMeasured,
        openings: List.of(_openings),
        photos: List.of(_photos),
        remeasures: List.of(_checks),
        cornerQuality: List.of(_quality),
        stairs: List.of(_stairs),
      ),
    );
  }

  /// Tap on the mini-map: select a corner to move it.
  void _onMiniMapTap(Offset pos, Size size) {
    if (_corners.isEmpty) return;
    final pts = [for (final c in _corners) c.plan];
    final fit = PlanFit(pts, size);
    var best = -1;
    var bestD = 28.0;
    for (var i = 0; i < pts.length; i++) {
      final d = (fit(pts[i]) - pos).distance;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    if (best < 0) return;
    setState(() {
      _fixCorner = _fixCorner == best ? null : best;
      _status = _fixCorner == null
          ? 'Move cancelled.'
          : 'Moving corner ${_letter(best)}: aim at its correct place and press +. Undo cancels.';
    });
    _updateGuides();
  }

  // ---------------- UI ----------------

  String get _liveText {
    final p = _aim.p;
    if (!_aim.hit || p == null) return '';
    final hint = _snapHint;
    if (hint != null) return '⊕ suggested corner: press +';
    final f = _floorY;
    if (_fixCorner != null) return 'move ${_letter(_fixCorner!)}';
    switch (_step) {
      case ScanStep.floor:
        if (_corners.isEmpty || _closed) return _aim.plane;
        final d = (p.plan - _corners.last.plan).length;
        return '${d.toStringAsFixed(3)} m';
      case ScanStep.walls:
        if (_wallTool == WallTool.height)
          return f == null ? '' : 'H ${(p.y - f).toStringAsFixed(3)} m';
        final first = _pending;
        return first == null
            ? _aim.plane
            : '${(p.plan - first.plan).length.toStringAsFixed(3)} m';
      case ScanStep.doors:
      case ScanStep.windows:
        final first = _pending;
        if (first == null) return _aim.plane;
        return '${(p.plan - first.plan).length.toStringAsFixed(3)} m';
      case ScanStep.stairs:
        return f == null ? '' : 'h ${((p.y - f) * 100).toStringAsFixed(1)} cm';
    }
  }

  bool get _canNext => switch (_step) {
    ScanStep.floor => _corners.length >= 3,
    ScanStep.stairs => _stair.right != null,
    _ => true,
  };

  String get _nextLabel => switch (_step) {
    ScanStep.floor => 'Close floor',
    ScanStep.stairs => 'Finish stair',
    _ => 'Next: ${_stepNames[_step.index + 1]}',
  };

  @override
  Widget build(BuildContext context) {
    final tip = _trackingTip;
    final livePlan = [for (final c in _corners) c.plan];
    final preview = _closed ? ensureCcw(livePlan) : livePlan;
    final aimColor = _levelColor(_aimLevel);

    return Scaffold(
      appBar: AppBar(
        title: Text('Scan: ${widget.roomName}'),
        actions: [
          IconButton(
            tooltip: 'Auto doors / windows',
            icon: Icon(
              _autoDetect ? Icons.auto_awesome : Icons.auto_awesome_outlined,
              color: _autoDetect ? Colors.amber : null,
            ),
            onPressed: _toggleAuto,
          ),
          IconButton(
            tooltip: 'Flash',
            icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
            onPressed: () => _setTorch(!_torch),
          ),
          TextButton(
            onPressed: _closed ? _done : null,
            child: const Text('DONE'),
          ),
        ],
      ),
      body: Stack(
        children: [
          if (widget.demo != null)
            Positioned.fill(
              child: Image(image: widget.demo!.background, fit: BoxFit.cover),
            )
          else
            ARView(
              onARViewCreated: _onARViewCreated,
              planeDetectionConfig: PlaneDetectionConfig.horizontalAndVertical,
            ),
          if (_autoDetect)
            Positioned.fill(
              child: IgnorePointer(
                child: LayoutBuilder(
                  builder: (ctx, box) {
                    return Stack(
                      children: [for (final b in _boxes) _detectionBox(b, box)],
                    );
                  },
                ),
              ),
            ),
          // Centre crosshair + live measurement, coloured by point quality.
          IgnorePointer(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 36),
                  Icon(
                    _snapHint != null ? Icons.add_circle_outline : Icons.add,
                    size: 36,
                    color: aimColor,
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _liveText,
                      style: TextStyle(
                        color: aimColor,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Column(
              children: [
                _stepBar(),
                Card(
                  color: Colors.black54,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      _status,
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                  ),
                ),
                if (tip != null)
                  Card(
                    color: Colors.orange.shade800,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          Icon(
                            _tooDark ? Icons.lightbulb : Icons.info,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              tip,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            right: 8,
            bottom: 170,
            width: 150,
            height: 150,
            child: LayoutBuilder(
              builder: (ctx, box) {
                final size = Size(box.maxWidth, box.maxHeight);
                return GestureDetector(
                  onTapUp: (d) => _onMiniMapTap(d.localPosition, size),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _fixCorner != null
                            ? Colors.blue
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: CustomPaint(
                      size: size,
                      painter: PlanPainter(
                        points: preview,
                        closed: _closed,
                        showLabels: true,
                        cornerLevels: _closed
                            ? const {}
                            : {
                                for (var i = 0; i < _quality.length; i++)
                                  i: qualityLevel(_quality[i]),
                              },
                        selectedCorner: _closed ? null : _fixCorner,
                        openings: _closed
                            ? placeOpenings(preview, _openings)
                            : const [],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Positioned(left: 0, right: 0, bottom: 0, child: _bottomBar()),
        ],
      ),
    );
  }

  Widget _detectionBox(Map<String, dynamic> b, BoxConstraints box) {
    final r = [for (final v in b['box'] as List) (v as num).toDouble()];
    final door = b['label'] == 'door';
    final color = door ? Colors.deepOrangeAccent : Colors.lightBlueAccent;
    final placed = b['corners'] != null;
    return Positioned(
      left: r[0] * box.maxWidth,
      top: r[1] * box.maxHeight,
      width: (r[2] - r[0]) * box.maxWidth,
      height: (r[3] - r[1]) * box.maxHeight,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: color, width: placed ? 3 : 1.5),
          borderRadius: BorderRadius.circular(4),
        ),
        alignment: Alignment.topLeft,
        child: Container(
          color: color,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(
            '${door ? 'Door' : 'Window'} ${((b['score'] as num) * 100).round()}%${placed ? '' : ' · find wall'}',
            style: const TextStyle(
              color: Colors.black,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }

  Widget _stepBar() {
    return Card(
      color: Colors.black87,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            for (final s in ScanStep.values) ...[
              Expanded(
                child: InkWell(
                  onTap: (s == ScanStep.floor || _closed)
                      ? () => setState(() => _goTo(s))
                      : null,
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 12,
                        backgroundColor: s == _step
                            ? Colors.amber
                            : (s.index < _step.index ||
                                      (_closed && s == ScanStep.floor)
                                  ? Colors.green
                                  : Colors.white24),
                        child: Text(
                          '${s.index + 1}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _stepNames[s.index],
                        style: TextStyle(
                          color: s == _step ? Colors.amber : Colors.white70,
                          fontSize: 11,
                          fontWeight: s == _step
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _bottomBar() {
    return Container(
      color: Colors.black87,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_step == ScanStep.walls)
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text(
                    _heightMeasured
                        ? 'Height ${_height.toStringAsFixed(2)} m'
                        : 'Height',
                  ),
                  selected: _wallTool == WallTool.height,
                  onSelected: (_) => setState(() {
                    _wallTool = WallTool.height;
                    _pending = null;
                    _status =
                        'Aim at the top of a wall, just under the ceiling.';
                  }),
                ),
                ChoiceChip(
                  label: Text('Check wall (${_checks.length})'),
                  selected: _wallTool == WallTool.check,
                  onSelected: (_) => setState(() {
                    _wallTool = WallTool.check;
                    _pending = null;
                    _status = 'Check: measure a wall again, corner to corner.';
                  }),
                ),
              ],
            ),
          if (_step == ScanStep.stairs && _stairs.isNotEmpty)
            Text(
              '${_stairs.length} stair(s) saved',
              style: const TextStyle(color: Colors.white70),
            ),
          if (_step == ScanStep.doors || _step == ScanStep.windows)
            Text(
              '${_openings.where((o) => o.type == (_step == ScanStep.doors ? OpeningType.door : OpeningType.window)).length} '
              '${_step == ScanStep.doors ? 'door(s)' : 'window(s)'} · '
              '${_autoDetect ? 'auto-detect ON' : 'auto-detect OFF'}',
              style: const TextStyle(color: Colors.white70),
            ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton.filledTonal(
                onPressed: _undo,
                icon: const Icon(Icons.undo),
                tooltip: 'Undo',
              ),
              SizedBox(
                width: 72,
                height: 72,
                child: FloatingActionButton(
                  heroTag: 'add',
                  onPressed: _addFromAim,
                  backgroundColor: _aim.hit
                      ? _levelColor(_aimLevel)
                      : Colors.grey,
                  child: const Icon(Icons.add, size: 40, color: Colors.black),
                ),
              ),
              FilledButton(
                onPressed: _canNext ? _next : null,
                child: Text(_nextLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
