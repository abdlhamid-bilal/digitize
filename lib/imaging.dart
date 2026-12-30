import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:opencv_dart/opencv.dart' as cv;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'l10n.dart';
import 'models.dart';

/// Rotates a photo by EXIF, limits its size and otherwise writes it unchanged to [out].
Future<void> processPhoto(String input, String out) => Isolate.run(() {
  final img = cv.imdecode(File(input).readAsBytesSync(), cv.IMREAD_COLOR);
  if (img.isEmpty) throw AppError(tr('This image cannot be read.'));
  File(out).writeAsBytesSync(_jpg(_limit(img, 2400), 88));
});

/// Page corners in pixels as given by the AI, starting top left. `null` = do not crop.
List<Point<double>>? pageCorners(cv.Mat img, PageFix fix) {
  if (fix.corners.length != 8) return null;
  final q = _order([
    for (var i = 0; i < 8; i += 2) Point(fix.corners[i] / 1000 * img.cols, fix.corners[i + 1] / 1000 * img.rows),
  ]);
  var area = 0.0;
  for (var i = 0; i < 4; i++) {
    area += (q[i].x * q[(i + 1) % 4].y - q[(i + 1) % 4].x * q[i].y) / 2;
  }
  if (area < img.cols * img.rows * .05 || !_rectangular(q)) return null;
  return q;
}

cv.Mat _fix(cv.Mat img, PageFix fix) {
  final q = pageCorners(img, fix);
  var m = q == null ? img : _warp(img, q);
  if (fix.brighten) m = _enhance(m);
  final code = switch (fix.rotation) {
    90 => cv.ROTATE_90_CLOCKWISE,
    180 => cv.ROTATE_180,
    270 => cv.ROTATE_90_COUNTERCLOCKWISE,
    _ => null,
  };
  return code == null ? m : cv.rotate(m, code);
}

/// Downscaled versions for the AI.
Future<List<Uint8List>> aiImages(List<String> files, {int size = 1568}) => Isolate.run(
  () => [for (final f in files) _jpg(_limit(cv.imdecode(File(f).readAsBytesSync(), cv.IMREAD_COLOR), size), 78)],
);

Future<({List<Uint8List> images, int total})> pdfImages(String file, int maxPages) async {
  final PdfDocument doc;
  try {
    doc = await PdfDocument.openFile(file);
  } catch (_) {
    throw AppError(tr('This PDF cannot be opened. It may be password-protected.'));
  }
  try {
    final images = <Uint8List>[];
    for (final page in doc.pages.take(maxPages)) {
      final scale = 1568 / max(page.width, page.height);
      final w = max(1, (page.width * scale).round()), h = max(1, (page.height * scale).round());
      final img = await page.render(
        width: w,
        height: h,
        fullWidth: w.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: 0xffffffff,
      );
      if (img == null) throw AppError(tr('One page of the PDF is unreadable.'));
      final (iw, ih, px) = (img.width, img.height, Uint8List.fromList(img.pixels));
      img.dispose();
      images.add(
        await Isolate.run(
          () => _jpg(cv.cvtColor(cv.Mat.fromList(ih, iw, cv.MatType.CV_8UC4, px), cv.COLOR_BGRA2BGR), 78),
        ),
      );
    }
    return (images: images, total: doc.pages.length);
  } finally {
    await doc.dispose();
  }
}

/// Builds a PDF from the pages and cleans them up according to [fixes].
Future<void> buildPdf(List<String> pages, List<PageFix> fixes, String out) => Isolate.run(() async {
  final doc = pw.Document();
  for (final (i, f) in pages.indexed) {
    var bytes = File(f).readAsBytesSync();
    final fix = i < fixes.length ? fixes[i] : const PageFix();
    if (fix.rotation != 0 || fix.brighten || fix.corners.isNotEmpty) {
      bytes = _jpg(_fix(cv.imdecode(bytes, cv.IMREAD_COLOR), fix), 85);
    }
    final image = pw.MemoryImage(bytes);
    final w = image.width!.toDouble(), h = image.height!.toDouble();
    final a4 = w <= h ? PdfPageFormat.a4 : PdfPageFormat.a4.landscape;
    final ratio = (w / h) / (a4.width / a4.height);
    // Almost A4: exactly A4. Otherwise (e.g. a receipt) the page takes the shape of the image.
    final format = ratio > .92 && ratio < 1.08
        ? a4
        : PdfPageFormat(w * a4.height / max(w, h), h * a4.height / max(w, h));
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.SizedBox.expand(child: pw.Image(image, fit: pw.BoxFit.fill)),
      ),
    );
  }
  File(out).writeAsBytesSync(await doc.save());
});

Uint8List _jpg(cv.Mat m, int quality) =>
    cv.imencode('.jpg', m, params: cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, quality])).$2;

cv.Mat _limit(cv.Mat m, int longSide) {
  final f = longSide / max(m.cols, m.rows);
  if (f >= 1) return m;
  return cv.resize(m, ((m.cols * f).round(), (m.rows * f).round()), interpolation: cv.INTER_AREA);
}

List<Point<double>> _order(List<Point<double>> pts) {
  final cx = pts.map((p) => p.x).reduce((a, b) => a + b) / 4;
  final cy = pts.map((p) => p.y).reduce((a, b) => a + b) / 4;
  pts.sort((a, b) => atan2(a.y - cy, a.x - cx).compareTo(atan2(b.y - cy, b.x - cx)));
  var first = 0;
  for (var i = 1; i < 4; i++) {
    if (pts[i].x + pts[i].y < pts[first].x + pts[first].y) first = i;
  }
  return [for (var i = 0; i < 4; i++) pts[(first + i) % 4]];
}

/// Corners roughly rectangular (perspective distortion allowed)?
bool _rectangular(List<Point<double>> q) {
  for (var i = 0; i < 4; i++) {
    final a = q[(i + 3) % 4] - q[i], b = q[(i + 1) % 4] - q[i];
    final cos = (a.x * b.x + a.y * b.y) / (a.magnitude * b.magnitude);
    if (cos.abs() > .42) return false;
  }
  return true;
}

cv.Mat _warp(cv.Mat img, List<Point<double>> q) {
  var w = max(q[0].distanceTo(q[1]), q[3].distanceTo(q[2]));
  var h = max(q[0].distanceTo(q[3]), q[1].distanceTo(q[2]));
  final f = min(1.0, 2400 / max(w, h));
  w *= f;
  h *= f;
  final m = cv.getPerspectiveTransform2f(
    cv.VecPoint2f.fromList([for (final p in q) cv.Point2f(p.x, p.y)]),
    cv.VecPoint2f.fromList([cv.Point2f(0, 0), cv.Point2f(w, 0), cv.Point2f(w, h), cv.Point2f(0, h)]),
  );
  return cv.warpPerspective(img, m, (w.round(), h.round()));
}

/// Evens out shadows by dividing by the estimated paper background.
cv.Mat _enhance(cv.Mat img) {
  final small = _limit(cv.cvtColor(img, cv.COLOR_BGR2GRAY), 400);
  var bg = cv.dilate(small, cv.getStructuringElement(cv.MORPH_RECT, (15, 15)));
  bg = cv.gaussianBlur(cv.medianBlur(bg, 21), (0, 0), 8);
  // Do not brighten dark areas (coloured boxes, photos) to white.
  bg = cv.max(bg, cv.Mat.fromScalar(bg.rows, bg.cols, bg.type, cv.Scalar.all(120)));
  final full = cv.cvtColor(cv.resize(bg, (img.cols, img.rows)), cv.COLOR_GRAY2BGR);
  return cv.divide(img, full, scale: 250);
}
