<p align="center"><img src="docs/images/banner.png" alt="scan2cad" width="100%"></p>

# scan2cad

**Scan a home with your phone camera and get AutoCAD files.** scan2cad is a Flutter
app that measures rooms live in AR (ARCore / ARKit), lets you check and correct
every size, joins the rooms into one home, and exports:

- **2D floor plan DXF**: walls with thickness, doors with swing, windows, stairs,
  dimensions and room labels
- **3D model DXF**: walls with door/window holes, floor, ceiling and stairs (3DFACE)
- **Sizes PDF**: the measurement document, with a whole-home plan, each wall,
  areas, volumes, checks, openings and stairs

DXF opens in AutoCAD, BricsCAD, LibreCAD, DraftSight and most CAD apps. For DWG,
open the DXF in AutoCAD and use *Save As → DWG*.

## Download

**[⬇ Download the latest APK](../../releases/latest)** (Android 9+ with
[Google Play Services for AR](https://play.google.com/store/apps/details?id=com.google.ar.core)).
Allow "install unknown apps" for your browser or file manager, then open the APK.

## Screenshots

All images come from a demo apartment (no real home): `tool/screenshots/` renders
them from the real app screens.

| Home: one joined plan | Live AR scan: floor | Auto-detected window |
|:-:|:-:|:-:|
| <img src="docs/images/screen_home.png" width="250"> | <img src="docs/images/screen_scan_floor.png" width="250"> | <img src="docs/images/screen_scan_window.png" width="250"> |
| **Room plan (view only)** | **Edit mode with problems marked** | **Checks with one-tap fixes** |
| <img src="docs/images/screen_plan_view.png" width="250"> | <img src="docs/images/screen_plan_edit.png" width="250"> | <img src="docs/images/screen_checks.png" width="250"> |
| **Whole home in 3D (2D / 3D switch)** | **Unfinished scan kept as a draft** | **Settings in one place** |
| <img src="docs/images/screen_home3d.png" width="250"> | <img src="docs/images/screen_home_draft.png" width="250"> | <img src="docs/images/screen_settings.png" width="250"> |
| **3D room with stairs** | | |
| <img src="docs/images/screen_view3d.png" width="250"> | | |

**Arabic (right to left)**: the whole app also comes in Arabic.

| الرئيسية | المسح | الفحوصات | الإعدادات |
|:-:|:-:|:-:|:-:|
| <img src="docs/images/screen_home_ar.png" width="190"> | <img src="docs/images/screen_scan_floor_ar.png" width="190"> | <img src="docs/images/screen_checks_ar.png" width="190"> | <img src="docs/images/screen_settings_ar.png" width="190"> |

### What you get

| 2D floor plan DXF (one home, shared doors drawn once) |
|:-:|
| <img src="docs/images/cad_plan.png" width="760"> |

| 3D model DXF | Sizes PDF |
|:-:|:-:|
| <img src="docs/images/cad_3d.png" width="470"> | <img src="docs/images/pdf_report.png" width="280"> |

## Features

- **Guided scan**: Floor → Walls → Doors → Windows → Stairs, with lines,
  expected wall surfaces and live distances drawn on the camera
- **Several rooms in one scan**: tap the ✓ progress circle → *Scan next room* and walk through
  the door; all rooms of the scan are placed together and the total area is added up
- **Notes at the right moment**: each step shows a short note when it starts
  (e.g. after the floor, how to measure the wall height); the ? button shows them all
- **Suggested corners** (green dot, you confirm with +): where two detected walls meet, and from the camera picture itself: straight edges near the aim ring are traced and the point where the wall edge meets the floor lines is offered, even on plain walls. Rug and tile corners are skipped (there is floor above them, not wall)
- **Draft when the phone is closed**: locking the phone or leaving the app during a scan saves its rooms; if Android closes the app, the home screen offers *Add to project* or *Discard*
- **Each point measured several times**: pressing + takes 6 readings (about 0.6 s) and uses their average; if they spread more than 2 cm the point is not added ("hold still"), and the spread is shown in the room's capture check
- **Height without a ceiling surface**: aim at the top of any wall; the height is taken where the aim meets the walls built from your floor corners
- **Settings in one place** (gear on the home screen): door/window detection and sensitivity, camera corner suggestions, hold-still check and its limit, flash in the dark, step notes, default ceiling height and wall thickness, DXF units
- **English and Arabic**: the app follows the phone's language, or pick one under
  Settings → Language; Arabic is laid out right to left. CAD files and the PDF stay in English
- **Whole home in 3D**: a 2D / 3D switch on the home plan shows every room in place
  (drag to rotate, pinch to zoom); the scan's mini-map has the same switch
- **Earlier rooms stay visible** in the camera (green outlines) while you scan the next room
- **Object in the way**: on the floor step, if the ring lands on furniture or a wall, a red
  warning asks to clear the corner or aim at the floor beside it, and the point is not added
- **No duplicate points**: measuring the same corner twice is ignored
- **Point quality colours**: green good, orange weak, red poor
- **Automatic doors and windows** with an on-device detector (optional)
- **Stairs**: risers, treads, width, slope, comfort rules (2R + T)
- **Auto flash** in dark rooms (can be turned off in Settings), plus tips for motion and texture
- **Checks** on every room, each showing where the problem is on the plan,
  how to fix it, and one-tap fixes (or *Accept as is*)
- **Safe editing**: plans are view-only until you tap **Edit**; drag corners,
  type wall lengths, delete corners, clean up extra corners, undo everything
- **One home**: rooms are joined through a shared door, then exported as one drawing
- Photos of every measured point, visible only in the edit screens

## How scanning works

The phone's AR engine (ARCore on Android, ARKit on iPhone) tracks the floor and
walls in real-world metres. Aim the **centre ring** at a point and press **+**
(or tap the point). In the camera you see the corner dots, the measured lines,
a line following the ring with the live distance, and **translucent wall
surfaces** (the expected walls). If those surfaces don't sit on the real walls,
a corner is wrong: Undo, or move it.

**Point colours** (camera, mini-map, plan): **green** = good (on a detected
surface, close), **orange** = weak (far or off a surface), **red** = poor. The
ring and the **+** button take the colour of the point you are about to add.

The scan is guided, in this order. The **progress circle** at the top shows how far
you are (tap it when it turns into a ✓ to save the room; long-press it to jump to a
step); **Next** is at the bottom, above the floating bar (Flash, Undo, **+**, Auto, Help).

Every **+** takes several readings (about 0.6 s, the button shows the progress) and
uses their average. If the readings move more than 2 cm the point is refused with
"hold still": lean on a wall or door frame and press + again. The limit is in Settings.

1. **Floor**: move objects away from the corners first, then measure each floor
   corner, in order. **Green dots are suggested corners**, found where two
   detected walls meet and in the camera picture itself; when the ring is near
   one it snaps to it, but nothing is added until you press **+**. Measuring the same
   spot again is ignored (no duplicate points). To fix a corner, tap it on the
   mini-map and aim at its right place.
2. **Walls**: ceiling height: aim at the top of any wall, just under the ceiling,
   and press **+** once. The floor is already known, and the point is taken where
   the aim meets the walls built from your corners, so no ceiling surface is
   needed. The walls appear once the height is known. Optionally **Check wall**
   (measure a wall again; compared right away).
3. **Doors**: found automatically (see below), or marked by hand: bottom
   corner, then the opposite top corner.
4. **Windows**: same as doors.
5. **Stairs** (optional): left and right ends of the first step's front edge,
   then the front edge of every next step. **Finish stair** saves it; you can
   measure several.

Low light: the app detects darkness and turns the **flash** on by itself, and
shows tips (too dark, moving too fast, no texture).

Every point also saves a **camera photo**. Photos are shown only in the room's
edit screen (tap a corner), never in the CAD files.

### Automatic doors and windows

An on-device detector (YOLOv8n trained on Open Images, classes *Door* and
*Window*, run with ONNX Runtime) looks at the camera picture. Each box is
projected onto the wall in AR to get its real width, height and sill height.
A door/window is added only after it is seen the same way 3 times and lies on
one of the room's walls; it is added in its own step (doors in Doors, windows
in Windows). The ✨ button turns it off. `tool/export_door_window_model.py`
builds the model, `tool/check_door_window_model.py` tests it on photos.

**Licence note:** the Ultralytics YOLOv8 weights are **AGPL-3.0**. Shipping the
app to others means publishing its source under AGPL-3.0, or buying an
Ultralytics enterprise licence, or swapping in a differently licensed model.

## Room steps

After each scan the room opens step by step:
**1 · 2D plan** → **2 · 3D** (drag to rotate, pinch to zoom) → **3 · Checks** → **4 · Photos**.

Editing on the 2D plan (every edit can be undone with ↶ at the top):
- **drag a corner** to move it (1 cm grid),
- **tap a wall** in the list to type its exact length (square rooms stay square),
- **long-press a corner** to delete it,
- tap a corner to see its photo.

**Checks** run on every room: outline, capture quality, corner angles,
diagonals, floor-level drift, re-measured walls, tape/laser comparison
(a tape length calibrates the whole room), ceiling height, and for stairs:
riser evenness, riser 15–19 cm, tread ≥ 25 cm, 2R+T 60–65 cm, width ≥ 0.90 m.

Problems are shown, not hidden: the plan gets a banner and marks the bad
corners/walls in red/orange. Each problem in **Checks** says how to fix it and
has one-tap fixes (enter tape length, enter height, turn off squaring, delete
the extra corner, drag corners, remove a bad second measurement, delete a
stair), **Show on plan**, and **Accept as is** (reviewed by the engineer; shown
as accepted in the app and the PDF).

## One home

Rooms are scanned one at a time, so each has its own coordinates. The **Home
plan** on the main screen puts them together:
- after scanning a room, the app suggests the matching door of another room;
  **Join** places both rooms on the two sides of that wall (doors face each
  other, one wall thickness apart),
- or select a room on the home plan: **Join by door**, **Rotate 90°**, or drag it.

Rooms can be deleted (room menu ⋮, swipe left, or 🗑 in the room screen), with
a confirmation and Undo.

## Output files

**Create home CAD files** saves to `Download/RoomScanCAD/<project>/` on the phone:

| File | Content |
|---|---|
| `<project>_home_2D_plan.dxf` | whole home, layers WALLS, OPENINGS, DIMENSIONS, TEXT, STAIRS |
| `<project>_home_3D_model.dxf` | whole home in 3D, layers 3D_WALLS, 3D_FLOOR, 3D_CEILING, 3D_STAIRS |
| `<project>_<room>_2D.dxf`, `<project>_<room>_3D.dxf` | each room on its own |
| `<project>_sizes.pdf` | measurement report |

Units: millimetres (default) or metres (ruler icon on the home screen).
Sample files are in [`samples/`](samples).

## Accuracy

Phone AR typically measures within about **1–3 cm per metre**. For certified sizes,
enter one or two tape/laser lengths in **Checks**: the whole room is scaled to
match, and the remaining difference is reported.

## Build from source

Requirements: Flutter 3.x, Android SDK, and a real phone (AR does not run on
emulators).

```bash
flutter pub get
flutter run                       # phone connected by USB
flutter build apk --release       # APK in build/app/outputs/flutter-apk/
```

iOS (15+): run `cd ios && pod install`, open `ios/Runner.xcworkspace` in Xcode,
set your signing team and run. The AR guides and door detection are Android-only
for now; on iPhone the scan works without them.

### Door / window model

`assets/models/door_window.onnx` is YOLOv8n trained on Open Images V7,
cut down to the *Door* and *Window* outputs (14.2 MB; the source `.pt` is 7.2 MB).
It runs on the phone with ONNX Runtime. To rebuild it:

```bash
pip install ultralytics onnx onnxslim onnxruntime
python tool/export_door_window_model.py work/ assets/models/door_window.onnx
python tool/check_door_window_model.py assets/models/door_window.onnx out/ photo1.jpg
```

### README images

The screenshots, CAD previews and banner are generated from a demo apartment:

```bash
python tool/screenshots/ar_scene.py build/screenshots          # synthetic camera views
SHOTS_OUT=$PWD/build/screenshots flutter test test/screenshots  # real app screens + demo DXF/PDF
python tool/screenshots/frame.py build/screenshots docs/images  # phone frames, CAD previews, banner
```

## Code map

| File | What it does |
|---|---|
| `lib/ui/scan_screen.dart` | Guided AR scan: floor, walls, doors, windows, stairs |
| `lib/ui/room_screen.dart` | Plan editing, sizes, checks with fixes, photos |
| `lib/ui/home_plan.dart` | Whole-home plan: select, drag, rotate, join by door |
| `lib/main.dart` | Home plan + rooms list, delete, export button |
| `lib/core/home.dart` | Room placement in the home, door matching and joining |
| `lib/core/stairs.dart` | Stair model and step sizes |
| `lib/core/opening_tracker.dart` | Confirms auto-detected doors/windows over several sightings |
| `lib/core/geometry.dart` | Square-corner snapping, wall offset, triangulation, openings |
| `lib/core/dxf_writer.dart` | 2D and 3D DXF (AutoCAD R12 ASCII) |
| `lib/core/report.dart` | PDF sizes report |
| `lib/core/validation.dart` | Checks, with problem location and fixes |
| `lib/ui/room_3d_view.dart` | In-app 3D room view |
| `packages/ar_flutter_plugin_2` | AR plugin (MIT), extended: `RoomGuides.kt` (lines, surfaces, coloured points, aim ring, corner hints, flash, detection), `DoorWindowDetector.kt` |
| `test/core_test.dart` | Unit tests; `DXF_OUT=samples flutter test` writes sample files |

`samples/` has example output (`sample_plan.dxf`, `sample_3d.dxf`, `sample_sizes.pdf`).
| `docs/images/` | README images |
| `lib/core/i18n.dart`, `lib/l10n/` | Translations: `tr('English text', [args])` and the Arabic tables |

### Translations

Texts are written in English in the code as `tr('Corner {0} set', [letter])`; the
Arabic tables in `lib/l10n/ar_*.dart` use the English text as the key. After changing
texts, run `python3 tool/i18n_check.py`: it lists any text without a translation.
To add a language, add its table next to the Arabic one, list it in
`I18n.supported` and in the Language setting.

## Licence

The bundled door/window model comes from Ultralytics YOLOv8, which is licensed
under **AGPL-3.0**. Distributing the app with that model means its source must
be available under AGPL-3.0 (or use an Ultralytics enterprise licence, or replace
the model). The vendored AR plugin `packages/ar_flutter_plugin_2` is MIT.
