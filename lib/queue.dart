import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'l10n.dart';
import 'ai.dart';
import 'imaging.dart';
import 'models.dart';
import 'storage.dart';

/// Processes documents one after another and keeps their state on disk.
class JobQueue extends ChangeNotifier with WidgetsBindingObserver {
  JobQueue(this.base, this.settings, this.storage);

  final Directory base;
  final Settings settings;
  final DocumentStorage storage;
  final List<Job> jobs = [];
  bool _busy = false;

  static const _keep = Duration(hours: 24);
  static const _native = MethodChannel('digitize/background');

  Future<void> load() async {
    await base.create(recursive: true);
    await for (final e in base.list()) {
      if (e is! Directory) continue;
      final job = await Job.load(e);
      if (job == null) {
        await e.delete(recursive: true);
        continue;
      }
      if (job.state == JobState.running) job.state = JobState.waiting;
      jobs.add(job);
    }
    jobs.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    WidgetsBinding.instance.addObserver(this);
    await _resume();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _resume();
  }

  Future<void> _resume() async {
    final now = DateTime.now();
    for (final job in [...jobs]) {
      if (job.state == JobState.done && now.difference(job.finishedAt!) > _keep) {
        await discard(job);
      } else if (job.state == JobState.failed && job.retry) {
        job.state = JobState.waiting;
      }
    }
    notifyListeners();
    unawaited(_work());
  }

  /// Takes finished pages ([images]) or an existing PDF.
  Future<void> add({List<File> images = const [], File? pdf}) async {
    final now = DateTime.now();
    final dir = await Directory(p.join(base.path, '${now.microsecondsSinceEpoch}')).create();
    final pages = <String>[];
    for (final (i, f) in images.indexed) {
      pages.add('page_${i + 1}.jpg');
      await f.copy(p.join(dir.path, pages.last));
    }
    final job = Job(dir, createdAt: now, pages: pages, isPdf: pdf != null);
    if (pdf != null) await pdf.copy(job.pdf.path);
    await job.save();
    jobs.insert(0, job);
    notifyListeners();
    unawaited(_work());
  }

  Future<void> answer(Job job, String text) async {
    if (text.isNotEmpty) {
      job.dialog.add((question: job.message, answer: text));
      // The answer may change the destination, so let the AI decide again.
      if (job.targetId == null) job.folder = job.fileName = null;
    }
    job.state = JobState.waiting;
    await job.save();
    notifyListeners();
    unawaited(_work());
  }

  /// Removes the job from the device. Nothing is ever deleted in Drive.
  Future<void> discard(Job job) async {
    jobs.remove(job);
    notifyListeners();
    if (await job.dir.exists()) await job.dir.delete(recursive: true);
  }

  List<Job> get finished => [
    for (final j in jobs)
      if (j.state == JobState.done) j,
  ];

  /// Deletes all filed PDFs from the device right away instead of after [_keep].
  Future<void> discardFinished() async {
    for (final job in finished) {
      await discard(job);
    }
  }

  Future<void> _work() async {
    if (_busy) return;
    _busy = true;
    try {
      while (true) {
        final job = jobs.where((j) => j.state == JobState.waiting).lastOrNull;
        if (job == null) break;
        await _call('start');
        await _run(job);
      }
    } finally {
      _busy = false;
      await _call('stop');
    }
  }

  Future<void> _run(Job job) async {
    job.state = JobState.running;
    job.message = '';
    job.retry = false;
    try {
      await _process(job);
    } on AppError catch (e) {
      _fail(job, e.message, e.retry);
    } on SocketException {
      _fail(job, tr('No internet connection. It continues automatically when you reopen the app.'), true);
    } on http.ClientException {
      _fail(job, tr('The connection was lost. It continues automatically when you reopen the app.'), true);
    } on TimeoutException {
      _fail(job, tr('This took too long. It continues automatically when you reopen the app.'), true);
    } catch (e, s) {
      debugPrint('$e\n$s');
      _fail(job, tr('Unexpected error: {0}', [e]), false);
    }
    if (!jobs.contains(job)) return; // discarded in the meantime
    await job.save();
    notifyListeners();
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      await _call('notify', {
        'id': job.createdAt.millisecondsSinceEpoch ~/ 1000,
        'title': switch (job.state) {
          JobState.done => tr('Filed'),
          JobState.question => tr('Question'),
          _ => tr('Not filed'),
        },
        'text': job.state == JobState.done ? '${job.fileName} → ${job.folder!.join(' / ')}' : job.message,
      });
    }
  }

  void _fail(Job job, String message, bool retry) {
    job
      ..state = JobState.failed
      ..message = message
      ..retry = retry;
  }

  Future<void> _step(Job job, String text) async {
    if (!jobs.contains(job)) throw AppError(tr('Discarded.'));
    job.step = text;
    await job.save();
    notifyListeners();
  }

  Future<void> _process(Job job) async {
    final root = settings.rootId;
    if (root == null) throw AppError(tr('Please choose a main folder in the settings.'));

    if (!job.isPdf && !job.sorted) {
      await _sort(job);
      if (!job.sorted) return; // split up, the documents continue on their own
    }

    await _step(job, tr('Reading folders'));
    final tree = await storage.tree(root);

    if (job.fileName == null) {
      await _step(job, tr('AI is reading the document'));
      final files = [for (final f in job.pageFiles) f.path];
      final input = job.isPdf
          ? await pdfImages(job.pdf.path, 6)
          : (images: await aiImages(files.take(20).toList()), total: files.length);
      final d = await decide(
        AiProvider.of(settings),
        language: settings.language,
        tree: tree,
        job: job,
        images: input.images,
        totalPages: input.total,
      );
      if (d.question != null) {
        job
          ..state = JobState.question
          ..message = d.question!;
        return;
      }
      job
        ..folder = d.folder
        ..fileName = d.fileName
        ..fixes = d.fixes;
    }

    if (!job.isPdf) {
      await _step(job, tr('Creating PDF'));
      await buildPdf([for (final f in job.pageFiles) f.path], job.fixes, job.pdf.path);
    }

    await _step(job, tr('Filing'));
    final folderId = await _resolve(job, root, tree);
    if (job.targetId == null) {
      final taken = {for (final n in await storage.fileNames(folderId)) n.toLowerCase()};
      final wanted = job.fileName!;
      var name = wanted;
      for (var i = 2; taken.contains('$name.pdf'.toLowerCase()); i++) {
        name = '$wanted ($i)';
      }
      job
        ..fileName = name
        ..targetId = await storage.newId();
      await _step(job, tr('Filing'));
    }
    await storage.upload(job.targetId!, folderId, '${job.fileName}.pdf', job.pdf);
    job
      ..state = JobState.done
      ..finishedAt = DateTime.now();
  }

  /// Lets the AI find photos that belong together and turns each document into its own job.
  Future<void> _sort(Job job) async {
    if (job.pages.length > 1 && job.groups == null) {
      await _step(job, tr('AI is sorting the pages'));
      final images = await aiImages([for (final f in job.pageFiles) f.path], size: 1200);
      job.groups = await groupPages(AiProvider.of(settings), images);
      await _step(job, tr('Splitting pages'));
    }
    final groups = job.groups;
    if (groups == null || groups.length == 1) {
      if (groups != null) {
        final order = [for (final i in groups.single) job.pages[i]];
        job.pages.setAll(0, order);
      }
      job
        ..groups = null
        ..sorted = true;
      return job.save();
    }
    final parts = <Job>[];
    for (final (k, group) in groups.indexed) {
      final dir = Directory(p.join(base.path, '${job.id}_$k'));
      // After an interruption some parts may already exist.
      if (jobs.any((j) => p.equals(j.dir.path, dir.path))) continue;
      await dir.create();
      final part = Job(
        dir,
        // One second apart: the notification number is derived from this.
        createdAt: job.createdAt.add(Duration(seconds: k)),
        pages: [for (final i in group) job.pages[i]],
      )..sorted = true;
      for (final f in part.pages) {
        await File(p.join(job.dir.path, f)).copy(p.join(dir.path, f));
      }
      await part.save();
      parts.add(part);
    }
    final at = jobs.indexOf(job);
    if (at < 0) {
      // Discarded in the meantime.
      for (final part in parts) {
        await part.dir.delete(recursive: true);
      }
      return;
    }
    jobs.replaceRange(at, at + 1, parts.reversed);
    notifyListeners();
    await job.dir.delete(recursive: true);
  }

  /// Finds the target folder and creates missing levels.
  Future<String> _resolve(Job job, String root, List<FolderNode> tree) async {
    var id = root;
    final path = <String>[];
    for (final name in job.folder!) {
      path.add(name);
      final key = path.join('/').toLowerCase();
      final hit = tree.where((n) => n.path.join('/').toLowerCase() == key).firstOrNull;
      if (hit != null) {
        id = hit.id;
      } else {
        id = await storage.createFolder(id, name);
        tree.add(FolderNode(id, [...path]));
      }
    }
    return id;
  }

  /// Keeps the app awake while it works in the background (Android only).
  static Future<void> _call(String method, [Object? args]) async {
    try {
      await _native.invokeMethod(method, args);
    } on MissingPluginException {
      // iOS: not implemented yet.
    } on PlatformException catch (e) {
      debugPrint('$method: $e');
    }
  }

  static Future<void> askNotifications() => _call('askNotifications');
}
