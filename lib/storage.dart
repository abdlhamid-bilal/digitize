import 'dart:io';

/// A folder in the picker.
class Folder {
  const Folder(this.id, this.name, {this.writable = true});
  final String id, name;
  final bool writable;
}

/// A subfolder of the main folder, with a few file names as examples.
class FolderNode {
  FolderNode(this.id, this.path);
  final String id;
  final List<String> path;
  final List<String> examples = [];
}

/// Where documents are filed. Its own layer, so that Drive access with limited
/// permissions or another service can be added later.
abstract class DocumentStorage {
  Future<void> signIn();
  Future<void> signOut();

  /// Folders to browse; `null` = top level.
  Future<List<Folder>> browse(String? parentId);

  Future<List<FolderNode>> tree(String rootId);
  Future<String> createFolder(String parentId, String name);
  Future<Set<String>> fileNames(String folderId);

  /// ID in advance, so that a repeated upload does not create a second file.
  Future<String> newId();
  Future<void> upload(String id, String folderId, String name, File file);
}
