import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n.dart';

/// Step by step to your own AI server. Texts: assets/guide_*.json.
class GuideScreen extends StatelessWidget {
  const GuideScreen({super.key});

  static Future<(Map<String, dynamic>, String)> _load() async => (
    jsonDecode(await rootBundle.loadString(isGerman ? 'assets/guide_de.json' : 'assets/guide_en.json'))
        as Map<String, dynamic>,
    await rootBundle.loadString('assets/server_command.txt'),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Set up your own server'))),
      body: FutureBuilder(
        future: _load(),
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final (data, command) = snap.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Text(data['intro'], style: text.bodyLarge),
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(padding: const EdgeInsets.all(16), child: Text(data['alternative'])),
              ),
              for (final (i, step) in (data['steps'] as List).indexed) ...[
                const SizedBox(height: 28),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: scheme.primary,
                      foregroundColor: scheme.onPrimary,
                      child: Text('${i + 1}'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(step['title'], style: text.titleLarge),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(step['text'], style: text.bodyLarge),
                if (step['code'] != null) CopyBox(step['code'] == '{command}' ? command : step['code']),
                if (step['after'] != null) Text(step['after'], style: text.bodyLarge),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Text to copy, e.g. a command.
class CopyBox extends StatelessWidget {
  const CopyBox(this.value, {super.key});
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 10),
    padding: const EdgeInsets.only(left: 14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              value,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ),
        ),
        IconButton(
          tooltip: tr('Copy'),
          icon: const Icon(Icons.copy),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: value));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Copied'))));
            }
          },
        ),
      ],
    ),
  );
}
