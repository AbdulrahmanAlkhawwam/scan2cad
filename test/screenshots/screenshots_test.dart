// Renders README screenshots of the real app screens with a demo apartment,
// so no real home or user data appears.
//
//   python3 tool/screenshots/ar_scene.py build/screenshots
//   SHOTS_OUT=build/screenshots flutter test test/screenshots
//   python3 tool/screenshots/frame.py build/screenshots docs/images
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:room_scan_cad/core/dxf_writer.dart';
import 'package:room_scan_cad/core/home.dart';
import 'package:room_scan_cad/core/i18n.dart';
import 'package:room_scan_cad/core/report.dart';
import 'package:room_scan_cad/core/models.dart';
import 'package:room_scan_cad/core/storage.dart';
import 'package:room_scan_cad/core/stairs.dart';
import 'package:room_scan_cad/main.dart';
import 'package:room_scan_cad/ui/room_screen.dart';
import 'package:room_scan_cad/ui/scan_screen.dart';
import 'package:room_scan_cad/ui/settings_screen.dart';
import 'package:room_scan_cad/ui/theme.dart';

final _out = Platform.environment['SHOTS_OUT'];

CornerQuality _q(double d, [bool on = true, double y = 0]) =>
    CornerQuality(distance: d, inPolygon: on, y: y);

Room _living() => Room(
  name: 'Living room',
  rawPoints: const [Vec2(0, 0), Vec2(5.2, 0), Vec2(5.2, 4.1), Vec2(0, 4.1)],
  height: 2.74,
  heightMeasured: true,
  cornerQuality: [
    _q(1.6),
    _q(2.1, true, 0.004),
    _q(1.9, true, -0.003),
    _q(1.4, true, 0.002),
  ],
  tapeMeasures: {0: 5.2},
  remeasures: [Remeasure(const Vec2(0.01, 4.1), const Vec2(5.19, 4.1))],
  openings: [
    Opening(
      type: OpeningType.window,
      a: const Vec2(1.6, 4.1),
      b: const Vec2(3.4, 4.1),
      bottom: 0.9,
      top: 2.2,
    ),
    Opening(
      type: OpeningType.door,
      a: const Vec2(5.2, 0.6),
      b: const Vec2(5.2, 1.5),
      bottom: 0,
      top: 2.1,
      auto: true,
    ),
    Opening(
      type: OpeningType.door,
      a: const Vec2(2.6, 0),
      b: const Vec2(3.5, 0),
      bottom: 0,
      top: 2.1,
      auto: true,
    ),
    Opening(
      type: OpeningType.door,
      a: const Vec2(0, 1.2),
      b: const Vec2(0, 2.2),
      bottom: 0,
      top: 2.1,
    ),
  ],
  stairs: [
    Stair(
      name: 'Stair 1',
      left: const Vec2(1.35, 2.3),
      right: const Vec2(0.35, 2.3),
      firstHeight: 0.172,
      nosings: [for (var i = 1; i < 6; i++) Vec2(0.85, 2.3 + 0.28 * i)],
      heights: [for (var i = 2; i <= 6; i++) 0.172 * i],
    ),
  ],
);

Room _kitchen() => Room(
  name: 'Kitchen',
  rawPoints: const [Vec2(0, 0), Vec2(3.2, 0), Vec2(3.2, 3.0), Vec2(0, 3.0)],
  height: 2.74,
  heightMeasured: true,
  cornerQuality: [_q(1.5), _q(1.7), _q(1.8, true, 0.005), _q(1.6)],
  tapeMeasures: {0: 3.2},
  remeasures: [Remeasure(const Vec2(3.2, 0), const Vec2(3.2, 3.0))],
  openings: [
    Opening(
      type: OpeningType.door,
      a: const Vec2(0, 0.6),
      b: const Vec2(0, 1.5),
      bottom: 0,
      top: 2.1,
      auto: true,
    ),
    Opening(
      type: OpeningType.window,
      a: const Vec2(3.2, 1.0),
      b: const Vec2(3.2, 2.2),
      bottom: 1.0,
      top: 2.2,
      auto: true,
    ),
  ],
);

/// Bedroom with typical scanning mistakes, to show checks and fixes.
Room _bedroom() => Room(
  name: 'Bedroom',
  rawPoints: const [
    Vec2(0, 0),
    Vec2(3.8, 0),
    Vec2(3.84, 3.6),
    Vec2(3.79, 3.66),
    Vec2(1.9, 3.6),
    Vec2(0, 3.6),
  ],
  height: 2.8,
  cornerQuality: [
    _q(1.7),
    _q(2.2, true, 0.01),
    _q(3.8, false, 0.04),
    _q(3.9, false, 0.045),
    _q(2.0),
    _q(1.8),
  ],
  remeasures: [Remeasure(const Vec2(0, 3.6), const Vec2(0.0, 0.04))],
  openings: [
    Opening(
      type: OpeningType.door,
      a: const Vec2(2.6, 3.6),
      b: const Vec2(3.5, 3.6),
      bottom: 0,
      top: 2.1,
    ),
    Opening(
      type: OpeningType.window,
      a: const Vec2(0.9, 0),
      b: const Vec2(2.4, 0),
      bottom: 0.85,
      top: 2.15,
      auto: true,
    ),
  ],
);

/// The bedroom after its problems were fixed (for the CAD sample).
Room _bedroomFixed() => Room(
  name: 'Bedroom',
  rawPoints: const [Vec2(0, 0), Vec2(3.8, 0), Vec2(3.8, 3.6), Vec2(0, 3.6)],
  height: 2.74,
  heightMeasured: true,
  openings: _bedroom().openings,
);

Project _demo({bool fixed = false}) {
  final p = Project(
    name: 'Demo apartment',
    rooms: [_living(), _kitchen(), fixed ? _bedroomFixed() : _bedroom()],
  );
  final living = p.rooms[0], kitchen = p.rooms[1], bedroom = p.rooms[2];
  // Join through the right doors: living-room door 1 = kitchen, door 2 = bedroom.
  DoorMatch via(Room room, Opening livingDoor) => doorMatches(p, room)
      .where(
        (m) =>
            identical(m.a, living) &&
            (m.da.opening.a - living.mapRaw(livingDoor.a)).length < 1e-6,
      )
      .first;
  connectByDoor(via(kitchen, living.openings[1]));
  connectByDoor(via(bedroom, living.openings[2]));
  return p;
}

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT']!;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> f(String p) async =>
      ByteData.view(Uint8List.fromList(File(p).readAsBytesSync()).buffer);
  final roboto = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(f('$dir/Roboto-$w.ttf'));
  }
  await roboto.load();
  // Text painted without a font family uses the test font (boxes): map it to Roboto.
  final fallback = FontLoader('FlutterTest')
    ..addFont(f('$dir/Roboto-Regular.ttf'));
  await fallback.load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(f('$dir/MaterialIcons-Regular.otf'))).load();
  const dejavu = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf';
  if (File(dejavu).existsSync())
    await (FontLoader('DejaVu')..addFont(f(dejavu))).load();
}

final _theme = appTheme(
  fontFamily: 'Roboto',
  fontFamilyFallback: const ['DejaVu'],
);

Future<void> _shot(
  WidgetTester t,
  Widget w,
  String name, {
  Future<void> Function(WidgetTester)? act,
  List<ImageProvider> images = const [],
  String lang = 'en',
}) async {
  I18n.lang = lang;
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
  debugDisableShadows =
      false; // tests draw shadows as black outlines by default
  t.view.physicalSize = const Size(1080, 2340);
  t.view.devicePixelRatio = 2.625; // 411 x 891 dp, a common phone
  final key = GlobalKey();
  await t.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme,
        locale: Locale(lang),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: w,
      ),
    ),
  );
  for (final i in images) {
    await t.runAsync(() => precacheImage(i, key.currentContext!));
  }
  await t.pumpAndSettle();
  FocusManager.instance.primaryFocus?.unfocus();
  if (act != null) {
    await act(t);
    await t.pumpAndSettle();
  }
  await t.pump(const Duration(milliseconds: 300));
  final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final img = await t.runAsync(() => b.toImage(pixelRatio: 2.625));
  final data = await t.runAsync(
    () => img!.toByteData(format: ui.ImageByteFormat.png),
  );
  File('$_out/app_$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  debugDisableShadows = true; // restore before the test ends
}

void main() {
  if (_out == null) {
    test('screenshots (set SHOTS_OUT to render)', () {}, skip: true);
    return;
  }
  setUpAll(_loadFonts);

  test('demo CAD files', () async {
    final p = _demo(fixed: true); // the CAD sample shows the fixed bedroom
    File('$_out/demo_home_2D_plan.dxf')
        .writeAsStringSync(DxfExporter().plan2d(p));
    File('$_out/demo_home_3D_model.dxf')
        .writeAsStringSync(DxfExporter().model3d(p));
    File('$_out/demo_sizes.pdf').writeAsBytesSync(await buildReportPdf(p));
  });

  testWidgets('home plan', (t) async {
    await _shot(t, HomeScreen(demoProject: _demo()), 'home');
  });

  testWidgets('settings', (t) async {
    await _shot(t, const SettingsScreen(), 'settings');
  });

  testWidgets('home with an unfinished scan draft', (t) async {
    final p = _demo();
    final draft = ScanDraft([
      p.rooms.removeLast(),
    ], DateTime(2026, 12, 10, 10, 52));
    await _shot(t, HomeScreen(demoProject: p, demoDraft: draft), 'home_draft');
  });

  testWidgets('home plan in 3D', (t) async {
    await _shot(
      t,
      HomeScreen(demoProject: _demo()),
      'home3d',
      act: (t) async {
        await t.tap(find.text('3D'));
        await t.pumpAndSettle();
      },
    );
  });

  testWidgets('living room plan, view only', (t) async {
    final p = _demo();
    await _shot(t, RoomScreen(room: p.rooms[0], onChanged: () {}), 'plan_view');
  });

  testWidgets('living room 3D', (t) async {
    final p = _demo();
    await _shot(
      t,
      RoomScreen(room: p.rooms[0], onChanged: () {}, initialStep: 1),
      'view3d',
    );
  });

  testWidgets('bedroom edit mode with problems', (t) async {
    final p = _demo();
    await _shot(
      t,
      RoomScreen(room: p.rooms[2], onChanged: () {}),
      'plan_edit',
      act: (t) async {
        await t.tap(find.text('Edit'));
        await t.pump(const Duration(seconds: 3)); // let the snackbar go
      },
    );
  });

  // Arabic (right to left).
  testWidgets('home in Arabic', (t) async {
    await _shot(t, HomeScreen(demoProject: _demo()), 'home_ar', lang: 'ar');
  });
  testWidgets('settings in Arabic', (t) async {
    await _shot(t, const SettingsScreen(), 'settings_ar', lang: 'ar');
  });
  testWidgets('bedroom checks in Arabic', (t) async {
    final p = _demo();
    await _shot(
      t,
      RoomScreen(room: p.rooms[2], onChanged: () {}, initialStep: 2),
      'checks_ar',
      lang: 'ar',
    );
  });

  testWidgets('bedroom checks', (t) async {
    final p = _demo();
    await _shot(
      t,
      RoomScreen(room: p.rooms[2], onChanged: () {}, initialStep: 2),
      'checks',
    );
  });

  final scene = jsonDecode(
    File('$_out/scene.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  testWidgets('scan: floor with suggested corner', (t) async {
    const c = P3(2.2, 0, -4.2);
    final bg = MemoryImage(File('$_out/scan_floor.png').readAsBytesSync());
    await _shot(
      t,
      ScanScreen(
        roomName: 'Room 4',
        demo: ScanDemo(
          background: bg,
          step: ScanStep.floor,
          corners: const [P3(-2, 0, 0.8), P3(-2, 0, -4.2)],
          levels: const [0, 0],
          aim: const Aim(
            hit: true,
            p: c,
            plane: 'floor',
            inPolygon: true,
            distance: 2.4,
            tracking: 'TRACKING',
            brightness: 140,
            hints: [c],
          ),
          status: 'Corner B: wall 5.000 m. Green dots are suggested corners: press + to accept.',
        ),
      ),
      'scan_floor',
      images: [bg],
    );
  });

  testWidgets('scan: floor in Arabic', (t) async {
    const c = P3(2.2, 0, -4.2);
    final bg = MemoryImage(File('$_out/scan_floor.png').readAsBytesSync());
    await _shot(
      t,
      ScanScreen(
        roomName: 'Room 4',
        demo: ScanDemo(
          background: bg,
          step: ScanStep.floor,
          corners: const [P3(-2, 0, 0.8), P3(-2, 0, -4.2)],
          levels: const [0, 0],
          aim: const Aim(
            hit: true,
            p: c,
            plane: 'floor',
            inPolygon: true,
            distance: 2.4,
            tracking: 'TRACKING',
            brightness: 140,
            hints: [c],
          ),
          status: 'Corner B: wall 5.000 m. Green dots are suggested corners: press + to accept.',
        ),
      ),
      'scan_floor_ar',
      lang: 'ar',
      images: [bg],
    );
  });

  testWidgets('scan: window found automatically', (t) async {
    final bg = MemoryImage(File('$_out/scan_window.png').readAsBytesSync());
    final box = [
      for (final v in scene['window_box'] as List) (v as num).toDouble(),
    ];
    await _shot(
      t,
      ScanScreen(
        roomName: 'Room 4',
        demo: ScanDemo(
          background: bg,
          step: ScanStep.windows,
          closed: true,
          corners: const [
            P3(-2, 0, 0.8),
            P3(-2, 0, -4.2),
            P3(2.2, 0, -4.2),
            P3(2.2, 0, 0.8),
          ],
          levels: const [0, 0, 0, 1],
          aim: const Aim(
            hit: true,
            p: P3(0.7, 1.4, -4.2),
            plane: 'wall',
            inPolygon: true,
            distance: 2.6,
            tracking: 'TRACKING',
            brightness: 150,
          ),
          boxes: [
            {
              'label': 'window',
              'score': 0.91,
              'box': box,
              'corners': [
                [0.1, 0.9, -4.2],
                [1.3, 0.9, -4.2],
                [1.3, 2.2, -4.2],
                [0.1, 2.2, -4.2],
              ],
            },
          ],
          openings: [
            Opening(
              type: OpeningType.window,
              a: const Vec2(0.1, 4.2),
              b: const Vec2(1.3, 4.2),
              bottom: 0.9,
              top: 2.2,
              auto: true,
            ),
          ],
          status: 'Window found automatically: 1.20 × 1.30 m, sill 0.90 m. Undo removes it.',
        ),
      ),
      'scan_window',
      images: [bg],
    );
  });
}
