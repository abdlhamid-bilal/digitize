import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../l10n.dart';
import '../models.dart';
import '../queue.dart';

class PdfScreen extends StatelessWidget {
  const PdfScreen(this.path, this.title, {super.key});
  final String path, title;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: PdfViewer.file(path),
  );
}

/// Reason for a question or an error: answer, try again or discard.
class ProblemScreen extends StatefulWidget {
  const ProblemScreen(this.queue, this.job, {super.key});
  final JobQueue queue;
  final Job job;

  @override
  State<ProblemScreen> createState() => _ProblemScreenState();
}

class _ProblemScreenState extends State<ProblemScreen> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _discard() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Discard document?')),
        content: Text(tr('The scan will be deleted from the phone.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Discard'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.pop(context);
    await widget.queue.discard(widget.job);
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final question = job.state == JobState.question;
    return Scaffold(
      appBar: AppBar(title: Text(question ? tr('Question') : tr('Not filed'))),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(job.message, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              Expanded(
                child: job.isPdf
                    ? PdfViewer.file(job.pdf.path)
                    : PageView(
                        children: [for (final f in job.pageFiles) InteractiveViewer(maxScale: 5, child: Image.file(f))],
                      ),
              ),
              const SizedBox(height: 16),
              if (question)
                TextField(
                  controller: _text,
                  minLines: 1,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(border: const OutlineInputBorder(), labelText: tr('Your answer')),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(onPressed: _discard, child: Text(tr('Discard'))),
                  const Spacer(),
                  FilledButton(
                    onPressed: question && _text.text.trim().isEmpty
                        ? null
                        : () {
                            widget.queue.answer(job, _text.text.trim());
                            Navigator.pop(context);
                          },
                    child: Text(question ? tr('Answer') : tr('Try again')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
