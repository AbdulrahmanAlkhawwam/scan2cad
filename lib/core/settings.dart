import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'dxf_writer.dart';

/// App-wide options, edited on the Settings screen and kept on the phone.
class AppSettings {
  /// The settings in use (defaults until [load] finishes).
  static AppSettings i = AppSettings();

  // Scanning
  bool autoDetect = true;

  /// Door/window detector: 0 fewer, 1 normal, 2 more boxes.
  int detectLevel = 1;
  bool autoFlash = true;
  bool cameraCorners = true;
  bool steadyCheck = true;

  /// Largest spread allowed between the readings of one point (cm).
  double steadyCm = 2.0;
  bool tips = true;

  // New rooms
  double defaultHeight = 2.8;
  double wallThickness = 0.2;

  // Export
  DxfUnits units = DxfUnits.millimeters;

  /// 'system' (phone language), 'en' or 'ar'.
  String language = 'system';

  double get detectThreshold => const [0.5, 0.35, 0.25][detectLevel];

  Map<String, dynamic> toJson() => {
    'autoDetect': autoDetect,
    'detectLevel': detectLevel,
    'autoFlash': autoFlash,
    'cameraCorners': cameraCorners,
    'steadyCheck': steadyCheck,
    'steadyCm': steadyCm,
    'tips': tips,
    'defaultHeight': defaultHeight,
    'wallThickness': wallThickness,
    'units': units.name,
    'language': language,
  };

  static AppSettings fromJson(Map<String, dynamic> j) {
    final d = AppSettings();
    T get<T>(String k, T def) => j[k] is T ? j[k] as T : def;
    double num_(String k, double def) =>
        j[k] is num ? (j[k] as num).toDouble() : def;
    return d
      ..autoDetect = get('autoDetect', d.autoDetect)
      ..detectLevel = get('detectLevel', d.detectLevel).clamp(0, 2)
      ..autoFlash = get('autoFlash', d.autoFlash)
      ..cameraCorners = get('cameraCorners', d.cameraCorners)
      ..steadyCheck = get('steadyCheck', d.steadyCheck)
      ..steadyCm = num_('steadyCm', d.steadyCm).clamp(1.0, 5.0)
      ..tips = get('tips', d.tips)
      ..defaultHeight = num_('defaultHeight', d.defaultHeight).clamp(1.8, 8.0)
      ..wallThickness = num_('wallThickness', d.wallThickness).clamp(0.05, 0.6)
      ..language = const ['system', 'en', 'ar'].contains(j['language'])
          ? j['language'] as String
          : d.language
      ..units = DxfUnits.values.firstWhere(
        (u) => u.name == j['units'],
        orElse: () => d.units,
      );
  }

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/settings.json');
  }

  static Future<void> load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        i = fromJson(
          jsonDecode(await f.readAsString()) as Map<String, dynamic>,
        );
      }
    } catch (_) {}
  }

  static Future<void> save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(i.toJson()));
    } catch (_) {}
  }
}
