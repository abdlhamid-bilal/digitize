import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../l10n.dart';
import '../main.dart';
import '../queue.dart';

/// Short confirmation before sending. Removed pages also disappear from [images].
class ReviewScreen extends StatefulWidget {
  const ReviewScreen(this.queue, {this.images = const [], this.pdf, super.key});
  final JobQueue queue;
  final List<File> images;
  final File? pdf;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  bool _sending = false;

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      await JobQueue.askNotifications();
      await widget.queue.add(images: widget.images, pdf: widget.pdf);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.images.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.pdf != null
              ? tr('Send this PDF?')
              : n == 1
              ? tr('Send this page?')
              : tr('Send these {0} pages?', [n]),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: widget.pdf != null
                  ? PdfViewer.file(widget.pdf!.path)
                  : GridView.count(
                      padding: const EdgeInsets.all(16),
                      crossAxisCount: n == 1 ? 1 : 2,
                      childAspectRatio: .72,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      children: [for (final (i, f) in widget.images.indexed) _page(i, f)],
                    ),
            ),
            if (n > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  tr('Any order works: the AI groups what belongs together and turns each letter into its own PDF.'),
                  textAlign: TextAlign.center,
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(60)),
                onPressed: _sending ? null : _send,
                child: Text(tr('Send')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _page(int i, File f) => Stack(
    fit: StackFit.expand,
    children: [
      Image.file(f, fit: BoxFit.contain, cacheWidth: 900),
      Positioned(
        left: 4,
        bottom: 4,
        child: Chip(label: Text('${i + 1}'), visualDensity: VisualDensity.compact),
      ),
      if (widget.images.length > 1)
        Positioned(
          right: 0,
          top: 0,
          child: IconButton.filledTonal(
            tooltip: tr('Remove page {0}', [i + 1]),
            icon: const Icon(Icons.close),
            onPressed: _sending ? null : () => setState(() => widget.images.removeAt(i)),
          ),
        ),
    ],
  );
}
