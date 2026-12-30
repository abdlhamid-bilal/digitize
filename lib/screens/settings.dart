import 'package:material_ui/material_ui.dart';

import '../l10n.dart';
import '../ai.dart';
import '../main.dart';
import '../models.dart';
import '../queue.dart';
import '../storage.dart';
import 'guide.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen(this.queue, {super.key});
  final JobQueue queue;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _customValue = '__custom__';

  Settings get s => widget.queue.settings;
  bool _checking = false;
  bool _customModel = false;
  ServerInfo? _serverInfo;
  late final _url = TextEditingController(text: s.serverUrl);
  late final _key = TextEditingController(text: s.keys[s.ai]);
  late final _model = TextEditingController(text: _modelOf(s.ai));

  String _modelOf(AiKind k) => s.models[k.name] ?? defaultModels[k] ?? '';

  bool _isPreset(AiKind k, String id) => (modelOptions[k] ?? const []).any((o) => o.id == id);

  @override
  void initState() {
    super.initState();
    _customModel = !_isPreset(s.ai, _modelOf(s.ai));
    if (s.ai == AiKind.server && s.aiReady) _loadServerInfo();
  }

  Future<void> _loadServerInfo() async {
    final info = await fetchServerInfo(s);
    if (mounted && info != null) setState(() => _serverInfo = info);
  }

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _try(Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _account() => _try(() async {
    if (s.accountId == null) return widget.queue.storage.signIn();
    final out = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Sign out?')),
        content: Text(s.accountEmail ?? ''),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Sign out'))),
        ],
      ),
    );
    if (out == true) await widget.queue.storage.signOut();
  });

  Future<void> _folder() => _try(() async {
    final f = await Navigator.push<Folder>(
      context,
      MaterialPageRoute(builder: (_) => FolderScreen(widget.queue.storage)),
    );
    if (f == null) return;
    s
      ..rootId = f.id
      ..rootName = f.name;
    await s.save();
  });

  Future<void> _check() async {
    FocusScope.of(context).unfocus();
    setState(() => _checking = true);
    await _try(() async {
      final info = await checkServer(s);
      _serverInfo = info;
      if (mounted) {
        showMessage(
          context,
          info == null
              ? tr('Connected. Address and access code are correct.')
              : tr('Connected. Server model: {0}', [info.summary]),
        );
      }
    });
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _setAi(AiKind kind) => _try(() async {
    s.ai = kind;
    _key.text = s.keys[kind] ?? '';
    final m = _modelOf(kind);
    _model.text = m;
    _customModel = !_isPreset(kind, m);
    await s.save();
    if (kind == AiKind.server && s.aiReady && _serverInfo == null) _loadServerInfo();
  });

  Future<void> _selectModel(String value) => _try(() async {
    if (value == _customValue) {
      _customModel = true;
      return;
    }
    _customModel = false;
    _model.text = value;
    value.isEmpty ? s.models.remove(s.ai.name) : s.models[s.ai.name] = value;
    await s.save();
  });

  @override
  Widget build(BuildContext context) {
    final server = s.ai == AiKind.server;
    final options = modelOptions[s.ai] ?? const <ModelOption>[];
    final currentModel = _modelOf(s.ai);
    final dropdownModel = (!_customModel && _isPreset(s.ai, currentModel)) ? currentModel : _customValue;
    const gap = SizedBox(height: 16);
    InputDecoration field(String label, [String? hint]) =>
        InputDecoration(border: const OutlineInputBorder(), labelText: label, hintText: hint);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Settings'))),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          ListTile(
            leading: const Icon(Icons.account_circle_outlined),
            title: Text(tr('Google account')),
            subtitle: Text(s.accountEmail ?? tr('Sign in')),
            onTap: _account,
          ),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(tr('Main folder')),
            subtitle: Text(s.rootName ?? tr('Choose')),
            enabled: s.accountId != null,
            onTap: _folder,
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<AiKind>(
                  initialValue: s.ai,
                  decoration: field(tr('AI')),
                  items: [for (final k in AiKind.values) DropdownMenuItem(value: k, child: Text(tr(aiNames[k]!)))],
                  onChanged: (k) => _setAi(k!),
                ),
                gap,
                if (server) ...[
                  Text(
                    tr('Your own server passes the letters on to Claude (default: Sonnet, medium). Not set up yet?'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () =>
                        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const GuideScreen())),
                    icon: const Icon(Icons.menu_book_outlined),
                    label: Text(tr('Step-by-step guide')),
                  ),
                  gap,
                  TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: field(tr('Address'), tr('ai.example.com')),
                    onChanged: (v) {
                      s.serverUrl = v.trim();
                      s.save();
                    },
                  ),
                  gap,
                ],
                TextField(
                  controller: _key,
                  autocorrect: false,
                  enableSuggestions: false,
                  obscureText: !server,
                  decoration: field(server ? tr('Access code') : tr('API key')),
                  onChanged: (v) => s.setKey(s.ai, v.trim()),
                ),
                if (server) ...[
                  gap,
                  FilledButton.tonal(
                    onPressed: _checking ? null : _check,
                    child: Text(_checking ? tr('Checking …') : tr('Check connection')),
                  ),
                  if (_serverInfo != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      tr('Server default: {0}', [_serverInfo!.summary]),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
                gap,
                DropdownButtonFormField<String>(
                  key: ValueKey('${s.ai.name}:$dropdownModel:${_serverInfo?.summary ?? ''}'),
                  initialValue: dropdownModel,
                  isExpanded: true,
                  decoration: field(tr('Model')),
                  items: [
                    for (final o in options)
                      DropdownMenuItem(
                        value: o.id,
                        child: Text(
                          server && o.id.isEmpty && _serverInfo != null
                              ? tr('Server default ({0})', [
                                  _serverInfo!.effort.isEmpty
                                      ? _serverInfo!.model
                                      : '${_serverInfo!.model}, ${_serverInfo!.effort}',
                                ])
                              : tr(o.label),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    DropdownMenuItem(value: _customValue, child: Text(tr('Other model …'))),
                  ],
                  onChanged: (v) {
                    if (v != null) _selectModel(v);
                  },
                ),
                if (_customModel) ...[
                  gap,
                  TextField(
                    controller: _model,
                    autocorrect: false,
                    decoration: field(tr('Model name'), server ? tr('e.g. sonnet, opus') : tr('Exact model ID')),
                    onChanged: (v) {
                      v.trim().isEmpty ? s.models.remove(s.ai.name) : s.models[s.ai.name] = v.trim();
                      s.save();
                    },
                  ),
                ],
                const SizedBox(height: 24),
                DropdownButtonFormField<String>(
                  initialValue: s.language,
                  decoration: field(tr('Language for folders and file names')),
                  items: [
                    DropdownMenuItem(value: 'de', child: Text(tr('German'))),
                    DropdownMenuItem(value: 'en', child: Text(tr('English'))),
                  ],
                  onChanged: (v) {
                    s.language = v!;
                    s.save();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Browse folders and choose one as the main folder.
class FolderScreen extends StatefulWidget {
  const FolderScreen(this.storage, {this.current, super.key});
  final DocumentStorage storage;
  final Folder? current;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  late Future<List<Folder>> _list = widget.storage.browse(widget.current?.id);

  Future<void> _open(Folder f) async {
    final chosen = await Navigator.push<Folder>(
      context,
      MaterialPageRoute(builder: (_) => FolderScreen(widget.storage, current: f)),
    );
    if (chosen != null && mounted) Navigator.pop(context, chosen);
  }

  @override
  Widget build(BuildContext context) {
    final here = widget.current;
    return Scaffold(
      appBar: AppBar(title: Text(here?.name ?? tr('Choose main folder'))),
      body: FutureBuilder(
        future: _list,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(tr('Folders could not be loaded.\n{0}', [snap.error]), textAlign: TextAlign.center),
                  ),
                  FilledButton(
                    onPressed: () => setState(() => _list = widget.storage.browse(here?.id)),
                    child: Text(tr('Try again')),
                  ),
                ],
              ),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          if (snap.data!.isEmpty) return Center(child: Text(tr('No subfolders')));
          return ListView(
            children: [
              for (final f in snap.data!)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(f.name),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(f),
                ),
            ],
          );
        },
      ),
      bottomNavigationBar: here == null || !here.writable
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () => Navigator.pop(context, here),
                  child: Text(tr('Use “{0}”', [here.name]), overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
    );
  }
}
