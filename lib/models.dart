import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import 'l10n.dart';

enum AiKind { server, claude, gemini, openai }

class Settings {
  Settings(this._file);

  final File _file;
  static const _secrets = FlutterSecureStorage();

  String? accountId, accountEmail, rootId, rootName;
  AiKind ai = AiKind.server;
  String serverUrl = '';
  String language = isGerman ? 'de' : 'en';

  /// Model names overridden by the user, per provider.
  Map<String, String> models = {};

  /// API key or access code per provider, only in secure storage.
  Map<AiKind, String> keys = {};

  bool get aiReady => (keys[ai] ?? '').isNotEmpty && (ai != AiKind.server || serverUrl.isNotEmpty);
  bool get ready => rootId != null && aiReady;

  Future<void> load() async {
    if (await _file.exists()) {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      accountId = j['accountId'];
      accountEmail = j['accountEmail'];
      rootId = j['rootId'];
      rootName = j['rootName'];
      ai = AiKind.values.asNameMap()[j['ai']] ?? AiKind.server;
      serverUrl = j['serverUrl'] ?? '';
      language = j['language'] ?? language;
      models = Map<String, String>.from(j['models'] ?? {});
    }
    for (final k in AiKind.values) {
      final v = await _secrets.read(key: 'key_${k.name}');
      if (v != null) keys[k] = v;
    }
  }

  Future<void> save() async {
    await writeAtomic(
      _file,
      jsonEncode({
        'accountId': accountId,
        'accountEmail': accountEmail,
        'rootId': rootId,
        'rootName': rootName,
        'ai': ai.name,
        'serverUrl': serverUrl,
        'language': language,
        'models': models,
      }),
    );
  }

  Future<void> setKey(AiKind kind, String value) async {
    keys[kind] = value;
    await _secrets.write(key: 'key_${kind.name}', value: value);
  }
}

/// What the AI wants changed on a page.
class PageFix {
  const PageFix({this.rotation = 0, this.corners = const [], this.brighten = false});

  /// Degrees clockwise.
  final int rotation;

  /// Page corners as x,y pairs from 0 to 1000 in the unrotated image; empty = do not crop.
  final List<double> corners;
  final bool brighten;

  /// Unusable values from the AI count as "change nothing".
  factory PageFix.fromJson(Map<String, dynamic> j) {
    final r = (j['rotation'] as num? ?? 0).toInt();
    final c = [for (final v in (j['corners'] as List? ?? [])) (v as num).toDouble()];
    return PageFix(
      rotation: r % 90 == 0 ? r % 360 : 0,
      corners: c.length == 8 && c.every((v) => v >= 0 && v <= 1000) ? c : const [],
      brighten: j['brighten'] == true,
    );
  }

  Map<String, dynamic> toJson() => {'rotation': rotation, 'corners': corners, 'brighten': brighten};
}

enum JobState { waiting, running, done, question, failed }

/// A document on its way to Drive. Stored with its pages in [dir].
class Job {
  Job(this.dir, {required this.createdAt, required this.pages, this.isPdf = false});

  final Directory dir;
  final DateTime createdAt;

  /// Image files of the pages; empty if an existing PDF was chosen.
  final List<String> pages;
  final bool isPdf;

  JobState state = JobState.waiting;
  String step = '';
  String message = '';

  /// Do the pages surely belong to one document? Otherwise the AI sorts them first.
  bool sorted = false;

  /// The grouping by the AI (page indices per document) until each has become its own job.
  List<List<int>>? groups;

  /// The error can resolve without the user (e.g. no internet).
  bool retry = false;

  /// Questions from the AI and answers from the user.
  List<({String question, String answer})> dialog = [];

  // Decision of the AI; kept so that nothing is filed twice after an
  // interruption.
  List<String>? folder;
  String? fileName;
  List<PageFix> fixes = [];
  String? targetId;
  DateTime? finishedAt;

  String get id => p.basename(dir.path);
  File get pdf => File(p.join(dir.path, 'document.pdf'));
  List<File> get pageFiles => [for (final n in pages) File(p.join(dir.path, n))];

  Future<void> save() => writeAtomic(
    File(p.join(dir.path, 'job.json')),
    jsonEncode({
      'createdAt': createdAt.toIso8601String(),
      'pages': pages,
      'isPdf': isPdf,
      'state': state.name,
      'message': message,
      'retry': retry,
      'sorted': sorted,
      'groups': groups,
      'dialog': [
        for (final d in dialog) {'q': d.question, 'a': d.answer},
      ],
      'folder': folder,
      'fileName': fileName,
      'fixes': fixes,
      'targetId': targetId,
      'finishedAt': finishedAt?.toIso8601String(),
    }),
  );

  static Future<Job?> load(Directory dir) async {
    try {
      final j = jsonDecode(await File(p.join(dir.path, 'job.json')).readAsString());
      // File name used up to version 1.1.3
      final old = File(p.join(dir.path, 'dokument.pdf'));
      if (await old.exists()) await old.rename(p.join(dir.path, 'document.pdf'));
      return Job(
          dir,
          createdAt: DateTime.parse(j['createdAt']),
          pages: List<String>.from(j['pages']),
          isPdf: j['isPdf'],
        )
        ..state = JobState.values.byName(j['state'])
        ..message = j['message']
        ..retry = j['retry']
        ..sorted = j['sorted'] ?? true
        ..groups = j['groups'] == null ? null : [for (final g in j['groups']) List<int>.from(g)]
        ..dialog = [for (final d in j['dialog']) (question: d['q'], answer: d['a'])]
        ..folder = j['folder'] == null ? null : List<String>.from(j['folder'])
        ..fileName = j['fileName']
        ..fixes = [
          for (final f in j['fixes'] ?? []) PageFix.fromJson(f),
          // Jobs from version 1.0.1 and older
          if (j['fixes'] == null)
            for (final r in j['rotations'] ?? []) PageFix(rotation: r),
        ]
        ..targetId = j['targetId']
        ..finishedAt = j['finishedAt'] == null ? null : DateTime.parse(j['finishedAt']);
    } catch (_) {
      return null;
    }
  }
}

/// Error with a message the user can understand.
class AppError implements Exception {
  AppError(this.message, {this.retry = false});
  final String message;
  final bool retry;
  @override
  String toString() => message;
}

Future<void> writeAtomic(File file, String text) async {
  final tmp = File('${file.path}.tmp');
  await tmp.writeAsString(text, flush: true);
  await tmp.rename(file.path);
}
