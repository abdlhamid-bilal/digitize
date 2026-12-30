import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../l10n.dart';
import '../ai.dart';
import '../imaging.dart';
import '../main.dart';
import '../models.dart';
import '../queue.dart';
import 'job.dart';
import 'review.dart';
import 'scan.dart';
import 'settings.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen(this.queue, {super.key});
  final JobQueue queue;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  JobQueue get queue => widget.queue;
  bool _loading = false;

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) setState(() {});
  }

  Future<void> _clear() async {
    final n = queue.finished.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(n == 1 ? tr('Delete finished PDF?') : tr('Delete {0} finished PDFs?', [n])),
        content: Text(
          tr(
            'Only the copy on the phone is deleted. Everything stays in Google Drive.\n\nOtherwise the copies disappear on their own after 24 hours.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Delete'))),
        ],
      ),
    );
    if (ok == true) await queue.discardFinished();
  }

  Future<void> _pickFile() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      );
      if (files.isEmpty || !mounted) return;
      setState(() => _loading = true);
      final paths = [
        for (final f in files)
          if (f.path != null) f.path!,
      ];
      if (paths.isEmpty) throw AppError(tr('This file cannot be read.'));
      final pdfs = paths.where((f) => f.toLowerCase().endsWith('.pdf')).toList();
      if (pdfs.isNotEmpty && paths.length > 1) {
        throw AppError(tr('Please choose either one PDF or several images.'));
      }
      if (paths.length > maxPages) throw AppError(tr('Please choose at most {0} images at a time.', [maxPages]));
      if (pdfs.isNotEmpty) {
        await _open(ReviewScreen(queue, pdf: File(pdfs.single)));
      } else {
        final tmp = await (await getTemporaryDirectory()).createTemp('seiten');
        final pages = <File>[];
        for (final (i, f) in paths.indexed) {
          final out = File(p.join(tmp.path, '$i.jpg'));
          await processPhoto(f, out.path);
          pages.add(out);
        }
        await _open(ReviewScreen(queue, images: pages));
        await tmp.delete(recursive: true);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = queue.settings.ready;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Digitize'),
        actions: [
          IconButton(
            tooltip: tr('Settings'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => _open(SettingsScreen(queue)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListenableBuilder(
                listenable: queue,
                builder: (context, _) => queue.jobs.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            ready
                                ? tr('Filing into “{0}”', [queue.settings.rootName])
                                : tr('First choose a folder and an AI in the settings.'),
                            textAlign: TextAlign.center,
                            style: text.bodyLarge,
                          ),
                        ),
                      )
                    : ListView(
                        children: [
                          for (final job in queue.jobs) _tile(job),
                          if (queue.finished.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: OutlinedButton.icon(
                                onPressed: _clear,
                                icon: const Icon(Icons.delete_outline),
                                label: Text(tr('Delete finished from phone ({0})', [queue.finished.length])),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: ready
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(72),
                            textStyle: text.titleLarge,
                          ),
                          onPressed: _loading ? null : () => _open(ScanScreen(queue)),
                          icon: const Icon(Icons.photo_camera_outlined, size: 28),
                          label: Text(tr('Scan letters')),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _loading ? null : _pickFile,
                          child: Text(_loading ? tr('Loading …') : tr('Choose file')),
                        ),
                      ],
                    )
                  : FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      onPressed: () => _open(SettingsScreen(queue)),
                      child: Text(tr('Set up')),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(Job job) {
    final scheme = Theme.of(context).colorScheme;
    final pages = job.isPdf ? 'PDF' : tr(job.pages.length == 1 ? '{0} page' : '{0} pages', [job.pages.length]);
    final (icon, title, sub) = switch (job.state) {
      JobState.waiting => (const Icon(Icons.schedule), tr('Waiting'), pages),
      JobState.running => (
        const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
        job.step,
        pages,
      ),
      JobState.done => (
        const Icon(Icons.check_circle, color: Color(0xff2e9e5b)),
        job.fileName!,
        job.folder!.isEmpty ? queue.settings.rootName ?? '' : job.folder!.join(' / '),
      ),
      JobState.question => (Icon(Icons.help, color: scheme.error), tr('Question'), job.message),
      JobState.failed => (Icon(Icons.error, color: scheme.error), tr('Not filed'), job.message),
    };
    final attention = job.state == JobState.question || job.state == JobState.failed;
    return ListTile(
      key: ValueKey(job.id),
      leading: icon,
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
      tileColor: attention ? scheme.errorContainer.withValues(alpha: .4) : null,
      onTap: switch (job.state) {
        JobState.done => () => _open(PdfScreen(job.pdf.path, job.fileName!)),
        JobState.question || JobState.failed => () => _open(ProblemScreen(queue, job)),
        _ => null,
      },
    );
  }
}
