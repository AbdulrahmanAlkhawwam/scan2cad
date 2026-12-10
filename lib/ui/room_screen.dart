import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/validation.dart';
import 'plan_painter.dart';
import 'theme.dart';
import 'room_3d_view.dart';

/// One room, step by step: 1. 2D plan  2. 3D view  3. Checks  4. Photos.
/// Camera photos are only shown here (edit state), never in the CAD export.
/// Asks before deleting a room (its scan, sizes and photos).
Future<bool> confirmDeleteRoom(BuildContext context, Room r) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Delete "{0}"?', [r.name])),
      content: Text(
        tr('The room, its sizes and its photos are removed from the project.'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('Delete')),
        ),
      ],
    ),
  );
  return ok == true;
}

class RoomScreen extends StatefulWidget {
  final Room room;
  final VoidCallback onChanged;
  final int initialStep;
  const RoomScreen({
    super.key,
    required this.room,
    required this.onChanged,
    this.initialStep = 0,
  });

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  Room get r => widget.room;
  int? _selected;

  // Editing: undo stack of room snapshots + live drag preview.
  final List<Map<String, dynamic>> _undoStack = [];
  int? _dragCorner;
  Vec2? _dragTo;

  /// Check shown on the plan (its corners/walls highlighted).
  Check? _focus;

  /// The plan is view-only until the user taps Edit (avoids accidental changes).
  bool _editing = false;

  void _setEditing(bool on) {
    setState(() {
      _editing = on;
      _dragCorner = null;
      _dragTo = null;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            on
                ? tr(
                    'Edit mode ON: drag corners, long-press to delete, tap a wall to type its length.',
                  )
                : tr('Edit mode OFF: the plan is locked.'),
          ),
        ),
      );
  }

  void _changed() {
    setState(() {});
    widget.onChanged();
  }

  /// Runs an edit with undo support.
  void _edit(void Function() change) {
    _undoStack.add(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
    if (_undoStack.length > 30) _undoStack.removeAt(0);
    change();
    _changed();
  }

  void _undoEdit() {
    if (_undoStack.isEmpty) return;
    final back = Room.fromJson(_undoStack.removeLast());
    r
      ..name = back.name
      ..rawPoints = back.rawPoints
      ..height = back.height
      ..heightMeasured = back.heightMeasured
      ..heightTyped = back.heightTyped
      ..wallThickness = back.wallThickness
      ..regularize = back.regularize
      ..openings = back.openings
      ..photos = back.photos
      ..remeasures = back.remeasures
      ..cornerQuality = back.cornerQuality
      ..tapeMeasures = back.tapeMeasures
      ..stairs = back.stairs;
    _selected = null;
    _changed();
  }

  Future<void> _deleteRoom() async {
    final ok = await confirmDeleteRoom(context, r);
    if (ok && mounted) Navigator.of(context).pop('delete');
  }

  Future<void> _editWall(int i) async {
    final v = await _askNumber(
      tr('Length of wall W{0}', [i + 1]),
      r.wallLengths[i],
      hint: tr('Moves corner {0} (and the next one) along the wall.', [
        cornerLabel((i + 1) % r.points.length),
      ]),
    );
    if (v == null || v < 0.1) return;
    _edit(() => r.setWallLength(i, v));
  }

  Future<void> _cornerMenu(int i) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                tr('Corner {0}', [cornerLabel(i)]),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.open_with),
              title: Text(tr('Move: drag the corner on the plan')),
              onTap: () => Navigator.pop(ctx),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: Text(tr('Delete this corner')),
              enabled: r.rawPoints.length > 3,
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (choice == 'delete') _edit(() => r.deleteCorner(i));
  }

  // ---------- dialogs ----------

  Future<double?> _askNumber(
    String title,
    double? value, {
    String? hint,
  }) async {
    final c = TextEditingController(text: value?.toStringAsFixed(3) ?? '');
    return showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(suffixText: tr('m'), helperText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              ctx,
              double.tryParse(c.text.replaceAll(',', '.')),
            ),
            child: Text(tr('OK')),
          ),
        ],
      ),
    );
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: r.name);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Room name')),
        content: TextField(controller: c, autofocus: true),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: Text(tr('OK')),
          ),
        ],
      ),
    );
    if (v != null && v.isNotEmpty) {
      r.name = v;
      _changed();
    }
  }

  Future<void> _tapeFor(int wall) async {
    final v = await _askNumber(
      tr('Tape / laser length of W{0}', [wall + 1]),
      r.tapeMeasures[wall],
      hint: tr('Scan says {0} m. Leave empty to remove.', [
        r.uncalibratedLengths[wall].toStringAsFixed(3),
      ]),
    );
    if (!mounted) return;
    setState(() {
      if (v == null || v <= 0) {
        r.tapeMeasures.remove(wall);
      } else {
        r.tapeMeasures[wall] = v;
      }
    });
    widget.onChanged();
  }

  void _showPhoto(RoomPhoto p) {
    final lens = r.wallLengths;
    String? info;
    if (p.corner != null && p.corner! < r.rawPoints.length) {
      final i = r.finalIndexOfRaw(p.corner!);
      final n = lens.length;
      info = tr('Corner {0}: W{1} = {2} m, W{3} = {4} m', [
        cornerLabel(i),
        (i - 1 + n) % n + 1,
        lens[(i - 1 + n) % n].toStringAsFixed(3),
        i + 1,
        lens[i].toStringAsFixed(3),
      ]);
    }
    showDialog(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 6,
                child: Image.file(
                  File(p.path),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Center(
                    child: Text(
                      tr('Photo missing'),
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 24,
              child: Card(
                color: Colors.black87,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '${p.label}${info != null ? '\n$info' : ''}',
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 32,
              right: 8,
              child: IconButton.filled(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- steps ----------

  Widget _plan2d() {
    final pts = r.points;
    final photoCorners = {
      for (final p in r.photos)
        if (p.corner != null && p.corner! < r.rawPoints.length)
          r.finalIndexOfRaw(p.corner!),
    };
    final lengths = r.wallLengths;
    final ops = r.placedOpenings;
    final problems = validateRoom(r).where((c) => c.isProblem).toList();
    // The focused check is re-evaluated after every edit; it disappears once fixed.
    final focus = _focus == null
        ? null
        : problems.where((c) => c.title == _focus!.title).firstOrNull;
    final hlCorners =
        focus?.corners ?? {for (final c in problems) ...c.corners};
    final hlWalls = focus?.walls ?? {for (final c in problems) ...c.walls};
    final worst = problems.any((c) => c.level == CheckLevel.fail)
        ? Colors.red
        : Colors.orange;
    return Column(
      children: [
        if (focus != null)
          Builder(
            builder: (ctx) => Material(
              color: _color(focus.level).withValues(alpha: 0.15),
              child: ListTile(
                dense: true,
                leading: Icon(_icon(focus.level), color: _color(focus.level)),
                title: Text(tr('Showing: {0}', [focus.label])),
                subtitle: Text(focus.help ?? focus.detail),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _focus = null),
                ),
              ),
            ),
          )
        else if (problems.isNotEmpty)
          Builder(
            builder: (ctx) => Material(
              color: worst.withValues(alpha: 0.12),
              child: ListTile(
                dense: true,
                leading: Icon(Icons.report_problem, color: worst),
                title: Text(
                  tr('{0} problem(s) found: marked on the plan', [
                    problems.length,
                  ]),
                ),
                subtitle: Text(
                  problems.map((c) => c.label).take(3).join(' · '),
                ),
                trailing: FilledButton.tonal(
                  onPressed: () => DefaultTabController.of(ctx).animateTo(2),
                  child: Text(tr('Fix')),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.42,
            child: Column(
              children: [
                Expanded(
                  child: Card(
                    child: LayoutBuilder(
                      builder: (ctx, box) {
                        final size = Size(box.maxWidth, box.maxHeight);
                        final fit = PlanFit(pts, size);
                        int? nearest(Offset pos) {
                          var best = -1;
                          var bestD = 40.0;
                          for (var i = 0; i < pts.length; i++) {
                            final dd = (fit(pts[i]) - pos).distance;
                            if (dd < bestD) {
                              bestD = dd;
                              best = i;
                            }
                          }
                          return best < 0 ? null : best;
                        }

                        Vec2 toPlan(Offset o) => Vec2(
                          fit.minX + (o.dx - fit.ox) / fit.s,
                          fit.minY + (fit.height - o.dy - fit.oy) / fit.s,
                        );
                        final shown = [
                          for (var i = 0; i < pts.length; i++)
                            i == _dragCorner && _dragTo != null
                                ? _dragTo!
                                : pts[i],
                        ];
                        return GestureDetector(
                          onTapUp: (d) {
                            final best = nearest(d.localPosition);
                            if (best == null) return;
                            setState(() => _selected = best);
                            final photo = r.photos.where(
                              (p) =>
                                  p.corner != null &&
                                  p.corner! < r.rawPoints.length &&
                                  r.finalIndexOfRaw(p.corner!) == best,
                            );
                            if (photo.isNotEmpty) _showPhoto(photo.first);
                          },
                          onLongPressStart: !_editing
                              ? null
                              : (d) {
                                  final best = nearest(d.localPosition);
                                  if (best != null) _cornerMenu(best);
                                },
                          onPanStart: !_editing
                              ? null
                              : (d) {
                                  final best = nearest(d.localPosition);
                                  setState(() {
                                    _dragCorner = best;
                                    _selected = best;
                                    _dragTo = best == null ? null : pts[best];
                                  });
                                },
                          onPanUpdate: !_editing
                              ? null
                              : (d) {
                                  if (_dragCorner == null) return;
                                  final p = toPlan(d.localPosition);
                                  // 1 cm grid so sizes stay clean.
                                  setState(
                                    () => _dragTo = Vec2(
                                      (p.x * 100).round() / 100,
                                      (p.y * 100).round() / 100,
                                    ),
                                  );
                                },
                          onPanEnd: !_editing
                              ? null
                              : (_) {
                                  final i = _dragCorner, to = _dragTo;
                                  setState(() {
                                    _dragCorner = null;
                                    _dragTo = null;
                                  });
                                  if (i != null &&
                                      to != null &&
                                      (to - pts[i]).length > 0.005) {
                                    _edit(() => r.moveCorner(i, to));
                                  }
                                },
                          child: CustomPaint(
                            size: size,
                            painter: PlanPainter(
                              points: shown,
                              openings: _dragCorner == null ? ops : const [],
                              showLabels: true,
                              photoCorners: photoCorners,
                              selectedCorner: _selected,
                              cornerLevels: {
                                for (var i = 0; i < pts.length; i++)
                                  i: r.cornerLevel(i),
                              },
                              highlightCorners: _dragCorner == null
                                  ? hlCorners
                                  : const {},
                              highlightWalls: _dragCorner == null
                                  ? hlWalls
                                  : const {},
                              highlightColor: focus != null
                                  ? _color(focus.level)
                                  : worst,
                              stairs: _dragCorner == null
                                  ? [
                                      for (final g in r.stairGeometries)
                                        for (var i = 0; i < g.count; i++)
                                          g.tread(i),
                                    ]
                                  : const [],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _editing ? Icons.edit : Icons.lock_outline,
                        size: 16,
                        color: _editing
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _editing
                              ? tr(
                                  'Edit mode: drag a corner to move it, long-press to delete, '
                                  'tap a wall below to type its length. Tap Done when finished.',
                                )
                              : tr(
                                  'View only: tap a corner to see its photo, tap Edit to change the plan. '
                                  'Dots: green good, orange weak, red poor.',
                                ),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: _editing
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                            fontWeight: _editing
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              SwitchListTile(
                title: Text(tr('Square corners (regular room)')),
                subtitle: Text(
                  tr('Snaps walls that are almost 90° to exactly 90°'),
                ),
                value: r.regularize,
                onChanged: _editing
                    ? (v) => _edit(() => r.regularize = v)
                    : null,
              ),
              ListTile(
                title: Text(tr('Ceiling height')),
                subtitle: Text(
                  r.heightMeasured
                      ? tr('measured in AR')
                      : r.heightTyped
                      ? tr('typed in (tape / laser)')
                      : tr('not measured: tap Edit, then here to type it'),
                ),
                trailing: Text(
                  tr('{0} m', [r.height.toStringAsFixed(3)]),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: !_editing
                    ? null
                    : () async {
                        final v = await _askNumber(
                          tr('Ceiling height'),
                          r.height,
                        );
                        if (v != null && v > 0)
                          _edit(
                            () => r
                              ..height = v
                              ..heightTyped = true,
                          );
                      },
              ),
              ListTile(
                title: Text(tr('Wall thickness (drawing)')),
                trailing: Text(
                  tr('{0} m', [r.wallThickness.toStringAsFixed(2)]),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: !_editing
                    ? null
                    : () async {
                        final v = await _askNumber(
                          tr('Wall thickness'),
                          r.wallThickness,
                        );
                        if (v != null && v > 0)
                          _edit(() => r.wallThickness = v);
                      },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: StatTile(
                      Icons.square_foot,
                      tr('{0} m²', [r.area.toStringAsFixed(2)]),
                      tr('floor area'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(
                      Icons.crop_free,
                      tr('{0} m', [r.perimeter.toStringAsFixed(2)]),
                      tr('perimeter'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: StatTile(
                      Icons.view_in_ar,
                      tr('{0} m³', [r.volume.toStringAsFixed(2)]),
                      tr('volume'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(
                      Icons.wallpaper,
                      tr('{0} m²', [r.netWallArea.toStringAsFixed(2)]),
                      tr('net wall area'),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 2),
                child: Text(
                  tr('Walls'),
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              for (var i = 0; i < pts.length; i++)
                ListTile(
                  dense: true,
                  title: Text(
                    tr('Wall W{0} ({1}→{2})', [
                      i + 1,
                      cornerLabel(i),
                      cornerLabel((i + 1) % pts.length),
                    ]),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr('{0} m', [lengths[i].toStringAsFixed(3)]) +
                            (r.tapeMeasures.containsKey(i)
                                ? '  ${tr('(tape)')}'
                                : ''),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (_editing) ...[
                        const SizedBox(width: 6),
                        Icon(
                          Icons.edit,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ],
                    ],
                  ),
                  onTap: _editing ? () => _editWall(i) : null,
                ),
              for (final g in r.stairGeometries) ...[
                const Divider(),
                _row(
                  tr('Stair: {0} steps', [g.count]),
                  tr('width {0} m', [g.width.toStringAsFixed(2)]),
                ),
                _row(
                  tr('Riser / tread'),
                  tr('{0} / {1} cm', [
                    (g.avgRiser * 100).toStringAsFixed(1),
                    (g.avgTread * 100).toStringAsFixed(1),
                  ]),
                ),
                _row(
                  tr('Total rise / run'),
                  tr('{0} / {1} m', [
                    g.totalRise.toStringAsFixed(2),
                    g.totalRun.toStringAsFixed(2),
                  ]),
                ),
              ],
              if (ops.isNotEmpty) const Divider(),
              for (final o in ops)
                _row(
                  o.opening.auto
                      ? tr('{0} (auto) on W{1}', [
                          o.opening.type == OpeningType.door
                              ? tr('door')
                              : tr('window'),
                          o.wall + 1,
                        ])
                      : tr('{0} on W{1}', [
                          o.opening.type == OpeningType.door
                              ? tr('door')
                              : tr('window'),
                          o.wall + 1,
                        ]),
                  tr('{0} × {1} m', [
                    (o.end - o.start).toStringAsFixed(2),
                    (o.top - o.bottom).toStringAsFixed(2),
                  ]),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _fixLabel(Fix f) {
    final n = r.points.length;
    return switch (f.kind) {
      FixKind.cleanUp => tr('Clean up corners'),
      FixKind.tape => tr('Tape length W{0}', [(f.target ?? 0) + 1]),
      FixKind.height => tr('Enter height'),
      FixKind.squaringOff => tr('Turn off squaring'),
      FixKind.deleteCorner => tr('Delete corner {0}', [
        cornerLabel((f.target ?? 0) % math.max(n, 1)),
      ]),
      FixKind.moveCorners => tr('Fix on plan'),
      FixKind.deleteCheck => tr('Remove 2nd measure'),
      FixKind.deleteStair => tr('Delete stair'),
    };
  }

  IconData _fixIcon(FixKind k) => switch (k) {
    FixKind.cleanUp => Icons.cleaning_services,
    FixKind.tape => Icons.straighten,
    FixKind.height => Icons.height,
    FixKind.squaringOff => Icons.crop_square,
    FixKind.deleteCorner => Icons.delete_outline,
    FixKind.moveCorners => Icons.open_with,
    FixKind.deleteCheck => Icons.remove_circle_outline,
    FixKind.deleteStair => Icons.delete_outline,
  };

  Future<void> _applyFix(BuildContext ctx, Check c, Fix f) async {
    switch (f.kind) {
      case FixKind.cleanUp:
        var n = 0;
        _edit(() => n = r.cleanUp());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              n == 0
                  ? tr('Nothing to clean up.')
                  : tr('Removed {0} extra corner(s). Undo is at the top.', [n]),
            ),
          ),
        );
      case FixKind.tape:
        await _tapeFor(f.target ?? 0);
      case FixKind.height:
        final v = await _askNumber(tr('Ceiling height'), r.height);
        if (v != null && v > 0)
          _edit(
            () => r
              ..height = v
              ..heightTyped = true,
          );
      case FixKind.squaringOff:
        _edit(() => r.regularize = false);
      case FixKind.deleteCorner:
        _edit(() => r.deleteCorner(f.target!));
      case FixKind.moveCorners:
        if (!_editing) setState(() => _editing = true);
        _showOnPlan(ctx, c);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Drag the circled corners to their correct place. Undo is at the top.',
              ),
            ),
          ),
        );
      case FixKind.deleteCheck:
        _edit(() => r.remeasures.removeAt(f.target!));
      case FixKind.deleteStair:
        _edit(() => r.stairs.removeAt(f.target!));
    }
  }

  void _showOnPlan(BuildContext ctx, Check c) {
    setState(() => _focus = c);
    DefaultTabController.of(ctx).animateTo(0);
  }

  Widget _checkCard(BuildContext ctx, Check c) {
    final col = c.accepted ? Colors.blueGrey : _color(c.level);
    final hasPlace = c.corners.isNotEmpty || c.walls.isNotEmpty;
    return Card(
      shape: RoundedRectangleBorder(
        side: BorderSide(color: col, width: 1.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  c.accepted ? Icons.verified_user : _icon(c.level),
                  color: col,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.label,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
                Text(
                  c.accepted
                      ? tr('ACCEPTED')
                      : (c.level == CheckLevel.fail
                            ? tr('ERROR')
                            : tr('WARNING')),
                  style: TextStyle(
                    color: col,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(c.detail),
            if (c.help != null && !c.accepted) ...[
              const SizedBox(height: 4),
              Text(
                tr('How to fix: {0}', [c.help]),
                style: const TextStyle(color: Colors.black54),
              ),
            ],
            Wrap(
              spacing: 6,
              runSpacing: 0,
              children: [
                if (!c.accepted)
                  for (final f in c.fixes)
                    if (f.kind != FixKind.moveCorners || hasPlace)
                      FilledButton.tonalIcon(
                        onPressed: () => _applyFix(ctx, c, f),
                        icon: Icon(_fixIcon(f.kind), size: 18),
                        label: Text(_fixLabel(f)),
                      ),
                if (hasPlace)
                  TextButton.icon(
                    onPressed: () => _showOnPlan(ctx, c),
                    icon: const Icon(Icons.place, size: 18),
                    label: Text(tr('Show on plan')),
                  ),
                TextButton.icon(
                  onPressed: () => _edit(
                    () => c.accepted
                        ? r.acceptedChecks.remove(c.title)
                        : r.acceptedChecks.add(c.title),
                  ),
                  icon: Icon(c.accepted ? Icons.undo : Icons.check, size: 18),
                  label: Text(
                    c.accepted ? tr('Un-accept') : tr('Accept as is'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _checks() {
    final checks = validateRoom(r);
    final overall = overallLevel(checks);
    final lens = r.uncalibratedLengths;
    final problems = checks.where((c) => c.isProblem).toList()
      ..sort(
        (a, b) => (a.level == CheckLevel.fail ? 0 : 1).compareTo(
          b.level == CheckLevel.fail ? 0 : 1,
        ),
      );
    final accepted = checks.where((c) => c.accepted).toList();
    final passed = checks.where((c) => !c.isProblem && !c.accepted).toList();
    return Builder(
      builder: (ctx) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            color: _color(overall).withValues(alpha: 0.15),
            child: ListTile(
              leading: Icon(_icon(overall), color: _color(overall), size: 36),
              title: Text(switch (overall) {
                CheckLevel.pass => tr('Sizes verified'),
                CheckLevel.warn => tr('Usable, {0} warning(s) to review', [
                  problems.length,
                ]),
                _ => tr('{0} error(s): fix before using the sizes', [
                  problems.where((c) => c.level == CheckLevel.fail).length,
                ]),
              }),
              subtitle: Text(
                tr('{0} of {1} checks passed', [
                      passed.where((c) => c.level == CheckLevel.pass).length,
                      checks.length,
                    ]) +
                    (accepted.isNotEmpty
                        ? tr(', {0} accepted by you', [accepted.length])
                        : ''),
              ),
            ),
          ),
          if (problems.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: Text(
                tr('To fix'),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
          for (final c in problems) _checkCard(ctx, c),
          for (final c in accepted) _checkCard(ctx, c),
          if (passed.isNotEmpty)
            ExpansionTile(
              title: Text(tr('Passed ({0})', [passed.length])),
              initiallyExpanded: problems.isEmpty,
              children: [
                for (final c in passed)
                  ListTile(
                    leading: Icon(_icon(c.level), color: _color(c.level)),
                    title: Text(c.label),
                    subtitle: Text(c.detail),
                    dense: true,
                  ),
              ],
            ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              tr('Tape / laser reference'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              tr(
                'Measure one or two walls with a tape or laser meter and enter them. '
                'The whole room is scaled to match (calibration), and the difference is reported.',
              ),
            ),
          ),
          for (var i = 0; i < lens.length; i++)
            ListTile(
              dense: true,
              title: Text(
                tr('W{0}  scan {1} m', [i + 1, lens[i].toStringAsFixed(3)]),
              ),
              trailing: r.tapeMeasures.containsKey(i)
                  ? Text(
                      tr('tape {0} m', [r.tapeMeasures[i]!.toStringAsFixed(3)]),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    )
                  : const Icon(Icons.straighten),
              onTap: () => _tapeFor(i),
            ),
        ],
      ),
    );
  }

  Widget _photosStep() {
    if (r.photos.isEmpty) {
      return Center(child: Text(tr('No camera photos for this room.')));
    }
    return GridView.count(
      crossAxisCount: 2,
      padding: const EdgeInsets.all(8),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (final p in r.photos)
          InkWell(
            onTap: () => _showPhoto(p),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    File(p.path),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        const ColoredBox(color: Colors.black12),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    color: Colors.black54,
                    padding: const EdgeInsets.all(4),
                    child: Text(
                      p.corner != null && p.corner! < r.rawPoints.length
                          ? tr('Corner {0}', [
                              cornerLabel(r.finalIndexOfRaw(p.corner!)),
                            ])
                          : p.label,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Color _color(CheckLevel l) => switch (l) {
    CheckLevel.pass => Colors.green,
    CheckLevel.warn => Colors.orange,
    CheckLevel.fail => Colors.red,
    CheckLevel.info => Colors.blueGrey,
  };
  IconData _icon(CheckLevel l) => switch (l) {
    CheckLevel.pass => Icons.check_circle,
    CheckLevel.warn => Icons.warning_amber,
    CheckLevel.fail => Icons.cancel,
    CheckLevel.info => Icons.info_outline,
  };

  @override
  Widget build(BuildContext context) {
    final overall = overallLevel(validateRoom(r));
    return DefaultTabController(
      length: 4,
      initialIndex: widget.initialStep,
      child: Scaffold(
        appBar: AppBar(
          title: GestureDetector(
            onTap: _rename,
            child: Text(_editing ? tr('{0} · editing', [r.name]) : r.name),
          ),
          backgroundColor: _editing
              ? Theme.of(context).colorScheme.primaryContainer
                    .withValues(alpha: 0.5)
              : null,
          actions: [
            if (_editing)
              IconButton(
                tooltip: tr('Undo edit'),
                onPressed: _undoStack.isEmpty ? null : _undoEdit,
                icon: const Icon(Icons.undo),
              ),
            _editing
                ? FilledButton.icon(
                    onPressed: () => _setEditing(false),
                    icon: const Icon(Icons.check),
                    label: Text(tr('Done')),
                  )
                : OutlinedButton.icon(
                    onPressed: () => _setEditing(true),
                    icon: const Icon(Icons.edit),
                    label: Text(tr('Edit')),
                  ),
            IconButton(
              tooltip: tr('Delete room'),
              onPressed: _deleteRoom,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
          bottom: TabBar(
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            tabs: [
              Tab(text: tr('1 · 2D')),
              Tab(text: tr('2 · 3D')),
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        tr('3 · Checks'),
                        overflow: TextOverflow.fade,
                        softWrap: false,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(_icon(overall), size: 15, color: _color(overall)),
                  ],
                ),
              ),
              Tab(text: tr('4 · Photos')),
            ],
          ),
        ),
        body: TabBarView(
          physics: const NeverScrollableScrollPhysics(), // 3D view uses drags
          children: [
            _plan2d(),
            Card(
              margin: const EdgeInsets.all(12),
              child: Room3DView(room: r),
            ),
            _checks(),
            _photosStep(),
          ],
        ),
      ),
    );
  }

  Widget _row(String a, String b) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(a)),
        Text(b, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );
}
