import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'dxf_writer.dart';
import 'i18n.dart';
import 'models.dart';
import 'report.dart';

class ProjectStore {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/project.json');
  }

  static Future<Project> load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        return Project.fromJson(
          jsonDecode(await f.readAsString()) as Map<String, dynamic>,
        );
      }
    } catch (_) {}
    return Project(name: 'My project');
  }

  static Future<void> save(Project p) async {
    final f = await _file();
    await f.writeAsString(jsonEncode(p.toJson()));
  }
}

/// Rooms of a scan that was interrupted (phone locked, app sent to the
/// background and then closed by Android). Kept until added or discarded.
class ScanDraft {
  final List<Room> rooms;
  final DateTime savedAt;
  ScanDraft(this.rooms, this.savedAt);

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/scan_draft.json');
  }

  static Future<void> save(List<Room> rooms) async {
    final keep = [
      for (final r in rooms)
        if (r.rawPoints.length >= 3) r,
    ];
    if (keep.isEmpty) return clear();
    final f = await _file();
    await f.writeAsString(
      jsonEncode({
        'savedAt': DateTime.now().toIso8601String(),
        'rooms': [for (final r in keep) r.toJson()],
      }),
    );
  }

  static Future<ScanDraft?> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final rooms = [
        for (final r in j['rooms'] as List)
          Room.fromJson(r as Map<String, dynamic>),
      ];
      if (rooms.isEmpty) return null;
      return ScanDraft(rooms, DateTime.parse(j['savedAt'] as String));
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

class ExportResult {
  final List<File> files;
  final String?
  savedFolder; // visible folder on the phone, null if not saved there
  final String? error;
  ExportResult(this.files, this.savedFolder, this.error);
}

class Exporter {
  static const _channel = MethodChannel('roomscan/files');
  static String _safe(String s) =>
      s.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');

  /// Creates all CAD files of the project:
  ///  - `project_2D_plan.dxf` and `project_3D_model.dxf` with every room,
  ///  - `project_room_2D.dxf` / `_3D.dxf` for each room on its own,
  ///  - `project_sizes.pdf` (the measurements document).
  /// They are written to the phone's `Download/RoomScanCAD/project` folder
  /// (Android) and kept in the app folder for sharing.
  static Future<ExportResult> createAll(Project p, DxfUnits units) =>
      I18n.english(() => _createAll(p, units));

  static Future<ExportResult> _createAll(Project p, DxfUnits units) async {
    final base = _safe(p.name);
    final dxf = DxfExporter(units: units);
    final outputs = <String, (List<int>, String)>{
      '${base}_home_2D_plan.dxf': (
        utf8.encode(dxf.plan2d(p)),
        'application/dxf',
      ),
      '${base}_home_3D_model.dxf': (
        utf8.encode(dxf.model3d(p)),
        'application/dxf',
      ),
      for (final r in p.rooms) ...{
        '${base}_${_safe(r.name)}_2D.dxf': (
          utf8.encode(
            dxf.plan2d(Project(name: p.name, rooms: [r]), home: false),
          ),
          'application/dxf',
        ),
        '${base}_${_safe(r.name)}_3D.dxf': (
          utf8.encode(
            dxf.model3d(Project(name: p.name, rooms: [r]), home: false),
          ),
          'application/dxf',
        ),
      },
      '${base}_sizes.pdf': (await buildReportPdf(p), 'application/pdf'),
    };

    final dir = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/export/$base',
    );
    await dir.create(recursive: true);
    final files = <File>[];
    String? saved;
    String? error;
    for (final e in outputs.entries) {
      final f = File('${dir.path}/${e.key}');
      await f.writeAsBytes(e.value.$1);
      files.add(f);
      if (Platform.isAndroid) {
        try {
          await _channel.invokeMethod<String>('saveToDownloads', {
            'folder': 'RoomScanCAD/$base',
            'name': e.key,
            'mime': e.value.$2,
            'bytes': Uint8List.fromList(e.value.$1),
          });
          saved = 'Download/RoomScanCAD/$base';
        } catch (err) {
          error = '$err';
        }
      }
    }
    return ExportResult(files, saved, error);
  }

  static Future<void> share(Project p, List<File> files) =>
      SharePlus.instance.share(
        ShareParams(
          files: [for (final f in files) XFile(f.path)],
          subject: p.name,
        ),
      );
}
