import 'package:flutter/material.dart';

import 'core/dxf_writer.dart';
import 'core/models.dart';
import 'core/storage.dart';
import 'core/validation.dart';
import 'ui/home_plan.dart';
import 'ui/plan_painter.dart';
import 'ui/room_screen.dart';
import 'ui/scan_screen.dart';

void main() => runApp(const RoomScanApp());

class RoomScanApp extends StatelessWidget {
  const RoomScanApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Room Scan CAD',
    theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
    home: const HomeScreen(),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Project? _project;
  DxfUnits _units = DxfUnits.millimeters;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ProjectStore.load().then((p) => setState(() => _project = p));
  }

  void _save() {
    setState(() {});
    ProjectStore.save(_project!);
  }

  Future<void> _scanRoom() async {
    final room = await Navigator.of(context).push<Room>(
      MaterialPageRoute(
        builder: (_) =>
            ScanScreen(roomName: 'Room ${_project!.rooms.length + 1}'),
      ),
    );
    if (room != null && room.rawPoints.length >= 3) {
      _project!.rooms.add(room);
      _save();
      if (!mounted) return;
      // Step by step: open the new room on its 2D plan first.
      final deleted = await _openRoom(room);
      if (deleted || !mounted || _project!.rooms.length < 2) return;
      // Then put it into the home: suggest the matching door.
      if (await showJoinDialog(context, _project!, room, suggestion: true))
        _save();
    }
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
                  style: const TextStyle(color: Colors.black54),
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

  @override
  Widget build(BuildContext context) {
    final p = _project;
    if (p == null)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(onTap: _renameProject, child: Text(p.name)),
        actions: [
          PopupMenuButton<DxfUnits>(
            tooltip: 'DXF units',
            initialValue: _units,
            onSelected: (u) => setState(() => _units = u),
            icon: const Icon(Icons.straighten),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: DxfUnits.millimeters,
                child: Text('DXF in millimetres'),
              ),
              PopupMenuItem(
                value: DxfUnits.meters,
                child: Text('DXF in metres'),
              ),
            ],
          ),
        ],
      ),
      body: p.rooms.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Tap "Scan room" and point the camera at the floor.\n\n'
                  'Then tap each corner of the room where the walls meet the floor.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              children: [
                SizedBox(
                  height: MediaQuery.of(context).size.height * 0.45,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: HomePlanView(
                      project: p,
                      onChanged: _save,
                      onOpenRoom: _openRoom,
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    'Rooms',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                for (final r in p.rooms)
                  Dismissible(
                    key: ObjectKey(r),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: Colors.red,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 16),
                      child: const Icon(Icons.delete, color: Colors.white),
                    ),
                    confirmDismiss: (_) => confirmDeleteRoom(context, r),
                    onDismissed: (_) => _removeRoom(r),
                    child: ListTile(
                      leading: SizedBox(
                        width: 48,
                        height: 48,
                        child: CustomPaint(
                          painter: PlanPainter(
                            points: r.points,
                            showLengths: false,
                            showCorners: false,
                          ),
                        ),
                      ),
                      title: Text(r.name),
                      subtitle: Text(
                        '${r.area.toStringAsFixed(2)} m²  ·  '
                        '${r.points.length} walls  ·  H ${r.height.toStringAsFixed(2)} m  ·  '
                        '${switch (overallLevel(validateRoom(r))) {
                          CheckLevel.pass => '✓ verified',
                          CheckLevel.warn => '⚠ check',
                          _ => '✗ not reliable',
                        }}',
                      ),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) async {
                          if (v == 'open') _openRoom(r);
                          if (v == 'join' &&
                              await showJoinDialog(context, p, r))
                            _save();
                          if (v == 'delete' &&
                              await confirmDeleteRoom(context, r))
                            _removeRoom(r);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'open',
                            child: Text('Open / edit'),
                          ),
                          if (p.rooms.length > 1)
                            const PopupMenuItem(
                              value: 'join',
                              child: Text('Join to home by door'),
                            ),
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text(
                              'Delete room',
                              style: TextStyle(color: Colors.red),
                            ),
                          ),
                        ],
                      ),
                      onTap: () => _openRoom(r),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Whole home: ${p.rooms.length} room(s), total area ${p.totalArea.toStringAsFixed(2)} m²',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: _busy
              ? const LinearProgressIndicator()
              : FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: _createCad,
                  icon: const Icon(Icons.architecture),
                  label: const Text(
                    'Create home CAD files (2D + 3D DXF + PDF)',
                  ),
                ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _scanRoom,
        icon: const Icon(Icons.camera_alt),
        label: const Text('Scan room'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }
}
