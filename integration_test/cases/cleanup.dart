// Does the real AI find the page corners? Needs AI_URL and AI_CODE.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:digitize/ai.dart';
import 'package:digitize/imaging.dart';
import 'package:digitize/models.dart';
import 'package:digitize/storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:opencv_dart/opencv.dart' as cv;

// True corners from tool/test_images.py, image size 2250 × 3000.
const _q = [330, 380, 1900, 300, 2010, 2650, 240, 2560];
const _truth = {
  'dark': _q,
  'wood': [420, 300, 2020, 480, 1830, 2720, 260, 2540],
  'light': _q,
  'shadow': _q,
  'full': <int>[],
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('AI_URL');
  test(
    'AI crops and brightens',
    () async {
      const dir = '/data/local/tmp/digitize';
      final out = Directory.systemTemp.createTempSync('cleanup');
      final s = Settings(File('${out.path}/s.json'))..serverUrl = url;
      s.keys[AiKind.server] = const String.fromEnvironment('AI_CODE');
      final bad = <String>[];
      await Future.wait([
        for (final MapEntry(key: name, value: truth) in _truth.entries)
          () async {
            final d = await decide(
              AiProvider.of(s),
              language: 'en',
              tree: [FolderNode('root', [])],
              job: Job(out, createdAt: DateTime.now(), pages: ['$name.jpg']),
              images: await aiImages(['$dir/$name.jpg']),
              totalPages: 1,
            );
            if (d.fixes.isEmpty) return bad.add('$name: question ${d.question}');
            final fix = d.fixes.single;
            final got = pageCorners(cv.imread('$dir/$name.jpg'), fix);
            double worst(List<Point<double>> c) =>
                [for (var i = 0; i < 4; i++) c[i].distanceTo(Point(truth[2 * i] * 1.0, truth[2 * i + 1] * 1.0))]
                    .reduce(max);
            final compare = truth.isNotEmpty && got != null;
            final ai = compare
                ? worst([for (var i = 0; i < 8; i += 2) Point(fix.corners[i] * 2.25, fix.corners[i + 1] * 3)])
                : null;
            final end = compare ? worst(got) : null;
            debugPrint('CORNERS $name AI ${ai?.round()} px, result ${end?.round()} px ${jsonEncode(fix)}');
            if (truth.isEmpty ? got != null : (end ?? 9999) > 60) bad.add('$name: wrong corners');
            await buildPdf(['$dir/$name.jpg'], [fix], '${out.path}/$name.pdf');
            expect(File('${out.path}/$name.pdf').lengthSync(), greaterThan(10000));
          }(),
      ]);
      expect(bad, isEmpty);
    },
    skip: url == '',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
