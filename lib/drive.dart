import 'dart:io';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:googleapis/drive/v3.dart' as d;
import 'package:http/http.dart' as http;

import 'l10n.dart';
import 'models.dart';
import 'storage.dart';

const _folderMime = 'application/vnd.google-apps.folder';
const _scopes = [d.DriveApi.driveScope];

class DriveStorage implements DocumentStorage {
  DriveStorage(this.settings);
  final Settings settings;
  Future<void>? _init;

  // Google client IDs of the app, taken from config.json at build time.
  static const _serverClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');
  static const _iosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

  Future<void> _ready() => _init ??= GoogleSignIn.instance.initialize(
    clientId: _iosClientId.isEmpty ? null : _iosClientId,
    serverClientId: _serverClientId.isEmpty ? null : _serverClientId,
  );

  @override
  Future<void> signIn() async {
    if (_serverClientId.isEmpty) {
      throw AppError(tr('This build has no Google client ID.'));
    }
    try {
      await _ready();
      final user = await GoogleSignIn.instance.authenticate(scopeHint: _scopes);
      await user.authorizationClient.authorizeScopes(_scopes);
      if (settings.accountId != user.id) {
        settings.rootId = settings.rootName = null;
      }
      settings
        ..accountId = user.id
        ..accountEmail = user.email;
      await settings.save();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw AppError(tr('Sign-in cancelled.'));
      }
      throw AppError(tr('Google sign-in failed: {0}', [e.description ?? e.code.name]));
    }
  }

  @override
  Future<void> signOut() async {
    await _ready();
    await GoogleSignIn.instance.signOut();
    settings.accountId = settings.accountEmail = settings.rootId = settings.rootName = null;
    await settings.save();
  }

  /// Access token without a dialog, so it also works in the background.
  Future<String> _token() async {
    if (settings.accountId == null) throw AppError(tr('Please sign in with Google.'));
    await _ready();
    final t = await GoogleSignInPlatform.instance.clientAuthorizationTokensForScopes(
      ClientAuthorizationTokensForScopesParameters(
        request: AuthorizationRequestDetails(
          scopes: _scopes,
          userId: settings.accountId,
          email: settings.accountEmail,
          promptIfUnauthorized: false,
        ),
      ),
    );
    if (t == null) {
      throw AppError(tr('The Google sign-in has expired. Please sign in again in the settings.'));
    }
    return t.accessToken;
  }

  Future<T> _api<T>(Future<T> Function(d.DriveApi) run) async {
    for (var attempt = 0; ; attempt++) {
      final token = await _token();
      final client = _BearerClient(token);
      try {
        return await run(d.DriveApi(client));
      } on d.DetailedApiRequestError catch (e) {
        if (e.status == 401 && attempt == 0) {
          await GoogleSignInPlatform.instance.clearAuthorizationToken(
            ClearAuthorizationTokenParams(accessToken: token),
          );
          continue;
        }
        if (e.status == 409) rethrow;
        throw switch (e.status) {
          403 => AppError(tr('Google Drive denies access: {0}', [e.message])),
          404 => AppError(tr('The folder was not found in Google Drive.')),
          _ => AppError(tr('Google Drive reports an error ({0}).', [e.status]), retry: (e.status ?? 0) >= 500),
        };
      } finally {
        client.close();
      }
    }
  }

  Future<List<d.File>> _list(
    d.DriveApi api,
    String q, {
    String fields = 'id,name',
    bool all = true,
    String? orderBy = 'name_natural',
  }) async {
    final out = <d.File>[];
    String? page;
    do {
      final r = await api.files.list(
        q: '$q and trashed = false',
        pageSize: all ? 1000 : 100,
        pageToken: page,
        orderBy: orderBy,
        supportsAllDrives: true,
        includeItemsFromAllDrives: true,
        $fields: 'nextPageToken,files($fields)',
      );
      out.addAll(r.files ?? []);
      page = r.nextPageToken;
    } while (all && page != null);
    return out;
  }

  static const _shared = '#shared', _drives = '#drives';

  @override
  Future<List<Folder>> browse(String? parentId) => _api((api) async {
    if (parentId == null) {
      return [
        Folder('root', tr('My Drive')),
        Folder(_shared, tr('Shared with me'), writable: false),
        Folder(_drives, tr('Shared drives'), writable: false),
      ];
    }
    if (parentId == _drives) {
      final r = await api.drives.list(pageSize: 100);
      return [for (final f in r.drives ?? <d.Drive>[]) Folder(f.id!, f.name!)];
    }
    final where = parentId == _shared ? 'sharedWithMe = true' : "'$parentId' in parents";
    final files = await _list(
      api,
      "$where and mimeType = '$_folderMime'",
      fields: 'id,name,capabilities/canAddChildren',
    );
    return [for (final f in files) Folder(f.id!, f.name!, writable: f.capabilities?.canAddChildren ?? false)];
  });

  @override
  Future<List<FolderNode>> tree(String rootId) => _api((api) async {
    final root = FolderNode(rootId, const []);
    final nodes = {rootId: root};
    var level = [root];
    while (level.isNotEmpty && nodes.length < 500) {
      final next = <FolderNode>[];
      for (var i = 0; i < level.length; i += 30) {
        final part = level.skip(i).take(30);
        final parents = part.map((n) => "'${n.id}' in parents").join(' or ');
        final (folders, files) = await (
          _list(api, "($parents) and mimeType = '$_folderMime'", fields: 'id,name,parents'),
          _list(
            api,
            "($parents) and mimeType != '$_folderMime'",
            fields: 'name,parents',
            all: false,
            orderBy: 'modifiedTime desc',
          ),
        ).wait;
        for (final f in folders) {
          final parent = nodes[f.parents?.first];
          if (parent == null || nodes.containsKey(f.id)) continue;
          final node = FolderNode(f.id!, [...parent.path, f.name!]);
          nodes[f.id!] = node;
          next.add(node);
        }
        for (final f in files) {
          final examples = nodes[f.parents?.first]?.examples;
          if (examples != null && examples.length < 5) examples.add(f.name!);
        }
      }
      level = next;
    }
    return nodes.values.toList();
  });

  @override
  Future<String> createFolder(String parentId, String name) => _api((api) async {
    final f = await api.files.create(
      d.File(name: name, mimeType: _folderMime, parents: [parentId]),
      supportsAllDrives: true,
      $fields: 'id',
    );
    return f.id!;
  });

  @override
  Future<Set<String>> fileNames(String folderId) => _api((api) async {
    final files = await _list(api, "'$folderId' in parents", fields: 'name');
    return {for (final f in files) f.name!};
  });

  @override
  Future<String> newId() => _api((api) async => (await api.files.generateIds(count: 1)).ids!.single);

  @override
  Future<void> upload(String id, String folderId, String name, File file) => _api((api) async {
    try {
      await api.files.create(
        d.File(id: id, name: name, parents: [folderId], mimeType: 'application/pdf'),
        uploadMedia: d.Media(file.openRead(), await file.length(), contentType: 'application/pdf'),
        uploadOptions: d.ResumableUploadOptions(),
        supportsAllDrives: true,
        $fields: 'id',
      );
    } on d.DetailedApiRequestError catch (e) {
      // The ID already exists: the previous attempt did get through.
      if (e.status != 409) rethrow;
    }
  });
}

class _BearerClient extends http.BaseClient {
  _BearerClient(this.token);
  final String token;
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request..headers['Authorization'] = 'Bearer $token').timeout(const Duration(minutes: 2));

  @override
  void close() => _inner.close();
}
