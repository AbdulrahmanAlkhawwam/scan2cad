# scan2cad — guide for Claude

Flutter app (Android first; iOS folder exists but is untested) that scans rooms
live with AR, draws 2D/3D plans, checks the sizes, joins rooms into one home and
exports DXF (AutoCAD R12) plus a sizes PDF. Repo: github.com/AbdulrahmanAlkhawwam/scan2cad.
Users are builders/engineers on a phone; keep the UI simple and every message short.

## Commands

```bash
flutter analyze lib test                      # must show no errors or warnings
flutter test                                  # unit tests (test/core_test.dart)
SHOTS_OUT=$PWD/build/screenshots flutter test test/screenshots   # README screenshots (demo data)
python3 tool/i18n_check.py                    # every tr() text has an Arabic entry
export JAVA_HOME=/snap/android-studio/256/jbr # on this machine
flutter build apk --release --split-per-abi --target-platform android-arm64
flutter build apk --release                   # universal APK
```

README images: `python3 -I tool/screenshots/ar_scene.py build/screenshots`, then the
screenshot tests, then `python3 -I tool/screenshots/frame.py build/screenshots docs/images`.
Corner-finder test (no phone): `tool/corner_test/run.sh <python-with-numpy>`.

## Code map

- `lib/main.dart` — app root (language/RTL, settings load), home screen: stat tiles,
  home plan card (2D/3D), room cards, scan-draft card, Scan room / Export CAD.
- `lib/ui/scan_screen.dart` — the live AR scan (largest file). Steps
  Floor → Walls (height, check wall) → Doors → Windows → Stairs; progress circle in the
  app bar (tap = save room, long-press = jump to step); floating bar (Flash, Undo, +,
  Auto, Help); one top message (note card or status pill); mini-map with 2D/3D switch;
  several rooms per scan; draft saved on app pause.
- `lib/ui/room_screen.dart` — one room: plan (view-only until Edit), 3D, checks with
  one-tap fixes, photos. `home_plan.dart` joins rooms; `room_3d_view.dart` draws a room
  or the whole home in 3D; `plan_painter.dart` draws plans; `settings_screen.dart`.
- `lib/core/` — pure Dart, no Flutter UI: `models.dart` (Room, Opening, CornerQuality…,
  JSON), `validation.dart` (Check list per room), `home.dart` (placing rooms), `geometry.dart`,
  `stairs.dart`, `dxf_writer.dart`, `report.dart` (PDF), `storage.dart` (project.json,
  scan_draft.json, export), `settings.dart` (settings.json), `i18n.dart`.
- `packages/ar_flutter_plugin_2/` — vendored AR plugin (ARCore + SceneView/Filament +
  ONNX Runtime). Our native code: `android/.../RoomGuides.kt` (aim ring, guides, corner
  hints, door/window detection, sends `onAim` ~10/s with hit, plane, hints, aim ray),
  `CornerFinder.kt` (camera-image corner finder, pure Kotlin), `DoorWindowDetector.kt`,
  `ArView.kt`. Dart side: `lib/managers/ar_session_manager.dart` (`setGuides`, …).
- `assets/models/door_window.onnx` — YOLOv8n Open Images, Door/Window only. AGPL-3.0.

## Rules that matter

- **Coordinates:** AR points are `P3(x, y-up, z)`; plan is `Vec2(x, -z)`. Raw room points
  stay in the AR frame of their scan, so rooms from one scan line up; `toHome()` applies
  `homeAngle` + `homeOffset`.
- **Points:** + averages several aim readings and refuses them if they spread more than
  the hold-still limit (Settings). The height is taken where the aim ray meets the walls
  built from the floor corners (no ARCore surface needed). Walls are drawn only once the
  height is measured.
- **Translations:** every user-visible text goes through `tr('English {0}', [args])`
  (no `$` interpolation inside the literal) and needs an entry in `lib/l10n/ar_*.dart`
  keyed by the exact English text. Run `tool/i18n_check.py`. Arabic is RTL. Data stays
  untranslated (room names, photo labels). CAD files and the PDF are always English
  (`I18n.english`). `Check.title` is the stable English id (accepted checks, PDF);
  show `Check.label` on screen.
- **Settings:** read from `AppSettings.i`; save with `AppSettings.save()`; new fields
  need defaults and safe parsing in `fromJson`.
- **Release build:** R8 shrinks the APK; ONNX Runtime needs the keep rules in
  `packages/ar_flutter_plugin_2/android/consumer-rules.pro`. Native dispose order in
  `ArView.kt` matters (scene destroyed last) — don't reorder.
- **README images** are demo data only (no real rooms or photos). Regenerate them with
  the pipeline above after UI changes.
- `work/` (gitignored) holds local tools: Python venv `work/yolo` (numpy, PIL,
  ultralytics), model weights, one-off patch scripts.

## Working style

- Test after changes (analyze, unit tests, screenshot tests); build and install on the
  connected phone (`adb -s <device>`), check `adb logcat -b crash`.
- On the phone, only tap when our app is in front (`dumpsys window | grep mCurrentFocus`);
  never interact with other apps or capture private screens.
- Commits: author `AbdulrahmanAlkhawwam <AbdulrahmanAlkhawwam@users.noreply.github.com>`,
  clear message of what changed and why. Release APKs go to `../release/`
  (`scan2cad-v1.0.0-arm64.apk`, `scan2cad-v1.0.0-universal.apk`); the owner uploads releases.
