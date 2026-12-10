import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/geometry.dart';
import '../core/home.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/validation.dart';
import 'plan_painter.dart';
import 'room_3d_view.dart';
import 'theme.dart';

/// The whole home: every room where it sits. Tap a room to select it, drag
/// it to move, rotate it, or join it to another room through a shared door.
class HomePlanView extends StatefulWidget {
  final Project project;
  final VoidCallback onChanged;
  final void Function(Room room) onOpenRoom;
  const HomePlanView({
    super.key,
    required this.project,
    required this.onChanged,
    required this.onOpenRoom,
  });

  @override
  State<HomePlanView> createState() => _HomePlanViewState();
}

class _HomePlanViewState extends State<HomePlanView> {
  Room? _sel;
  PlanFit? _dragFit; // frozen while dragging so the view doesn't rescale
  bool _three = false; // 3D view of the whole home

  Widget _viewSwitch() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final three in [false, true])
            GestureDetector(
              onTap: () => setState(() {
                _three = three;
                _sel = null;
              }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _three == three ? cs.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Text(
                  three ? '3D' : '2D',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: _three == three ? cs.onPrimary : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Project get p => widget.project;

  @override
  Widget build(BuildContext context) {
    autoPlace(p);
    final rooms = p.rooms.where((r) => r.rawPoints.length >= 3).toList();
    if (_sel != null && !rooms.contains(_sel)) _sel = null;
    final joined = rooms.where((r) => r.placed).length;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: const Icon(Icons.home_work),
            title: Text(
              tr('Home plan · {0} room(s) · {1} m²', [
                rooms.length,
                homeArea(p).toStringAsFixed(2),
              ]),
            ),
            trailing: rooms.isEmpty ? null : _viewSwitch(),
            subtitle: Text(
              _three
                  ? tr('Whole home in 3D: drag to rotate, pinch to zoom.')
                  : rooms.length < 2
                  ? tr('Scan more rooms: they are joined here into one home.')
                  : (joined == rooms.length
                        ? tr(
                            'All rooms joined. Tap a room to select, drag to move.',
                          )
                        : tr(
                            '{0} room(s) not joined yet: select one, then "Join by door".',
                            [rooms.length - joined],
                          )),
            ),
          ),
          if (_three)
            Expanded(child: Home3DView(project: p))
          else
            Expanded(
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final size = Size(box.maxWidth, box.maxHeight);
                  final all = [for (final r in rooms) ...r.homePoints];
                  if (all.isEmpty) return const SizedBox();
                  final fit = _dragFit ?? PlanFit(all, size);
                  return GestureDetector(
                    onTapUp: (d) => setState(
                      () => _sel = roomAt(p, _toPlan(fit, d.localPosition)),
                    ),
                    onDoubleTapDown: (d) {
                      final r = roomAt(p, _toPlan(fit, d.localPosition));
                      if (r != null) widget.onOpenRoom(r);
                    },
                    onPanStart: (d) {
                      final r = roomAt(p, _toPlan(fit, d.localPosition));
                      setState(() {
                        _sel = r;
                        _dragFit = r == null ? null : fit;
                      });
                    },
                    onPanUpdate: (d) {
                      final r = _sel;
                      if (r == null || _dragFit == null) return;
                      setState(() {
                        r.homeOffset =
                            r.homeOffset +
                            Vec2(d.delta.dx / fit.s, -d.delta.dy / fit.s);
                        r.placed = true;
                      });
                    },
                    onPanEnd: (_) {
                      if (_dragFit == null) return;
                      final r = _sel!;
                      // 5 cm grid keeps positions tidy.
                      r.homeOffset = Vec2(
                        (r.homeOffset.x * 20).round() / 20,
                        (r.homeOffset.y * 20).round() / 20,
                      );
                      setState(() => _dragFit = null);
                      widget.onChanged();
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _HomePainter(rooms, fit, _sel),
                    ),
                  );
                },
              ),
            ),
          if (_sel != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _sel!.name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _join(_sel!),
                    icon: const Icon(Icons.door_front_door_outlined, size: 18),
                    label: Text(tr('Join by door')),
                  ),
                  IconButton.filledTonal(
                    tooltip: tr('Rotate 90°'),
                    onPressed: () => _rotate(_sel!),
                    icon: const Icon(Icons.rotate_90_degrees_ccw),
                  ),
                  IconButton.filledTonal(
                    tooltip: tr('Open room'),
                    onPressed: () => widget.onOpenRoom(_sel!),
                    icon: const Icon(Icons.open_in_new),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Vec2 _toPlan(PlanFit f, Offset o) => Vec2(
    f.minX + (o.dx - f.ox) / f.s,
    f.minY + (f.height - o.dy - f.oy) / f.s,
  );

  void _rotate(Room r) {
    // Rotate about the room's centre.
    final c = centroid(r.homePoints);
    r.homeAngle += math.pi / 2;
    final c2 = centroid(r.homePoints);
    r.homeOffset = r.homeOffset + (c - c2);
    r.placed = true;
    setState(() {});
    widget.onChanged();
  }

  Future<void> _join(Room r) async {
    final ok = await showJoinDialog(context, p, r);
    if (ok) {
      setState(() {});
      widget.onChanged();
    }
  }
}

/// Lets the user pick which door [room] shares with another room, then
/// places the room on the other side of that wall.
Future<bool> showJoinDialog(
  BuildContext context,
  Project p,
  Room room, {
  bool suggestion = false,
}) async {
  final matches = doorMatches(p, room);
  if (matches.isEmpty) {
    if (!suggestion) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('No shared door found')),
          content: Text(
            tr(
              'To join "{0}", both rooms need the connecting door marked '
              '(Doors step of the scan). You can also drag the room into place on the home plan.',
              [room.name],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('OK')),
            ),
          ],
        ),
      );
    }
    return false;
  }
  final pick = await showDialog<DoorMatch>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        suggestion
            ? tr('Join "{0}" to the home?', [room.name])
            : tr('Which door joins "{0}"?', [room.name]),
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(
              suggestion
                  ? tr(
                      'This door looks like the same door as one in another room. '
                      'Joining puts both rooms on the two sides of that wall.',
                    )
                  : tr('Pick the same door seen from both rooms.'),
            ),
            const SizedBox(height: 8),
            for (final (i, m) in matches.take(8).indexed)
              Card(
                color: i == 0 && m.widthDiff < 0.15
                    ? Colors.green.withValues(alpha: 0.12)
                    : null,
                child: ListTile(
                  leading: const Icon(Icons.door_front_door),
                  title: Text(
                    tr('{0} (W{1}, {2} m)  ↔  {3} (W{4}, {5} m)', [
                      m.a.name,
                      m.da.wall + 1,
                      m.widthA.toStringAsFixed(2),
                      m.b.name,
                      m.db.wall + 1,
                      m.widthB.toStringAsFixed(2),
                    ]),
                  ),
                  subtitle: Text(
                    m.widthDiff < 0.05
                        ? tr('Same width: best match')
                        : tr('Width differs by {0} cm', [
                            (m.widthDiff * 100).toStringAsFixed(0),
                          ]),
                  ),
                  onTap: () => Navigator.pop(ctx, m),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(suggestion ? tr('Later') : tr('Cancel')),
        ),
      ],
    ),
  );
  if (pick == null) return false;
  connectByDoor(pick);
  return true;
}

class _HomePainter extends CustomPainter {
  final List<Room> rooms;
  final PlanFit fit;
  final Room? sel;
  _HomePainter(this.rooms, this.fit, this.sel);

  static const _fills = [
    Color(0xFFE3F2FD),
    Color(0xFFFFF3E0),
    Color(0xFFE8F5E9),
    Color(0xFFF3E5F5),
    Color(0xFFFFEBEE),
    Color(0xFFE0F7FA),
    Color(0xFFFFFDE7),
    Color(0xFFEFEBE9),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (final (i, r) in rooms.indexed) {
      final pts = [for (final v in r.homePoints) fit(v)];
      final path = Path()..addPolygon(pts, true);
      canvas.drawPath(path, Paint()..color = _fills[i % _fills.length]);
      final lvl = overallLevel(validateRoom(r));
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = identical(r, sel) ? 4 : 2.5
          ..color = identical(r, sel)
              ? brand
              : (r.placed ? Colors.black : Colors.black45),
      );
      final hp = r.points;
      for (final o in r.placedOpenings) {
        final a = hp[o.wall], b = hp[(o.wall + 1) % hp.length];
        final u = (b - a).unit;
        canvas.drawLine(
          fit(r.toHome(a + u * o.start)),
          fit(r.toHome(a + u * o.end)),
          Paint()
            ..strokeWidth = 5
            ..color = o.opening.type == OpeningType.door
                ? Colors.brown
                : Colors.blue,
        );
      }
      final c = fit(centroid(r.homePoints));
      final tp = TextPainter(
        text: TextSpan(
          style: const TextStyle(
            fontFamily: 'Roboto',
            fontFamilyFallback: ['DejaVu'],
            color: Colors.black87,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
          text:
              '${r.name}${lvl == CheckLevel.fail ? ' ✗' : (lvl == CheckLevel.warn ? ' ⚠' : ' ✓')}\n'
              '${tr('{0} m²', [r.area.toStringAsFixed(1)])}'
              '${r.placed ? '' : '\n${tr('(not joined)')}'}',
        ),
        textAlign: TextAlign.center,
        textDirection: I18n.rtl ? TextDirection.rtl : TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _HomePainter old) => true;
}
