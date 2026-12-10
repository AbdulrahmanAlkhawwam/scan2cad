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
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/storage.dart';
import '../core/opening_tracker.dart';
import '../core/stairs.dart';
import 'plan_painter.dart';
import 'room_3d_view.dart';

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

  /// Aim line: camera position (0-2) and unit direction (3-5).
  final List<double>? ray;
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
    this.ray,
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
      ray: (m['ray'] as List?)?.map((v) => (v as num).toDouble()).toList(),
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

/// Scans one or more rooms in one AR session and returns them all
/// (`List<Room>`). Rooms scanned together keep their real positions.
class ScanScreen extends StatefulWidget {
  final String roomName;
  final ScanDemo? demo;
  const ScanScreen({super.key, required this.roomName, this.demo});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  static const _dupDistance = 0.15;
  static const _snapDistance = 0.2;
  String _roomId = DateTime.now().microsecondsSinceEpoch.toString();
  late String _roomName = widget.roomName;

  /// Rooms already finished in this scan (same AR coordinates).
  final List<Room> _rooms = [];

  /// The note shown now (each note once per scan, when its moment comes).
  _Note? _note;
  final Set<String> _notesShown = {};

  void _showNote(_Note n) {
    if (_notesShown.add(n.key)) _note = n;
  }

  /// Step notes can be turned off in Settings (they stay under Help).
  void _showStepNote(ScanStep s) {
    if (AppSettings.i.tips) _showNote(_stepNote(s));
  }

  _Note _stepNote(ScanStep s) => switch (s) {
    ScanStep.floor => _Note(
      'floor',
      Icons.grid_on,
      tr('Step 1 · Floor corners'),
      tr(
        'First move chairs, boxes and other objects away from the room corners. '
        'Move the phone slowly over the floor until it is found, then aim the ring at each '
        'corner where the walls meet the floor and press +. When the ring is near a corner, a green dot '
        'may appear on it: that is the corner found in the picture, press + to take it. '
        'After the last corner, tap "Close floor".',
      ),
    ),
    ScanStep.walls => _Note(
      'walls',
      Icons.height,
      tr('Step 2 · Room height'),
      tr(
        'Only ONE point: aim at the top of any wall, just under the ceiling (or at the ceiling), '
        'and press +. The floor is already known from your corners, so height = that point − floor '
        '(you see "H 2.70 m" while aiming). The walls are then raised from your floor corners. '
        'Can\'t reach the ceiling? Tap Next and type the height later in Checks.',
      ),
    ),
    ScanStep.doors => _Note(
      'doors',
      Icons.door_front_door_outlined,
      tr('Step 3 · Doors'),
      _autoDetect
          ? tr(
              'Look at each door for 1–2 seconds: it is found and added by itself. '
              'Missed one? Aim at its bottom corner, press +, then at the opposite top corner.',
            )
          : tr(
              'Aim at a door\'s bottom corner and press +, then at the opposite top corner.',
            ),
    ),
    ScanStep.windows => _Note(
      'windows',
      Icons.window_outlined,
      tr('Step 4 · Windows'),
      _autoDetect
          ? tr(
              'Look at each window for 1–2 seconds: it is found by itself. '
              'Or mark it: bottom corner, then the opposite top corner.',
            )
          : tr(
              'Aim at a window\'s bottom corner and press +, then at the opposite top corner.',
            ),
    ),
    ScanStep.stairs => _Note(
      'stairs',
      Icons.stairs_outlined,
      tr('Step 5 · Stairs (optional)'),
      tr(
        'No stairs in this room? Tap the green ✓ circle at the top to finish. Otherwise mark the front edge of the first step: '
        'left end, then right end, then each next step.',
      ),
    ),
  };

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
  double _height = AppSettings.i.defaultHeight;
  bool _heightMeasured = false;
  bool _closed = false;
  P3? _pending; // first point of an opening / check
  int? _fixCorner; // corner being re-placed
  bool _torch = false;
  bool _autoTorchTried = false;
  bool? _torchSupported;
  bool _planeFound = false;
  String _status = tr(
    'Step 1 · Floor: move the phone slowly over the floor to detect it…',
  );

  bool _autoDetect = AppSettings.i.autoDetect;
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
    if (d == null) {
      WidgetsBinding.instance.addObserver(this);
      _showStepNote(ScanStep.floor);
      return;
    }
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
    if (widget.demo == null) {
      WidgetsBinding.instance.removeObserver(this);
      // The scan screen closed normally: its rooms went back to the project.
      ScanDraft.clear();
    }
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
          _status = tr(
            'Step 1 · Floor: aim the ring at the first floor corner and press +. '
            'Green dots are suggested corners.',
          );
        });
      }
    };
    session.onAim = (m) {
      if (!mounted) return;
      final aim = Aim.fromMap(m);
      _maybeAutoTorch(aim);
      setState(() {
        _aim = aim;
        if (_objectHeight != null) _showNote(_objectsNote);
      });
      if (_samples != null) _takeSample(aim);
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
    session.setDetection(_autoDetect, threshold: AppSettings.i.detectThreshold);
  }

  // ---------------- light / tracking ----------------

  bool get _tooDark =>
      _aim.failure == 'INSUFFICIENT_LIGHT' ||
      (_aim.brightness >= 0 && _aim.brightness < 45);

  Future<void> _maybeAutoTorch(Aim aim) async {
    if (!AppSettings.i.autoFlash) return;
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

  /// Floor step: the ring is on something that is not the floor (furniture,
  /// a box, the wall), so this point would not be a floor corner.
  double? get _objectHeight {
    if (_step != ScanStep.floor || _closed || !_aim.hit) return null;
    final p = _aim.p;
    if (p == null) return null;
    final f = _floorY;
    if (_aim.plane == 'wall') return -1;
    if (f != null && p.y - f > 0.08) return p.y - f;
    return null;
  }

  static _Note get _objectsNote => _Note(
    'objects',
    Icons.chair_outlined,
    tr('Something is in the way'),
    tr(
      'The ring is on an object, not on the floor. Move furniture and objects away from '
      'the room corners, or aim at the floor right next to them: the plan uses floor points only.',
    ),
  );

  String? get _trackingTip {
    if (_tooDark) {
      if (_torch) return tr('Still dark: turn on the room lights too.');
      if (_torchSupported == false)
        return tr('Too dark: turn on the room lights (flash not available).');
      return tr('Too dark: press the flash button or turn on the lights.');
    }
    switch (_aim.failure) {
      case 'EXCESSIVE_MOTION':
        return tr('Moving too fast: move the phone slowly.');
      case 'INSUFFICIENT_FEATURES':
        return tr(
          'Surface has no texture: aim at the floor edge, or add an object as reference.',
        );
      case 'CAMERA_UNAVAILABLE':
        return tr('Camera busy: close other camera apps.');
      case 'BAD_STATE':
        return tr('AR restarting: hold still for a moment.');
    }
    if (_aim.tracking != 'TRACKING')
      return tr('Looking for surfaces: move slowly side to side.');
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
    if (_heightMode && _wallPoint(_aim) != null) return 0;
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
      _status = o.type == OpeningType.door
          ? tr('Door found automatically: {0} × {1} m. Undo removes it.', [
              o.width.toStringAsFixed(2),
              (o.top - o.bottom).toStringAsFixed(2),
            ])
          : tr('Window found automatically: {0} × {1} m. Undo removes it.', [
              o.width.toStringAsFixed(2),
              (o.top - o.bottom).toStringAsFixed(2),
            ]);
    });
    _snap('Auto ${o.type.name} ${_openings.length}');
    _updateGuides();
  }

  void _toggleAuto() {
    if (_detectorReady == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Automatic doors/windows are not available in this version. '
              'Mark them by hand: bottom corner, then the opposite top corner.',
            ),
          ),
        ),
      );
      return;
    }
    setState(() {
      _autoDetect = !_autoDetect;
      if (!_autoDetect) _boxes = const [];
    });
    _session?.setDetection(
      _autoDetect,
      threshold: AppSettings.i.detectThreshold,
    );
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

  /// Measuring the room height (Walls step, height tool).
  bool get _heightMode =>
      _step == ScanStep.walls &&
      _wallTool == WallTool.height &&
      _fixCorner == null;

  /// Where the aim line meets the room's own walls (from the floor corners),
  /// with its distance. Works where ARCore found no surface (plain wall tops).
  (P3, double)? _wallPoint(Aim aim) {
    final r = aim.ray;
    if (r == null || r.length < 6 || _corners.length < 2) return null;
    final n = _corners.length;
    final segs = _closed ? n : n - 1;
    (P3, double)? best;
    for (var i = 0; i < segs; i++) {
      final a = _corners[i], b = _corners[(i + 1) % n];
      final ex = b.x - a.x, ez = b.z - a.z;
      final den = r[3] * ez - r[5] * ex;
      if (den.abs() < 1e-6) continue;
      final wx = a.x - r[0], wz = a.z - r[2];
      final t = (wx * ez - wz * ex) / den;
      final sAlong = (wx * r[5] - wz * r[3]) / den;
      if (t < 0.3 || t > 8 || sAlong < -0.03 || sAlong > 1.03) continue;
      if (best == null || t < best.$2) {
        best = (P3(r[0] + t * r[3], r[1] + t * r[4], r[2] + t * r[5]), t);
      }
    }
    return best;
  }

  /// The point to measure for this aim: on the room walls when measuring
  /// the height, otherwise the ARCore surface hit.
  (P3, double)? _targetFor(Aim aim) {
    if (_heightMode) {
      final w = _wallPoint(aim);
      if (w != null) return w;
    }
    final p = aim.p;
    return aim.hit && p != null ? (p, aim.distance) : null;
  }

  void _addFromAim() {
    if (_note != null) setState(() => _note = null);
    final obj = _objectHeight;
    if (obj != null && _snapHint == null) {
      setState(() {
        _status = obj < 0
            ? tr(
                'That is a wall, not the floor: aim lower, where the wall meets the floor.',
              )
            : tr(
                'Not added: that point is {0} cm above the floor (an object). '
                'Move the object away or aim at the floor next to it.',
                [(obj * 100).round()],
              );
      });
      return;
    }
    final hint = _snapHint;
    if (hint != null) {
      _addPoint(hint, inPolygon: true, distance: _aim.distance, snapped: true);
      return;
    }
    final target = _targetFor(_aim);
    if (target == null) {
      setState(
        () => _status = _heightMode
            ? tr('Aim the ring at the top of a wall, just under the ceiling.')
            : tr('The ring is not on a surface. Move until it appears.'),
      );
      return;
    }
    final p = target.$1;
    if (widget.demo != null) {
      _addPoint(p, inPolygon: _aim.inPolygon, distance: _aim.distance);
      return;
    }
    if (!AppSettings.i.steadyCheck) {
      _addPoint(
        p,
        inPolygon: _heightMode || _aim.inPolygon,
        distance: target.$2,
      );
      return;
    }
    if (_samples != null) return; // already measuring this point
    // Several readings, averaged: one shaky reading can't spoil a size.
    setState(() {
      _samples = [p];
      _sampleMisses = 0;
      _status = tr('Measuring… hold the phone still.');
    });
  }

  static const _samplesNeeded = 6; // ~0.6 s of readings
  double get _maxSpread => AppSettings.i.steadyCm / 100; // metres
  List<P3>? _samples;
  int _sampleMisses = 0;

  /// One more reading for the point being measured (about 10 a second).
  void _takeSample(Aim aim) {
    final s = _samples;
    if (s == null) return;
    final target = _targetFor(aim);
    final p = target?.$1;
    if (p == null) {
      if (++_sampleMisses > 6) {
        setState(() {
          _samples = null;
          _status = tr(
            'Lost the surface while measuring. Aim again and press +.',
          );
        });
      }
      return;
    }
    s.add(p);
    if (s.length < _samplesNeeded) {
      setState(() {});
      return;
    }
    _samples = null;
    final n = s.length;
    final mean = P3(
      s.fold(0.0, (a, q) => a + q.x) / n,
      s.fold(0.0, (a, q) => a + q.y) / n,
      s.fold(0.0, (a, q) => a + q.z) / n,
    );
    // For the height only the up/down spread matters.
    final spread = _heightMode
        ? s.map((q) => (q.y - mean.y).abs()).reduce(math.max)
        : s
              .map(
                (q) => math.sqrt(
                  math.pow(q.x - mean.x, 2) +
                      math.pow(q.y - mean.y, 2) +
                      math.pow(q.z - mean.z, 2),
                ),
              )
              .reduce(math.max);
    if (spread > _maxSpread) {
      setState(
        () => _status = tr(
          'Not added: the readings moved {0} cm. '
          'Hold the phone still (lean on a wall or door frame) and press + again.',
          [(spread * 100).toStringAsFixed(1)],
        ),
      );
      return;
    }
    _addPoint(
      mean,
      inPolygon: _heightMode || aim.inPolygon,
      distance: target!.$2,
      spread: spread,
    );
  }

  String _letter(int i) => cornerLabel(i);

  void _addPoint(
    P3 p, {
    required bool inPolygon,
    required double distance,
    bool snapped = false,
    double? spread,
  }) {
    if (distance > 5) {
      setState(
        () => _status = tr('Too far ({0} m). Move closer than 4 m.', [
          distance.toStringAsFixed(1),
        ]),
      );
      return;
    }
    final quality = CornerQuality(
      distance: distance,
      inPolygon: inPolygon,
      y: p.y - (_floorY ?? p.y),
      spread: spread,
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
        _status = snapped
            ? tr('Corner {0} moved to the suggested corner.', [_letter(fix)])
            : tr('Corner {0} moved.', [_letter(fix)]);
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
              () => _status = tr(
                'Corner {0} is already measured here. '
                'Aim at a new corner, or tap it on the mini-map to move it.',
                [_letter(i)],
              ),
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
            ? tr('Corner A set. Aim at the next corner.')
            : '${tr('Corner {0}: wall {1} m', [_letter(n - 1), (_corners[n - 1].plan - _corners[n - 2].plan).length.toStringAsFixed(3)])}'
                  '${snapped ? tr('  (snapped to suggested corner)') : ''}'
                  '${spread != null ? tr('  ±{0} cm', [(spread * 100).toStringAsFixed(1)]) : ''}'
                  '${lvl == 1 ? tr('  ⚠ weak point, move closer') : ''}${lvl == 2 ? tr('  ✗ poor point') : ''}';
      case ScanStep.walls:
        if (_wallTool == WallTool.height) {
          final h = p.y - (_floorY ?? p.y);
          if (h < 1.5 || h > 8) {
            _status = tr(
              'Height {0} m looks wrong. Aim at the top of a wall.',
              [h.toStringAsFixed(2)],
            );
          } else {
            _heightBefore = _height;
            _heightMeasuredBefore = _heightMeasured;
            _history.add('height');
            _height = h;
            _heightMeasured = true;
            _snap('Height ${h.toStringAsFixed(2)} m');
            _note = null;
            _showNote(
              _Note(
                'heightDone',
                Icons.check_circle_outline,
                tr('Height {0} m · walls drawn', [h.toStringAsFixed(2)]),
                tr(
                  'Check that the drawn walls sit on the real ones. If a wall looks off, use '
                  '"Check wall" to measure it again. Then tap "Next: Doors".',
                ),
              ),
            );
            _status = tr(
              'Height = {0} m. Optional: "Check wall" to measure a wall '
              'again, then Next.',
              [h.toStringAsFixed(3)],
            );
          }
        } else {
          final first = _pending;
          if (first == null) {
            _pending = p;
            _status = tr('Check: now aim at the other end of the same wall.');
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
          _status = door
              ? tr('Now the opposite top corner of the door.')
              : tr('Now the opposite top corner of the window.');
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
            _status = door
                ? tr('This door is already marked.')
                : tr('This window is already marked.');
          } else {
            _openings.add(o);
            _history.add('opening');
            _snap('${door ? 'Door' : 'Window'} ${_openings.length}');
            _status = door
                ? tr('Door added: {0} × {1} m', [
                    o.width.toStringAsFixed(2),
                    (o.top - o.bottom).toStringAsFixed(2),
                  ])
                : tr('Window added: {0} × {1} m', [
                    o.width.toStringAsFixed(2),
                    (o.top - o.bottom).toStringAsFixed(2),
                  ]);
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
      _status = tr(
        'Stairs: now the RIGHT end of the first step\'s front edge.',
      );
    } else if (d.right == null) {
      if ((p.plan - d.left!.plan).length < 0.3) {
        _status = tr(
          'Too close to the left end. Aim at the right end of the first step.',
        );
        return;
      }
      d.right = p;
      _status = tr(
        'Step 1: {0} cm high, width {1} m. Now the front edge of step 2.',
        [
          (h * 100).toStringAsFixed(1),
          (p.plan - d.left!.plan).length.toStringAsFixed(2),
        ],
      );
    } else {
      final last = d.noses.isEmpty
          ? P3(
              (d.left!.x + d.right!.x) / 2,
              (d.left!.y + d.right!.y) / 2,
              (d.left!.z + d.right!.z) / 2,
            )
          : d.noses.last;
      if ((p.plan - last.plan).length < 0.1 && (p.y - last.y).abs() < 0.05) {
        _status = tr('That step is already measured. Aim at the next step.');
        return;
      }
      d.noses.add(p);
      final rise = (p.y - last.y) * 100;
      _status = tr(
        'Step {0}: riser {1} cm, tread {2} cm. Next step, or "Finish stair".',
        [
          d.noses.length + 1,
          rise.toStringAsFixed(1),
          ((p.plan - last.plan).length * 100).toStringAsFixed(1),
        ],
      );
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
          ? tr('Stair saved.')
          : '${tr('Stair {0} saved: {1} steps, riser {2} cm', [_stairs.length, g.count, (g.avgRiser * 100).toStringAsFixed(1)])}'
                '${g.count > 1 ? tr(', tread {0} cm', [(g.avgTread * 100).toStringAsFixed(1)]) : ''}.';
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
        ? tr('✓ OK')
        : (diff < 4 ? tr('⚠ check again') : tr('✗ re-place those corners'));
    return tr('Check: {0} m vs scan {1} m ({2} cm) {3}', [
      len.toStringAsFixed(3),
      scan.toStringAsFixed(3),
      diff.toStringAsFixed(1),
      ok,
    ]);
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

  static List<String> get _stepNames => [
    tr('Floor'),
    tr('Walls'),
    tr('Doors'),
    tr('Windows'),
    tr('Stairs'),
  ];

  void _goTo(ScanStep s) {
    _step = s;
    _samples = null;
    _showStepNote(s);
    _pending = null;
    _fixCorner = null;
    _status = switch (s) {
      ScanStep.floor => tr(
        'Step 1 · Floor: aim at each floor corner and press +.',
      ),
      ScanStep.walls => tr(
        'Step 2 · Height: aim at the top of a wall (just under the ceiling) and press + once. '
        'Height = that point − floor.',
      ),
      ScanStep.doors =>
        _autoDetect
            ? tr(
                'Step 3 · Doors: look at each door for a moment, it is found automatically. '
                'Or mark it: bottom corner, then the opposite top corner.',
              )
            : tr(
                'Step 3 · Doors: aim at a door\'s bottom corner, press +, then the opposite top corner.',
              ),
      ScanStep.windows =>
        _autoDetect
            ? tr(
                'Step 4 · Windows: look at each window, it is found automatically. '
                'Or mark it: bottom corner, then the opposite top corner.',
              )
            : tr(
                'Step 4 · Windows: aim at a window\'s bottom corner, press +, then the opposite top corner.',
              ),
      ScanStep.stairs => tr(
        'Step 5 · Stairs (optional): aim at the LEFT end of the first step\'s front edge.',
      ),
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
          if (!_heightMeasured) {
            _status = tr(
              'Height not measured: the room uses {0} m for now. '
              'Long-press the progress circle to go back to Walls, or type it later in the room\'s Checks. {1}',
              [_height.toStringAsFixed(2), _status],
            );
          }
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
        _status = tr('Move cancelled.');
        return;
      }
      if (_pending != null) {
        _pending = null;
        _status = tr('Undone.');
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
      _status = tr('Undone.');
    });
    _updateGuides();
  }

  void _updateGuides() {
    final f = _floorY ?? 0;
    final d = _stair;
    _session?.setGuides(
      points: [for (final c in _corners) c.list],
      closed: _closed,
      // Wall surfaces only once the real height is known (no guessed walls).
      wallHeight: _corners.length >= 2 && _heightMeasured ? _height : 0,
      floorY: f,
      rubberBand: _step == ScanStep.floor && !_closed && _fixCorner == null,
      cornerFinder: AppSettings.i.cameraCorners,
      levels: [for (final q in _quality) qualityLevel(q)],
      selected: _fixCorner ?? -1,
      extraPoints: [
        if (d.left != null) d.left!.list,
        if (d.right != null) d.right!.list,
        for (final n in d.noses) n.list,
      ],
      extraLines: true,
      // Rooms already finished in this scan stay visible in the camera.
      others: [
        for (final r in _rooms)
          {
            'points': [
              for (final v in r.rawPoints) [v.x, f, -v.y],
            ],
            'height': r.heightMeasured ? r.height : 0.0,
          },
      ],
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

  /// Phone locked or app sent to the background: keep the rooms as a draft,
  /// in case Android closes the app before the scan is finished.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      ScanDraft.save([..._rooms, if (_corners.length >= 3) _currentRoom()]);
    }
  }

  Room _currentRoom() => Room(
    id: _roomId,
    name: _roomName,
    rawPoints: [for (final c in _corners) c.plan],
    height: _height,
    heightMeasured: _heightMeasured,
    wallThickness: AppSettings.i.wallThickness,
    openings: List.of(_openings),
    photos: List.of(_photos),
    remeasures: List.of(_checks),
    cornerQuality: List.of(_quality),
    stairs: List.of(_stairs),
  );

  double get _totalArea =>
      [..._rooms, if (_closed) _currentRoom()].fold(0.0, (a, r) => a + r.area);

  /// DONE: save this room, then scan the next one or finish.
  Future<void> _done() async {
    if (_stair.right != null) setState(_finishStair);
    final room = _currentRoom();
    final count = _rooms.length + 1;
    final next = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('{0} is ready · {1} m²', [
                  room.name,
                  room.area.toStringAsFixed(2),
                ]),
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                count == 1
                    ? tr(
                        'Scan the next room now, in the same scan: walk slowly through the door '
                        'with the camera open, and the rooms are placed together automatically.',
                      )
                    : tr(
                        '{0} rooms in this scan · total {1} m². '
                        'They are placed together exactly as scanned.',
                        [count, _totalArea.toStringAsFixed(2)],
                      ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.add_home_outlined),
                label: Text(tr('Scan next room')),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, false),
                icon: const Icon(Icons.check),
                label: Text(
                  count == 1 ? tr('Finish') : tr('Finish · {0} rooms', [count]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || next == null) return;
    if (!next) {
      Navigator.of(context).pop([..._rooms, room]);
      return;
    }
    setState(() {
      _rooms.add(room);
      _roomId = DateTime.now().microsecondsSinceEpoch.toString();
      _roomName = _nextName(_roomName);
      _corners.clear();
      _quality.clear();
      _openings.clear();
      _checks.clear();
      _photos.clear();
      _stairs.clear();
      _stair = _StairDraft();
      _history.clear();
      _fixQualityBackup.clear();
      _tracker.candidates.clear();
      _boxes = const [];
      _closed = false;
      _height = AppSettings.i.defaultHeight;
      _heightMeasured = false;
      _notesShown.remove('floor');
      _goTo(ScanStep.floor);
      _note = _Note(
        'nextRoom',
        Icons.add_home_outlined,
        tr('{0} · next room', [_roomName]),
        tr(
          'Walk slowly through the door with the camera open, so the rooms stay in place. '
          'Then mark this room\'s floor corners. Rooms already scanned stay green in the camera and grey on the map.',
        ),
      );
      _notesShown.add('floor');
      _status = tr(
        '{0} · Step 1 · Floor: walk into the next room, then aim at its first floor corner '
        'and press +. Rooms already scanned stay green in the camera and grey on the map.',
        [_roomName],
      );
    });
  }

  static String _nextName(String name) {
    final m = RegExp(r'^(.*?)(\d+)$').firstMatch(name);
    if (m == null) return '$name 2';
    return '${m[1]}${int.parse(m[2]!) + 1}';
  }

  /// Notes for users: what each step means and how to get good sizes.
  void _showHelp() {
    Widget item(IconData icon, String title, String text) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(text),
    );
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(
              tr('How to scan'),
              style: Theme.of(ctx).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            item(
              Icons.grid_on,
              tr('1 · Floor'),
              tr(
                'Move the phone slowly over the floor until it is found. Then aim the ring at each '
                'corner where the walls meet the floor and press +. Press "Close floor" after the last corner.',
              ),
            ),
            item(
              Icons.height,
              tr('2 · Walls = room height'),
              tr(
                'The height is the wall height, from the floor up to the ceiling. Aim at the top of a '
                'wall, just under the ceiling, and press +. The walls are drawn only after this. '
                'No good view of the ceiling? Skip it and type the height later in the room\'s Checks.',
              ),
            ),
            item(
              Icons.door_front_door_outlined,
              tr('3 · Doors'),
              tr(
                'Look at each door for a moment: it is found automatically (✨). Or mark it by hand: '
                'bottom corner, then the opposite top corner.',
              ),
            ),
            item(
              Icons.window_outlined,
              tr('4 · Windows'),
              tr('Same as doors.'),
            ),
            item(
              Icons.stairs_outlined,
              tr('5 · Stairs (optional)'),
              tr(
                'Mark the front edge of the first step (left end, right end), then each next step.',
              ),
            ),
            item(
              Icons.add_home_outlined,
              tr('More rooms in one scan'),
              tr(
                'Tap the ✓ progress circle at the top, then "Scan next room". Walk slowly through the door with the camera open. '
                'All rooms of one scan are placed together, and the total area is added up.',
              ),
            ),
            const Divider(height: 28),
            item(
              Icons.circle,
              tr('Point colours'),
              tr(
                'Green = good, orange = weak (far or at an angle), red = poor: measure it again closer.',
              ),
            ),
            item(
              Icons.tips_and_updates_outlined,
              tr('Tips for good sizes'),
              tr(
                'Good light (flash turns on by itself in the dark). Stand 1–3 m from the point. '
                'Plain white walls are hard for the camera: aim near edges, sockets or furniture. '
                'Check one wall with a tape in Checks to make the whole room exact.',
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Tap on the mini-map: select a corner to move it.
  void _onMiniMapTap(Offset pos, Size size) {
    if (_corners.isEmpty) return;
    final pts = [for (final c in _corners) c.plan];
    final fit = PlanFit([...pts, for (final r in _rooms) ...r.rawPoints], size);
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
          ? tr('Move cancelled.')
          : tr(
              'Moving corner {0}: aim at its correct place and press +. Undo cancels.',
              [_letter(best)],
            );
    });
    _updateGuides();
  }

  // ---------------- UI ----------------

  String get _liveText {
    final p = _aim.p;
    if (_samples != null) return tr('hold still…');
    if (_heightMode) {
      final t = _targetFor(_aim)?.$1;
      final f0 = _floorY;
      if (t == null || f0 == null) return tr('aim at a wall top');
      return tr('H {0} m', [(t.y - f0).toStringAsFixed(3)]);
    }
    if (!_aim.hit || p == null) return '';
    final hint = _snapHint;
    if (hint != null) return tr('⊕ suggested corner: press +');
    final f = _floorY;
    if (_fixCorner != null) return tr('move {0}', [_letter(_fixCorner!)]);
    switch (_step) {
      case ScanStep.floor:
        if (_corners.isEmpty || _closed) return tr(_aim.plane);
        final d = (p.plan - _corners.last.plan).length;
        return tr('{0} m', [d.toStringAsFixed(3)]);
      case ScanStep.walls:
        if (_wallTool == WallTool.height)
          return f == null ? '' : tr('H {0} m', [(p.y - f).toStringAsFixed(3)]);
        final first = _pending;
        return first == null
            ? _aim.plane
            : tr('{0} m', [(p.plan - first.plan).length.toStringAsFixed(3)]);
      case ScanStep.doors:
      case ScanStep.windows:
        final first = _pending;
        if (first == null) return tr(_aim.plane);
        return tr('{0} m', [(p.plan - first.plan).length.toStringAsFixed(3)]);
      case ScanStep.stairs:
        return f == null
            ? ''
            : tr('h {0} cm', [((p.y - f) * 100).toStringAsFixed(1)]);
    }
  }

  bool get _canNext => switch (_step) {
    ScanStep.floor => _corners.length >= 3,
    ScanStep.stairs => _stair.right != null,
    _ => true,
  };

  String get _nextLabel => switch (_step) {
    ScanStep.floor => tr('Close floor'),
    ScanStep.stairs => tr('Finish stair'),
    _ => tr('Next: {0}', [_stepNames[_step.index + 1]]),
  };

  @override
  Widget build(BuildContext context) {
    final tip = _trackingTip;
    final livePlan = [for (final c in _corners) c.plan];
    final preview = _closed ? ensureCcw(livePlan) : livePlan;
    final aimColor = _levelColor(_aimLevel);

    return PopScope(
      // Leaving after "Scan next room" keeps the rooms already finished.
      canPop: _rooms.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(List<Room>.of(_rooms));
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.black.withValues(alpha: 0.35),
          foregroundColor: Colors.white,
          titleTextStyle: Theme.of(context).appBarTheme.titleTextStyle
              ?.copyWith(color: Colors.white, fontSize: 18),
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            _rooms.isEmpty
                ? tr('Scan: {0}', [_roomName])
                : tr('{0} · {1} in scan', [_roomName, _rooms.length + 1]),
          ),
          actions: [_progressCircle(), const SizedBox(width: 8)],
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
                planeDetectionConfig:
                    PlaneDetectionConfig.horizontalAndVertical,
              ),
            if (_autoDetect)
              Positioned.fill(
                child: IgnorePointer(
                  child: LayoutBuilder(
                    builder: (ctx, box) {
                      return Stack(
                        children: [
                          for (final b in _boxes) _detectionBox(b, box),
                        ],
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
              top: MediaQuery.paddingOf(context).top + kToolbarHeight + 4,
              left: 10,
              right: 10,
              child: _topMessage(tip),
            ),
            Positioned(
              right: 10,
              bottom: 214,
              width: 132,
              height: 132,
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final size = Size(box.maxWidth, box.maxHeight);
                  final show3d = _map3d && _corners.length >= 3;
                  final map = show3d
                      ? Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          // No walls until the height is measured.
                          child: Room3DView(
                            room: _currentRoom()
                              ..height = _heightMeasured ? _height : 0.02,
                          ),
                        )
                      : GestureDetector(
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
                                others: [for (final r in _rooms) r.rawPoints],
                                closed: _closed,
                                showLabels: true,
                                cornerLevels: _closed
                                    ? const {}
                                    : {
                                        for (
                                          var i = 0;
                                          i < _quality.length;
                                          i++
                                        )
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
                  return Stack(
                    children: [
                      Positioned.fill(child: map),
                      Positioned(left: 4, top: 4, child: _mapSwitch()),
                    ],
                  );
                },
              ),
            ),
            Positioned(left: 0, right: 0, bottom: 0, child: _bottomBar()),
          ],
        ),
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
            '${door ? tr('Door {0}%', [((b['score'] as num) * 100).round()]) : tr('Window {0}%', [((b['score'] as num) * 100).round()])}'
            '${placed ? '' : tr(' · find wall')}',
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

  bool _statusOpen = false;
  bool _map3d = false;

  Widget _mapSwitch() => Container(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final three in [false, true])
          GestureDetector(
            onTap: () => setState(() => _map3d = three),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: _map3d == three ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                three ? '3D' : '2D',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _map3d == three ? Colors.black : Colors.white,
                ),
              ),
            ),
          ),
      ],
    ),
  );

  /// The one message at the top: the step note if there is one, else the
  /// status (2 lines, tap for more), plus a small tip chip.
  Widget _topMessage(String? tip) {
    if (_note != null) return _noteCard(_note!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: () => setState(() => _statusOpen = !_statusOpen),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              _status,
              maxLines: _statusOpen ? 8 : 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
            ),
          ),
        ),
        if (_objectHeight != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.red.shade700.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.chair_outlined,
                    color: Colors.white,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _objectHeight! < 0
                          ? tr('On the wall: aim at the floor')
                          : tr(
                              'Object in the way ({0} cm): clear it or aim beside it',
                              [(_objectHeight! * 100).round()],
                            ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (tip != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.orange.shade800.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _tooDark ? Icons.lightbulb : Icons.info_outline,
                    color: Colors.white,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      tip,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _noteCard(_Note n) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(14),
        border: Border(left: BorderSide(color: cs.primary, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(n.icon, color: cs.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  n.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                    color: Colors.black87,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 32),
                ),
                onPressed: () => setState(() => _note = null),
                child: Text(tr('Got it')),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              n.text,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  /// Progress through the 5 steps. Tap: finish the room (once the floor is
  /// closed). Long-press: go back to a step.
  Widget _progressCircle() {
    final done = _step.index + (_closed ? 1 : 0);
    final ready = _closed;
    return Tooltip(
      message: ready
          ? tr('Finish room (long-press: go to a step)')
          : tr('Step {0} of 5', [_step.index + 1]),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () {
          if (ready) {
            _done();
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  tr('Mark the floor corners and tap "Close floor" first.'),
                ),
              ),
            );
          }
        },
        onLongPress: ready ? _pickStep : null,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: CircularProgressIndicator(
                  value: done / 5,
                  strokeWidth: 4,
                  backgroundColor: Colors.white24,
                  color: ready ? const Color(0xFF22C55E) : Colors.white,
                  strokeCap: StrokeCap.round,
                ),
              ),
              ready
                  ? const Icon(Icons.check, size: 22, color: Color(0xFF22C55E))
                  : Text(
                      '${_step.index + 1}/5',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
            ],
          ),
        ),
      ),
    );
  }

  /// Long-press on the progress circle: jump back to a step.
  Future<void> _pickStep() async {
    final s = await showModalBottomSheet<ScanStep>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final s in ScanStep.values)
              ListTile(
                leading: Icon(
                  s == _step
                      ? Icons.radio_button_checked
                      : (s.index < _step.index || s == ScanStep.floor
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked),
                ),
                title: Text('${s.index + 1} · ${_stepNames[s.index]}'),
                onTap: () => Navigator.pop(ctx, s),
              ),
          ],
        ),
      ),
    );
    if (s != null && mounted) setState(() => _goTo(s));
  }

  Widget _pill(Widget child) => Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(20),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: Colors.white, fontSize: 13),
      child: child,
    ),
  );

  Widget _barButton({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    bool active = false,
    Color activeColor = Colors.amber,
  }) {
    final c = active ? activeColor : Colors.white;
    return Tooltip(
      message: label,
      child: InkResponse(
        onTap: onPressed,
        radius: 30,
        child: SizedBox(
          width: 60,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: c, size: 26),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(color: c, fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar() {
    final count = _step == ScanStep.doors || _step == ScanStep.windows
        ? _openings
              .where(
                (o) =>
                    o.type ==
                    (_step == ScanStep.doors
                        ? OpeningType.door
                        : OpeningType.window),
              )
              .length
        : 0;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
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
                          ? tr('Height {0} m', [_height.toStringAsFixed(2)])
                          : tr('Height'),
                    ),
                    selected: _wallTool == WallTool.height,
                    onSelected: (_) => setState(() {
                      _wallTool = WallTool.height;
                      _pending = null;
                      _status = tr(
                        'Aim at the top of a wall, just under the ceiling.',
                      );
                    }),
                  ),
                  ChoiceChip(
                    label: Text(tr('Check wall ({0})', [_checks.length])),
                    selected: _wallTool == WallTool.check,
                    onSelected: (_) => setState(() {
                      _wallTool = WallTool.check;
                      _pending = null;
                      _status = tr(
                        'Check: measure a wall again, corner to corner.',
                      );
                    }),
                  ),
                ],
              ),
            if (_step == ScanStep.stairs && _stairs.isNotEmpty)
              _pill(Text(tr('{0} stair(s) saved', [_stairs.length]))),
            if (_rooms.isNotEmpty)
              _pill(
                Text(
                  tr('{0} room(s) done · total {1} m²', [
                    _rooms.length,
                    _totalArea.toStringAsFixed(2),
                  ]),
                ),
              ),
            if (_step == ScanStep.doors || _step == ScanStep.windows)
              _pill(
                Text(
                  _step == ScanStep.doors
                      ? tr('{0} door(s)', [count])
                      : tr('{0} window(s)', [count]),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 44),
                  ),
                  onPressed: _canNext ? _next : null,
                  icon: const Icon(Icons.arrow_forward),
                  label: Text(_nextLabel),
                ),
              ),
            ),
            // Floating bar.
            Container(
              height: 84,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(42),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black45,
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _barButton(
                    icon: _torch ? Icons.flash_on : Icons.flash_off,
                    label: tr('Flash'),
                    active: _torch,
                    onPressed: () => _setTorch(!_torch),
                  ),
                  _barButton(
                    icon: Icons.undo,
                    label: tr('Undo'),
                    onPressed: _undo,
                  ),
                  SizedBox(
                    width: 66,
                    height: 66,
                    child: FloatingActionButton(
                      heroTag: 'add',
                      shape: const CircleBorder(),
                      onPressed: _addFromAim,
                      backgroundColor: _targetFor(_aim) != null
                          ? _levelColor(_aimLevel)
                          : Colors.grey,
                      child: _samples != null
                          ? Padding(
                              padding: const EdgeInsets.all(14),
                              child: CircularProgressIndicator(
                                value: _samples!.length / _samplesNeeded,
                                strokeWidth: 4,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(
                              Icons.add,
                              size: 38,
                              color: Colors.black,
                            ),
                    ),
                  ),
                  _barButton(
                    icon: _autoDetect
                        ? Icons.auto_awesome
                        : Icons.auto_awesome_outlined,
                    label: _autoDetect ? tr('Auto ON') : tr('Auto OFF'),
                    active: _autoDetect,
                    onPressed: _toggleAuto,
                  ),
                  _barButton(
                    icon: Icons.help_outline,
                    label: tr('Help'),
                    onPressed: _showHelp,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A short note shown when its step starts.
class _Note {
  final String key, title, text;
  final IconData icon;
  const _Note(this.key, this.icon, this.title, this.text);
}
