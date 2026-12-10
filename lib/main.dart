import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/dxf_writer.dart';
import 'core/home.dart';
import 'core/i18n.dart';
import 'core/models.dart';
import 'core/settings.dart';
import 'core/storage.dart';
import 'core/validation.dart';
import 'ui/home_plan.dart';
import 'ui/plan_painter.dart';
import 'ui/room_screen.dart';
import 'ui/scan_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.load();
  runApp(const RoomScanApp());
}

/// Bumped when the language changes, so the whole app is rebuilt.
final languageChanged = ValueNotifier<int>(0);

/// The language to show: the setting, or the phone's if it is supported.
String pickLanguage(String setting, Locale phone) {
  if (setting != 'system') return setting;
  return I18n.supported.contains(phone.languageCode)
      ? phone.languageCode
      : 'en';
}

class RoomScanApp extends StatelessWidget {
  const RoomScanApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: languageChanged,
    builder: (context, _, _) {
      final phone = WidgetsBinding.instance.platformDispatcher.locale;
      I18n.lang = pickLanguage(AppSettings.i.language, phone);
      return MaterialApp(
        // A new key rebuilds every screen in the new language.
        key: ValueKey(I18n.lang),
        title: 'scan2cad',
        theme: appTheme(),
        debugShowCheckedModeBanner: false,
        locale: Locale(I18n.lang),
        supportedLocales: [for (final l in I18n.supported) Locale(l)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const HomeScreen(),
      );
    },
  );
}

class HomeScreen extends StatefulWidget {
  /// Shown instead of the saved project (used for README screenshots).
  final Project? demoProject;
  final ScanDraft? demoDraft;
  const HomeScreen({super.key, this.demoProject, this.demoDraft});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Project? _project;
  DxfUnits get _units => AppSettings.i.units;
  bool _busy = false;
  ScanDraft? _draft; // a scan interrupted when the app was closed

  @override
  void initState() {
    super.initState();
    if (widget.demoProject != null) {
      _project = widget.demoProject;
      _draft = widget.demoDraft;
      return;
    }
    ProjectStore.load().then((p) => setState(() => _project = p));
    ScanDraft.load().then((d) {
      if (mounted) setState(() => _draft = d);
    });
  }

  void _addDraft() {
    final d = _draft!;
    addScannedRooms(_project!, d.rooms);
    _save();
    ScanDraft.clear();
    setState(() => _draft = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(
            '{0} room(s) from the unfinished scan added. '
            'Open each one to check its walls.',
            [d.rooms.length],
          ),
        ),
      ),
    );
  }

  Future<void> _discardDraft() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Discard the unfinished scan?')),
        content: Text(tr('Its rooms are deleted and cannot be brought back.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Keep')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Discard')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    ScanDraft.clear();
    setState(() => _draft = null);
  }

  Widget _draftCard(ScanDraft d) {
    final t = d.savedAt;
    String two(int v) => v.toString().padLeft(2, '0');
    final area = d.rooms.fold(0.0, (a, r) => a + r.area);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      color: const Color(0xFFFFF4E0),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFF5C46B)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.save_outlined, color: Color(0xFFB45309)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('Unfinished scan saved as a draft'),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF7C2D12),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tr(
                '{0} room(s) · {1} m² · '
                'saved {2}/{3} {4}:{5} '
                'when the app was closed during the scan.',
                [
                  d.rooms.length,
                  area.toStringAsFixed(2),
                  two(t.day),
                  two(t.month),
                  two(t.hour),
                  two(t.minute),
                ],
              ),
              style: const TextStyle(color: Color(0xFF7C2D12)),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _discardDraft,
                  child: Text(tr('Discard')),
                ),
                const SizedBox(width: 6),
                FilledButton.icon(
                  onPressed: _addDraft,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('Add to project')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _save() {
    setState(() {});
    if (widget.demoProject != null) return;
    ProjectStore.save(_project!);
  }

  Future<void> _scanRoom() async {
    final p = _project!;
    final scanned = await Navigator.of(context).push<List<Room>>(
      MaterialPageRoute(
        builder: (_) => ScanScreen(roomName: 'Room ${p.rooms.length + 1}'),
      ),
    );
    final rooms = [
      for (final r in scanned ?? const <Room>[])
        if (r.rawPoints.length >= 3) r,
    ];
    if (rooms.isEmpty) return;
    addScannedRooms(p, rooms);
    _save();
    if (!mounted) return;
    if (rooms.length > 1) {
      // Several rooms from one scan: already placed together.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              '{0} rooms added and placed as scanned · '
              'home total {1} m²',
              [rooms.length, p.totalArea.toStringAsFixed(2)],
            ),
          ),
        ),
      );
      return;
    }
    final room = rooms.single;
    // Step by step: open the new room on its 2D plan first.
    final deleted = await _openRoom(room);
    if (deleted || !mounted || p.rooms.length < 2) return;
    // Then put it into the home: suggest the matching door.
    if (await showJoinDialog(context, p, room, suggestion: true)) _save();
  }

  /// Opens a room; returns true if the user deleted it there.
  Future<bool> _openRoom(Room r) async {
    final res = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => RoomScreen(room: r, onChanged: _save),
      ),
    );
    if (res == 'delete') {
      _removeRoom(r);
      return true;
    }
    setState(() {});
    return false;
  }

  void _removeRoom(Room r) {
    final p = _project!;
    final at = p.rooms.indexOf(r);
    if (at < 0) return;
    p.rooms.removeAt(at);
    _save();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('"{0}" deleted', [r.name])),
        action: SnackBarAction(
          label: tr('UNDO'),
          onPressed: () {
            p.rooms.insert(at.clamp(0, p.rooms.length), r);
            _save();
          },
        ),
      ),
    );
  }

  Future<void> _createCad() async {
    if (_project!.rooms.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Scan a room first.'))));
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await Exporter.createAll(_project!, _units);
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.task_alt, color: Colors.green, size: 40),
          title: Text(tr('CAD files created')),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (res.savedFolder != null)
                  Text(
                    tr('Saved on the phone in:\n{0}\n', [res.savedFolder]),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                if (res.error != null)
                  Text(tr('Could not save to Downloads: {0}\n', [res.error])),
                for (final f in res.files) Text('• ${f.uri.pathSegments.last}'),
                const SizedBox(height: 8),
                Text(
                  tr(
                    'Units: {0}. '
                    'Open the .dxf in AutoCAD and Save As .dwg if needed.',
                    [
                      _units == DxfUnits.millimeters
                          ? tr('millimetres')
                          : tr('metres'),
                    ],
                  ),
                  style: TextStyle(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Close')),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Exporter.share(_project!, res.files);
              },
              icon: const Icon(Icons.share),
              label: Text(tr('Share')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('Export failed: {0}', [e]))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renameProject() async {
    final c = TextEditingController(text: _project!.name);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Project name')),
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
      _project!.name = v;
      _save();
    }
  }

  Widget _roomCard(Project p, Room r) {
    final cs = Theme.of(context).colorScheme;
    final level = overallLevel(validateRoom(r));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Dismissible(
        key: ObjectKey(r),
        direction: DismissDirection.endToStart,
        background: Container(
          decoration: BoxDecoration(
            color: cs.error,
            borderRadius: BorderRadius.circular(16),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          child: Icon(Icons.delete_outline, color: cs.onError),
        ),
        confirmDismiss: (_) => confirmDeleteRoom(context, r),
        onDismissed: (_) => _removeRoom(r),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _openRoom(r),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
              child: Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: CustomPaint(
                      painter: PlanPainter(
                        points: r.points,
                        showLengths: false,
                        showCorners: false,
                        color: cs.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.name,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tr('{0} m²  ·  {1} walls  ·  H {2} m', [
                            r.area.toStringAsFixed(2),
                            r.points.length,
                            r.height.toStringAsFixed(2),
                          ]),
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        StatusChip(level),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'open') _openRoom(r);
                      if (v == 'join' && await showJoinDialog(context, p, r))
                        _save();
                      if (v == 'delete' && await confirmDeleteRoom(context, r))
                        _removeRoom(r);
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'open',
                        child: ListTile(
                          leading: const Icon(Icons.open_in_new),
                          title: Text(tr('Open / edit')),
                        ),
                      ),
                      if (p.rooms.length > 1)
                        PopupMenuItem(
                          value: 'join',
                          child: ListTile(
                            leading: const Icon(Icons.door_front_door_outlined),
                            title: Text(tr('Join to home by door')),
                          ),
                        ),
                      PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          leading: Icon(Icons.delete_outline, color: cs.error),
                          title: Text(
                            tr('Delete room'),
                            style: TextStyle(color: cs.error),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _summary(Project p) {
    final verified = p.rooms
        .where((r) => overallLevel(validateRoom(r)) == CheckLevel.pass)
        .length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: StatTile(
              Icons.meeting_room_outlined,
              '${p.rooms.length}',
              tr('rooms'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: StatTile(
              Icons.square_foot,
              tr('{0} m²', [p.totalArea.toStringAsFixed(1)]),
              tr('total area'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: StatTile(
              Icons.verified_outlined,
              '$verified / ${p.rooms.length}',
              tr('verified'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    final cs = Theme.of(context).colorScheme;
    Widget step(int n, String t) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: cs.primaryContainer,
            child: Text(
              '$n',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: cs.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(t)),
        ],
      ),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.5),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.view_in_ar, size: 56, color: cs.primary),
            ),
            const SizedBox(height: 18),
            Text(
              tr('Scan your first room'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            Text(
              tr('Turn rooms into AutoCAD plans in a few minutes.'),
              style: TextStyle(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            step(1, tr('Point the camera at the floor and move slowly.')),
            step(2, tr('Tap + on each corner where the walls meet the floor.')),
            step(
              3,
              tr('Add doors, windows and stairs, then export CAD files.'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _project;
    if (p == null)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          onTap: _renameProject,
          borderRadius: BorderRadius.circular(8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(p.name, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 6),
              Icon(
                Icons.edit_outlined,
                size: 16,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: tr('Settings'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () async {
              await Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
              setState(() {});
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (_draft != null) _draftCard(_draft!),
          Expanded(child: _body(p)),
        ],
      ),
      bottomNavigationBar: _bottomBar(),
    );
  }

  Widget _body(Project p) => p.rooms.isEmpty
      ? _empty()
      : ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            _summary(p),
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.40,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: HomePlanView(
                  project: p,
                  onChanged: _save,
                  onOpenRoom: _openRoom,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
              child: Text(
                tr('Rooms'),
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            for (final r in p.rooms) _roomCard(p, r),
          ],
        );

  Widget _bottomBar() => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: _busy
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: LinearProgressIndicator(),
            )
          : Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _scanRoom,
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(tr('Scan room')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _project!.rooms.isEmpty ? null : _createCad,
                    icon: const Icon(Icons.architecture),
                    label: Text(tr('Export CAD')),
                  ),
                ),
              ],
            ),
    ),
  );
}
