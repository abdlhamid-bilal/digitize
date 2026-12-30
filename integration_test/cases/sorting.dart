// Real run with AI: pages photographed in random order become separate PDFs.
// Needs --dart-define=AI_URL=… and AI_CODE=…, otherwise skipped.
import 'dart:io';

import 'package:digitize/ai.dart';
import 'package:digitize/models.dart';
import 'package:digitize/queue.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../tool/demo_main.dart' show DemoStorage;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('AI_URL');
  test(
    'separates three letters in any order',
    () async {
      final dir = Directory('/data/local/tmp/digitize');
      final tmp = Directory.systemTemp.createTempSync('sorting');
      final s = Settings(File('${tmp.path}/s.json'))
        ..rootId = 'root'
        ..serverUrl = url;
      s.keys[AiKind.server] = const String.fromEnvironment('AI_CODE');
      final q = JobQueue(Directory('${tmp.path}/jobs')..createSync(), s, DemoStorage());
      // Order of the photos
      const names = ['power2', 'daycare', 'power1', 'insurance2', 'power3', 'insurance1'];
      await q.add(images: [for (final n in names) File('${dir.path}/$n.jpg')]);
      final end = DateTime.now().add(const Duration(minutes: 4));
      while (q.jobs.any((j) => j.state == JobState.waiting || j.state == JobState.running) &&
          DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      for (final j in q.jobs) {
        debugPrint('RESULT ${j.state.name} ${j.pages} ${j.folder} ${j.fileName} ${j.message}');
      }
      expect(q.jobs.map((j) => j.pages.join(',')).toSet(), {
        'page_3.jpg,page_1.jpg,page_5.jpg',
        'page_2.jpg',
        'page_6.jpg,page_4.jpg',
      });
      expect(q.jobs.every((j) => j.state == JobState.done && j.pdf.existsSync()), isTrue);
      expect(Directory('${tmp.path}/jobs').listSync().length, 3);

      await q.discardFinished();
      expect(q.jobs, isEmpty);
      expect(Directory('${tmp.path}/jobs').listSync(), isEmpty);

      await checkServer(s);
      s.keys[AiKind.server] = 'wrong';
      await expectLater(checkServer(s), throwsA(predicate((e) => '$e'.contains('access code is wrong'))));
      s.serverUrl = 'example.com';
      await expectLater(checkServer(s), throwsA(predicate((e) => '$e'.contains('no Digitize server'))));
      s.serverUrl = 'does-not-exist.invalid';
      await expectLater(checkServer(s), throwsA(predicate((e) => '$e'.contains('No server answers'))));
    },
    skip: url == '',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
