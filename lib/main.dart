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
          '${d.rooms.length} room(s) from the unfinished scan added. '
          'Open each one to check its walls.',
        ),
      ),
    );
  }

  Future<void> _discardDraft() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard the unfinished scan?'),
        content: const Text(
          'Its rooms are deleted and cannot be brought back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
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
                    'Unfinished scan saved as a draft',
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
              '${d.rooms.length} room(s) · ${area.toStringAsFixed(2)} m² · '
              'saved ${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)} '
              'when the app was closed during the scan.',
              style: const TextStyle(color: Color(0xFF7C2D12)),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _discardDraft,
                  child: const Text('Discard'),
                ),
                const SizedBox(width: 6),
                FilledButton.icon(
                  onPressed: _addDraft,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add to project'),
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
            '${rooms.length} rooms added and placed as scanned · '
            'home total ${p.totalArea.toStringAsFixed(2)} m²',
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
        content: Text('"${r.name}" deleted'),
        action: SnackBarAction(
          label: 'UNDO',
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
          .showSnackBar(const SnackBar(content: Text('Scan a room first.')));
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
          title: const Text('CAD files created'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (res.savedFolder != null)
                  Text(
                    'Saved on the phone in:\n${res.savedFolder}\n',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                if (res.error != null)
                  Text('Could not save to Downloads: ${res.error}\n'),
                for (final f in res.files) Text('• ${f.uri.pathSegments.last}'),
                const SizedBox(height: 8),
                Text(
                  'Units: ${_units == DxfUnits.millimeters ? 'millimetres' : 'metres'}. '
                  'Open the .dxf in AutoCAD and Save As .dwg if needed.',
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
              child: const Text('Close'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Exporter.share(_project!, res.files);
              },
              icon: const Icon(Icons.share),
              label: const Text('Share'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Export failed: $e')));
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
        title: const Text('Project name'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('OK'),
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
                          '${r.area.toStringAsFixed(2)} m²  ·  ${r.points.length} walls  ·  '
                          'H ${r.height.toStringAsFixed(2)} m',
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
                      const PopupMenuItem(
                        value: 'open',
                        child: ListTile(
                          leading: Icon(Icons.open_in_new),
                          title: Text('Open / edit'),
                        ),
                      ),
                      if (p.rooms.length > 1)
                        const PopupMenuItem(
                          value: 'join',
                          child: ListTile(
                            leading: Icon(Icons.door_front_door_outlined),
                            title: Text('Join to home by door'),
                          ),
                        ),
                      PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          leading: Icon(Icons.delete_outline, color: cs.error),
                          title: Text(
                            'Delete room',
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
              'rooms',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: StatTile(
              Icons.square_foot,
              '${p.totalArea.toStringAsFixed(1)} m²',
              'total area',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: StatTile(
              Icons.verified_outlined,
              '$verified / ${p.rooms.length}',
              'verified',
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
              'Scan your first room',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            Text(
              'Turn rooms into AutoCAD plans in a few minutes.',
              style: TextStyle(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            step(1, 'Point the camera at the floor and move slowly.'),
            step(2, 'Tap + on each corner where the walls meet the floor.'),
            step(3, 'Add doors, windows and stairs, then export CAD files.'),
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
            tooltip: 'Settings',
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
                'Rooms',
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
                    label: const Text('Scan room'),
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
                    label: const Text('Export CAD'),
                  ),
                ),
              ],
            ),
    ),
  );
}
