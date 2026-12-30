// Demo without a Google account: files into a pretend folder structure.
// flutter run -t tool/demo_main.dart --dart-define=AI_URL=… --dart-define=AI_CODE=…
import 'dart:io';

import 'package:digitize/main.dart';
import 'package:digitize/models.dart';
import 'package:digitize/storage.dart';

Future<void> main() => startApp((s) {
  s
    ..accountId = 'demo'
    ..accountEmail = 'demo@example.org'
    ..rootId ??= 'root'
    ..rootName ??= 'Documents';
  if (const String.fromEnvironment('AI_URL') != '') {
    s.serverUrl = const String.fromEnvironment('AI_URL');
    s.keys[AiKind.server] = const String.fromEnvironment('AI_CODE');
  }
  return DemoStorage();
});

class DemoStorage implements DocumentStorage {
  final nodes = [
    FolderNode('root', []),
    for (final (i, path) in [
      ['House'],
      ['House', 'Electricity'],
      ['House', 'Property tax'],
      ['John Sample'],
      ['John Sample', 'Payslips'],
      ['Jane Example'],
      ['Jane Example', 'Payslips'],
      ['Insurance'],
      ['Daycare'],
    ].indexed)
      FolderNode('n$i', path),
  ];
  final files = <String, Set<String>>{};

  @override
  Future<void> signIn() async {}
  @override
  Future<void> signOut() async {}
  @override
  Future<List<Folder>> browse(String? id) async => [
    for (final n in nodes)
      if (id == null ? n.path.isEmpty : n.path.length == 1) Folder(n.id, n.path.lastOrNull ?? 'My Drive'),
  ];
  @override
  Future<List<FolderNode>> tree(String rootId) async => [...nodes];
  @override
  Future<String> createFolder(String parentId, String name) async {
    final parent = nodes.firstWhere((n) => n.id == parentId);
    nodes.add(FolderNode('n${nodes.length}', [...parent.path, name]));
    stdout.writeln('NEW FOLDER ${nodes.last.path}');
    return nodes.last.id;
  }

  @override
  Future<Set<String>> fileNames(String folderId) async => files[folderId] ?? {};
  @override
  Future<String> newId() async => '${DateTime.now().microsecondsSinceEpoch}';
  @override
  Future<void> upload(String id, String folderId, String name, File file) async => (files[folderId] ??= {}).add(name);
}
