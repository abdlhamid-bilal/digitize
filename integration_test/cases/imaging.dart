import 'dart:io';

import 'package:digitize/ai.dart';
import 'package:digitize/imaging.dart';
import 'package:digitize/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:opencv_dart/opencv.dart' as cv;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final dir = Directory('/data/local/tmp/digitize');
  final out = Directory.systemTemp.createTempSync('images');

  for (final name in ['dark', 'wood', 'light', 'shadow']) {
    test('Photo stays unchanged: $name', () async {
      final o = '${out.path}/$name-original.jpg';
      await processPhoto('${dir.path}/$name.jpg', o);
      final a = cv.imread('${dir.path}/$name.jpg'), b = cv.imread(o);
      expect(b.cols / b.rows, closeTo(a.cols / a.rows, .002));
      final diff = cv.mean(cv.absDiff(cv.resize(a, (b.cols, b.rows), interpolation: cv.INTER_AREA), b));
      expect(diff.val1, lessThan(4));
    });
  }
  test('PDF with a rotated page', () async {
    await buildPdf(
      ['${dir.path}/dark.jpg', '${dir.path}/full.jpg'],
      const [PageFix(rotation: 90), PageFix()],
      '${out.path}/test.pdf',
    );
    expect(File('${out.path}/test.pdf').lengthSync(), greaterThan(10000));
  });
  test('Sorting never loses a page', () {
    expect(
      parseGroups({
        'documents': [
          [3, 1, 9],
          [3],
          [],
        ],
      }, 4),
      [
        [2, 0],
        [1],
        [3],
      ],
    );
  });
  test('AI answer is sanitised', () {
    final d = parseDecision({
      'action': 'file',
      'folder': ['House', ' a/b ', ''],
      'filename': 'Invoice/May.pdf',
      'pages': [
        {
          'rotation': 450,
          'corners': [1, 2, 3],
          'brighten': true,
        },
        {
          'rotation': 45,
          'corners': [100, 100, 900, 100, 900, 900, 100, 900],
          'brighten': false,
        },
      ],
    }, 3);
    expect(d.folder, ['House', 'a-b']);
    expect(d.fileName, 'Invoice-May');
    expect([for (final f in d.fixes) f.rotation], [90, 0, 0]);
    expect([for (final f in d.fixes) f.corners.length], [0, 8, 0]);
    expect([for (final f in d.fixes) f.brighten], [true, false, false]);
    expect(parseDecision({'action': 'ask', 'question': ''}, 1).question, isNotEmpty);
  });
}
