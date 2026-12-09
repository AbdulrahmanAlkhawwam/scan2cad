import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'home.dart';
import 'models.dart';
import 'validation.dart';

/// Builds the "sizes document" of the project: a page per room with the
/// plan sketch, every wall length, openings, areas and volume.
Future<Uint8List> buildReportPdf(Project project) async {
  final doc = pw.Document(title: project.name);
  final date = DateTime.now().toIso8601String().substring(0, 10);
  String m(double v) => v.toStringAsFixed(2);

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (ctx) => [
        pw.Header(level: 0, text: project.name),
        pw.Text(
          'Measurement report  -  $date  -  ${project.rooms.length} room(s)',
        ),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: [
            'Room',
            'Area m2',
            'Perimeter m',
            'Height m',
            'Volume m3',
            'Net wall m2',
            'Checks',
          ],
          data: [
            for (final r in project.rooms)
              [
                r.name,
                m(r.area),
                m(r.perimeter),
                m(r.height),
                m(r.volume),
                m(r.netWallArea),
                overallLevel(validateRoom(r)).name.toUpperCase(),
              ],
            ['TOTAL', m(project.totalArea), '', '', '', '', ''],
          ],
        ),
        pw.SizedBox(height: 6),
        pw.Text(
          'Measured with phone AR (ARCore / ARKit). Typical accuracy is about 1-3 cm per metre; '
          'check critical dimensions with a tape or laser meter.',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
        if (project.rooms.length > 1) ...[
          pw.SizedBox(height: 10),
          pw.Text(
            'Whole home plan',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13),
          ),
          pw.SizedBox(height: 4),
          _homeWidget(project),
        ],
        for (final r in project.rooms) ..._roomSection(r, m),
      ],
    ),
  );
  return doc.save();
}

List<pw.Widget> _roomSection(Room r, String Function(double) m) {
  final pts = r.points;
  final lengths = r.wallLengths;
  final ops = r.placedOpenings;
  return [
    pw.NewPage(),
    pw.Header(level: 1, text: r.name),
    pw.Container(
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey400),
      ),
      child: _planWidget(pts),
    ),
    pw.SizedBox(height: 10),
    pw.Text(
      'Area ${m(r.area)} m2   Perimeter ${m(r.perimeter)} m   '
      'Height ${m(r.height)} m   Volume ${m(r.volume)} m3   '
      'Wall thickness ${m(r.wallThickness)} m',
    ),
    pw.SizedBox(height: 8),
    pw.TableHelper.fromTextArray(
      headers: ['Wall', 'From', 'To', 'Length m', 'Wall area m2'],
      data: [
        for (var i = 0; i < pts.length; i++)
          [
            'W${i + 1}',
            _label(i),
            _label((i + 1) % pts.length),
            m(lengths[i]),
            m(lengths[i] * r.height),
          ],
      ],
    ),
    pw.SizedBox(height: 8),
    pw.Text('Validation', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
    pw.TableHelper.fromTextArray(
      headers: ['Check', 'Result', 'Details'],
      columnWidths: {
        0: const pw.FixedColumnWidth(90),
        1: const pw.FixedColumnWidth(40),
      },
      cellStyle: const pw.TextStyle(fontSize: 8),
      data: [
        for (final c in validateRoom(r))
          [
            c.title,
            (c.accepted ? 'ACCEPTED' : c.level.name.toUpperCase()),
            c.detail.replaceAll('°', ' deg'),
          ],
      ],
    ),
    for (var si = 0; si < r.stairGeometries.length; si++) ...[
      pw.SizedBox(height: 8),
      pw.Text(
        '${r.stairs[si].name}: ${r.stairGeometries[si].count} steps, '
        'width ${m(r.stairGeometries[si].width)} m, rise ${m(r.stairGeometries[si].totalRise)} m, '
        'run ${m(r.stairGeometries[si].totalRun)} m, slope ${r.stairGeometries[si].angleDeg.toStringAsFixed(1)} deg',
        style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
      ),
      pw.TableHelper.fromTextArray(
        headers: ['Step', 'Riser cm', 'Tread cm', 'Height above floor m'],
        cellStyle: const pw.TextStyle(fontSize: 8),
        data: [
          for (var i = 0; i < r.stairGeometries[si].count; i++)
            [
              '${i + 1}',
              (r.stairGeometries[si].risers[i] * 100).toStringAsFixed(1),
              (r.stairGeometries[si].treads[i] * 100).toStringAsFixed(1) +
                  (i == r.stairGeometries[si].count - 1 ? ' (est.)' : ''),
              m(r.stairGeometries[si].heights[i]),
            ],
        ],
      ),
    ],
    if (ops.isNotEmpty) ...[
      pw.SizedBox(height: 8),
      pw.TableHelper.fromTextArray(
        headers: [
          'Opening',
          'Wall',
          'From start m',
          'Width m',
          'Sill m',
          'Height m',
        ],
        data: [
          for (final o in ops)
            [
              o.opening.type.name,
              'W${o.wall + 1}',
              m(o.start),
              m(o.end - o.start),
              m(o.bottom),
              m(o.top - o.bottom),
            ],
        ],
      ),
    ],
  ];
}

String _label(int i) =>
    String.fromCharCode(65 + i % 26) + (i >= 26 ? '${i ~/ 26}' : '');

const _planW = 531.0, _planH = 280.0;

/// All rooms where they sit in the home, with names and areas.
pw.Widget _homeWidget(Project project) {
  autoPlace(project);
  final rooms = project.rooms.where((r) => r.rawPoints.length >= 3).toList();
  final (lo, hi) = homeBounds(project);
  const pad = 20.0, h = 320.0;
  final s = math.min(
    (_planW - 2 * pad) / math.max(hi.x - lo.x, 0.01),
    (h - 2 * pad) / math.max(hi.y - lo.y, 0.01),
  );
  final ox = (_planW - (hi.x - lo.x) * s) / 2, oy = (h - (hi.y - lo.y) * s) / 2;
  PdfPoint tr(Vec2 p) => PdfPoint(ox + (p.x - lo.x) * s, oy + (p.y - lo.y) * s);
  return pw.SizedBox(
    width: _planW,
    height: h,
    child: pw.Stack(
      children: [
        pw.CustomPaint(
          size: const PdfPoint(_planW, h),
          painter: (c, size) {
            for (final r in rooms) {
              final pts = [for (final v in r.homePoints) tr(v)];
              c.setStrokeColor(PdfColors.black);
              c.setLineWidth(1.6);
              c.moveTo(pts.first.x, pts.first.y);
              for (final q in pts.skip(1)) {
                c.lineTo(q.x, q.y);
              }
              c.closePath();
              c.strokePath();
              final fp = r.points;
              for (final o in r.placedOpenings) {
                final a = fp[o.wall], b = fp[(o.wall + 1) % fp.length];
                final u = (b - a).unit;
                final p0 = tr(r.toHome(a + u * o.start)),
                    p1 = tr(r.toHome(a + u * o.end));
                c.setStrokeColor(
                  o.opening.type == OpeningType.door
                      ? PdfColors.brown
                      : PdfColors.blue,
                );
                c.setLineWidth(3);
                c.moveTo(p0.x, p0.y);
                c.lineTo(p1.x, p1.y);
                c.strokePath();
              }
            }
          },
        ),
        for (final r in rooms)
          pw.Positioned(
            left: tr(_centre(r.homePoints)).x - 40,
            top: h - tr(_centre(r.homePoints)).y - 10,
            child: pw.SizedBox(
              width: 80,
              child: pw.Text(
                '${r.name}\n${r.area.toStringAsFixed(2)} m2',
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 7),
              ),
            ),
          ),
      ],
    ),
  );
}

Vec2 _centre(List<Vec2> p) => Vec2(
  p.map((v) => v.x).reduce((a, b) => a + b) / p.length,
  p.map((v) => v.y).reduce((a, b) => a + b) / p.length,
);

/// Plan sketch: lines drawn with CustomPaint, labels placed as widgets.
pw.Widget _planWidget(List<Vec2> pts) {
  if (pts.length < 3) return pw.SizedBox(height: _planH);
  final minX = pts.map((p) => p.x).reduce(math.min),
      maxX = pts.map((p) => p.x).reduce(math.max);
  final minY = pts.map((p) => p.y).reduce(math.min),
      maxY = pts.map((p) => p.y).reduce(math.max);
  const pad = 36.0;
  final s = math.min(
    (_planW - 2 * pad) / math.max(maxX - minX, 0.01),
    (_planH - 2 * pad) / math.max(maxY - minY, 0.01),
  );
  final ox = (_planW - (maxX - minX) * s) / 2,
      oy = (_planH - (maxY - minY) * s) / 2;
  // PDF origin is bottom-left (y up) for painting, top-left for Positioned.
  PdfPoint tr(Vec2 p) => PdfPoint(ox + (p.x - minX) * s, oy + (p.y - minY) * s);

  final labels = <pw.Widget>[];
  for (var i = 0; i < pts.length; i++) {
    final a = pts[i], b = pts[(i + 1) % pts.length];
    final mid = tr((a + b) * 0.5);
    final out = (b - a).unit.rightNormal;
    labels.add(
      pw.Positioned(
        left: out.x > 0.5
            ? mid.x + 6
            : (out.x < -0.5 ? mid.x - 50 : mid.x - 22),
        top: _planH - (mid.y + out.y * 14) - 5,
        child: pw.Text(
          'W${i + 1} ${(b - a).length.toStringAsFixed(2)}',
          style: const pw.TextStyle(fontSize: 7, color: PdfColors.blue800),
        ),
      ),
    );
    final pc = tr(a);
    labels.add(
      pw.Positioned(
        left: pc.x + 2,
        top: _planH - pc.y + 2,
        child: pw.Text(
          _label(i),
          style: const pw.TextStyle(fontSize: 7, color: PdfColors.red800),
        ),
      ),
    );
  }

  return pw.SizedBox(
    width: _planW,
    height: _planH,
    child: pw.Stack(
      children: [
        pw.CustomPaint(
          size: const PdfPoint(_planW, _planH),
          painter: (c, size) {
            c.setStrokeColor(PdfColors.black);
            c.setLineWidth(2);
            final p0 = tr(pts.first);
            c.moveTo(p0.x, p0.y);
            for (final p in pts.skip(1)) {
              final q = tr(p);
              c.lineTo(q.x, q.y);
            }
            c.closePath();
            c.strokePath();
          },
        ),
        ...labels,
      ],
    ),
  );
}
