import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Explicitly saved, public media stored in the app-private device directory.
/// The single device-wide budget is 2 GiB across all signed-in accounts.
class OfflineContentStore {
  OfflineContentStore({
    http.Client? client,
    this._directoryProvider,
    this.deviceBudgetBytes = maxDeviceBytes,
    this.itemLimitBytes = maxItemBytes,
  }) : _client = client ?? http.Client() {
    if (deviceBudgetBytes <= 0 || itemLimitBytes <= 0) {
      throw ArgumentError('Offline storage limits must be positive.');
    }
  }

  final http.Client _client;
  final Future<Directory> Function()? _directoryProvider;
  final int deviceBudgetBytes;
  final int itemLimitBytes;
  static const int maxDeviceBytes = 2 * 1024 * 1024 * 1024;
  static const int maxItemBytes = 512 * 1024 * 1024;
  static const String _indexName = 'index-v1.json';

  Future<Directory>? _rootFuture;
  Future<void> _tail = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        result.complete(await action());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<Directory> _root() => _rootFuture ??= _createRoot();

  Future<Directory> _createRoot() async {
    final support = await (_directoryProvider?.call() ?? getApplicationSupportDirectory());
    final root = Directory('${support.path}/blueski-offline-content-v1');
    if (!await root.exists()) await root.create(recursive: true);
    await for (final entity in root.list()) {
      if (entity is File && entity.path.endsWith('.part')) {
        try { await entity.delete(); } catch (_) {}
      }
    }
    return root;
  }

  String _accountKey(String accountId) =>
      sha256.convert(utf8.encode(accountId.trim())).toString();

  String _assetKey(String accountId, Uri uri) =>
      sha256.convert(utf8.encode('${_accountKey(accountId)}|$uri')).toString();

  Future<File> _indexFile() async => File('${(await _root()).path}/$_indexName');

  Future<List<Map<String, dynamic>>> _readIndex() async {
    final file = await _indexFile();
    if (!await file.exists()) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded.whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where(_isValidIndexRow)
          .toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _writeIndex(List<Map<String, dynamic>> rows) async {
    final file = await _indexFile();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(rows), flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  bool _isPublicHttps(Uri uri) {
    final host = uri.host.toLowerCase();
    if (uri.scheme != 'https' || host.isEmpty || uri.userInfo.isNotEmpty ||
        uri.hasFragment || InternetAddress.tryParse(host) != null) {
      return false;
    }
    // These names are local-only, reserved for testing, or commonly routed
    // to private infrastructure. Do not fetch media from them.
    const blockedSuffixes = <String>[
      '.localhost', '.local', '.internal', '.home.arpa', '.lan',
      '.test', '.invalid', '.example',
    ];
    if (host == 'localhost' || !host.contains('.') ||
        blockedSuffixes.any(host.endsWith)) {
      return false;
    }
    return true;
  }

  bool _isValidIndexRow(Map<String, dynamic> row) {
    final key = row['key'];
    final account = row['account'];
    final filename = row['file'];
    final bytes = row['bytes'];
    final savedAt = row['savedAt'];
    final lastAccessed = row['lastAccessed'];
    final contentType = row['contentType'];
    final rawUrl = row['url'];
    if (key is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(key) ||
        account is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(account) ||
        filename is! String ||
        !RegExp('^' + RegExp.escape(key) + r'\.(?:webm|mp4|mp3|ogg|png|webp|gif|jpg|media)$').hasMatch(filename) ||
        bytes is! int || bytes < 0 || bytes > itemLimitBytes ||
        savedAt is! int || lastAccessed is! int ||
        contentType is! String ||
        !(contentType.startsWith('image/') || contentType.startsWith('video/') ||
          contentType.startsWith('audio/')) ||
        rawUrl is! String) {
      return false;
    }
    final uri = Uri.tryParse(rawUrl);
    return uri != null && _isPublicHttps(uri);
  }
  /// Downloads an explicitly selected public asset. Authenticated/private
  /// endpoints are deliberately not supported by this store.
  Future<String> savePublicMedia({
    required String accountId,
    required String url,
  }) => _serialized(() async {
    final id = accountId.trim();
    final uri = Uri.tryParse(url.trim());
    if (id.isEmpty || uri == null || !_isPublicHttps(uri)) {
      throw ArgumentError('Only public HTTPS media can be saved offline.');
    }
    final key = _assetKey(id, uri);
    final rows = await _readIndex();
    final existing = rows.where((row) => row['key'] == key).firstOrNull;
    if (existing != null) {
      final existingFile = File('${(await _root()).path}/${existing['file']}');
      if (await existingFile.exists()) {
        existing['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
        await _writeIndex(rows);
        return existingFile.path;
      }
      rows.removeWhere((row) => row['key'] == key);
    }

    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(request);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException('Media download returned HTTP ${response.statusCode}.');
    }
    final finalUri = response.request?.url ?? uri;
    if (!_isPublicHttps(finalUri)) {
      await response.stream.drain<void>();
      throw const HttpException('Media redirected outside public HTTPS.');
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (!(contentType.startsWith('image/') || contentType.startsWith('video/') ||
        contentType.startsWith('audio/'))) {
      await response.stream.drain<void>();
      throw const HttpException('Only image, video and audio media can be saved.');
    }
    final declared = int.tryParse(response.headers['content-length'] ?? '') ?? response.contentLength;
    if (declared != null && declared > itemLimitBytes) {
      await response.stream.drain<void>();
      throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
    }

    final root = await _root();
    final extension = _extensionFor(contentType);
    final filename = '$key$extension';
    final temporary = File('${root.path}/$filename.part');
    final destination = File('${root.path}/$filename');
    final sink = temporary.openWrite();
    var written = 0;
    try {
      await for (final chunk in response.stream) {
        written += chunk.length;
        if (written > itemLimitBytes) {
          throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (declared != null && declared >= 0 && written != declared) {
        throw const HttpException('Downloaded media size did not match its response.');
      }
      await _makeRoom(rows, written);
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      rows.add({
        'key': key,
        'account': _accountKey(id),
        'url': uri.toString(),
        'file': filename,
        'bytes': written,
        'contentType': contentType.split(';').first,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
      });
      await _writeIndex(rows);
      return destination.path;
    } catch (_) {
      await sink.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  });

  String _extensionFor(String contentType) {
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('mp4')) return '.mp4';
    if (contentType.contains('mpeg')) return '.mp3';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    if (contentType.contains('jpeg')) return '.jpg';
    return '.media';
  }

  Future<void> _makeRoom(List<Map<String, dynamic>> rows, int incoming) async {
    if (incoming > deviceBudgetBytes) {
      throw HttpException('Media exceeds the $deviceBudgetBytes byte device offline budget.');
    }
    final root = await _root();
    for (final row in List<Map<String, dynamic>>.from(rows)) {
      final file = File('${root.path}/${row['file']}');
      if (!await file.exists() || await file.length() != row['bytes']) {
        rows.remove(row);
        if (await file.exists()) await file.delete();
      }
    }
    var used = rows.fold<int>(0, (sum, row) => sum + (row['bytes'] as int));
    rows.sort((a, b) => (a['lastAccessed'] as int).compareTo(b['lastAccessed'] as int));
    while (used + incoming > deviceBudgetBytes && rows.isNotEmpty) {
      final victim = rows.removeAt(0);
      final file = File('${root.path}/${victim['file']}');
      if (await file.exists()) await file.delete();
      used -= victim['bytes'] as int;
    }
    if (used + incoming > deviceBudgetBytes) {
      throw const FileSystemException('Unable to free enough space for offline media.');
    }
  }

  Future<String?> findSavedPath({required String accountId, required String url}) =>
      _serialized(() async {
        final uri = Uri.tryParse(url.trim());
        if (accountId.trim().isEmpty || uri == null || !_isPublicHttps(uri)) return null;
        final key = _assetKey(accountId, uri);
        final rows = await _readIndex();
        for (final row in rows.where((item) =>
            item['key'] == key && item['account'] == _accountKey(accountId))) {
          final file = File('${(await _root()).path}/${row['file']}');
          if (await file.exists()) {
            row['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
            await _writeIndex(rows);
            return file.path;
          }
        }
        return null;
      });

  Future<int> usedBytes() => _serialized(() async {
    final rows = await _readIndex();
    final root = await _root();
    final validRows = <Map<String, dynamic>>[];
    var used = 0;
    for (final row in rows) {
      final file = File('${root.path}/${row['file']}');
      if (!await file.exists()) continue;
      final actualBytes = await file.length();
      if (actualBytes != row['bytes']) {
        await file.delete();
        continue;
      }
      validRows.add(row);
      used += actualBytes;
    }
    if (validRows.length != rows.length) await _writeIndex(validRows);
    final referenced = validRows.map((row) => row['file'] as String).toSet();
    final mediaName = RegExp(r'^[a-f0-9]{64}\\.(?:webm|mp4|mp3|ogg|png|webp|gif|jpg|media)

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
).hasMatch(key) ||
        account is! String || !RegExp(r'^[a-f0-9]{64}

  /// Downloads an explicitly selected public asset. Authenticated/private
  /// endpoints are deliberately not supported by this store.
  Future<String> savePublicMedia({
    required String accountId,
    required String url,
  }) => _serialized(() async {
    final id = accountId.trim();
    final uri = Uri.tryParse(url.trim());
    if (id.isEmpty || uri == null || !_isPublicHttps(uri)) {
      throw ArgumentError('Only public HTTPS media can be saved offline.');
    }
    final key = _assetKey(id, uri);
    final rows = await _readIndex();
    final existing = rows.where((row) => row['key'] == key).firstOrNull;
    if (existing != null) {
      final existingFile = File('${(await _root()).path}/${existing['file']}');
      if (await existingFile.exists()) {
        existing['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
        await _writeIndex(rows);
        return existingFile.path;
      }
      rows.removeWhere((row) => row['key'] == key);
    }

    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(request);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException('Media download returned HTTP ${response.statusCode}.');
    }
    final finalUri = response.request?.url ?? uri;
    if (!_isPublicHttps(finalUri)) {
      await response.stream.drain<void>();
      throw const HttpException('Media redirected outside public HTTPS.');
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (!(contentType.startsWith('image/') || contentType.startsWith('video/') ||
        contentType.startsWith('audio/'))) {
      await response.stream.drain<void>();
      throw const HttpException('Only image, video and audio media can be saved.');
    }
    final declared = int.tryParse(response.headers['content-length'] ?? '') ?? response.contentLength;
    if (declared != null && declared > itemLimitBytes) {
      await response.stream.drain<void>();
      throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
    }

    final root = await _root();
    final extension = _extensionFor(contentType);
    final filename = '$key$extension';
    final temporary = File('${root.path}/$filename.part');
    final destination = File('${root.path}/$filename');
    final sink = temporary.openWrite();
    var written = 0;
    try {
      await for (final chunk in response.stream) {
        written += chunk.length;
        if (written > itemLimitBytes) {
          throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (declared != null && declared >= 0 && written != declared) {
        throw const HttpException('Downloaded media size did not match its response.');
      }
      await _makeRoom(rows, written);
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      rows.add({
        'key': key,
        'account': _accountKey(id),
        'url': uri.toString(),
        'file': filename,
        'bytes': written,
        'contentType': contentType.split(';').first,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
      });
      await _writeIndex(rows);
      return destination.path;
    } catch (_) {
      await sink.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  });

  String _extensionFor(String contentType) {
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('mp4')) return '.mp4';
    if (contentType.contains('mpeg')) return '.mp3';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    if (contentType.contains('jpeg')) return '.jpg';
    return '.media';
  }

  Future<void> _makeRoom(List<Map<String, dynamic>> rows, int incoming) async {
    if (incoming > deviceBudgetBytes) {
      throw HttpException('Media exceeds the $deviceBudgetBytes byte device offline budget.');
    }
    var used = rows.fold<int>(0, (sum, row) => sum + (row['bytes'] as int));
    final root = await _root();
    rows.sort((a, b) => (a['lastAccessed'] as int).compareTo(b['lastAccessed'] as int));
    while (used + incoming > deviceBudgetBytes && rows.isNotEmpty) {
      final victim = rows.removeAt(0);
      final file = File('${root.path}/${victim['file']}');
      if (await file.exists()) await file.delete();
      used -= victim['bytes'] as int;
    }
    if (used + incoming > deviceBudgetBytes) {
      throw const FileSystemException('Unable to free enough space for offline media.');
    }
  }

  Future<String?> findSavedPath({required String accountId, required String url}) =>
      _serialized(() async {
        final uri = Uri.tryParse(url.trim());
        if (accountId.trim().isEmpty || uri == null || !_isPublicHttps(uri)) return null;
        final key = _assetKey(accountId, uri);
        final rows = await _readIndex();
        for (final row in rows.where((item) =>
            item['key'] == key && item['account'] == _accountKey(accountId))) {
          final file = File('${(await _root()).path}/${row['file']}');
          if (await file.exists()) {
            row['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
            await _writeIndex(rows);
            return file.path;
          }
        }
        return null;
      });

  Future<int> usedBytes() => _serialized(() async => (await _readIndex()).fold<int>(
      0, (sum, row) => sum + (row['bytes'] as int)));

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
).hasMatch(account) ||
        filename is! String ||
        !RegExp('^\${RegExp.escape(key)}\\.(?:webm|mp4|mp3|ogg|png|webp|gif|jpg|media)

  /// Downloads an explicitly selected public asset. Authenticated/private
  /// endpoints are deliberately not supported by this store.
  Future<String> savePublicMedia({
    required String accountId,
    required String url,
  }) => _serialized(() async {
    final id = accountId.trim();
    final uri = Uri.tryParse(url.trim());
    if (id.isEmpty || uri == null || !_isPublicHttps(uri)) {
      throw ArgumentError('Only public HTTPS media can be saved offline.');
    }
    final key = _assetKey(id, uri);
    final rows = await _readIndex();
    final existing = rows.where((row) => row['key'] == key).firstOrNull;
    if (existing != null) {
      final existingFile = File('${(await _root()).path}/${existing['file']}');
      if (await existingFile.exists()) {
        existing['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
        await _writeIndex(rows);
        return existingFile.path;
      }
      rows.removeWhere((row) => row['key'] == key);
    }

    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(request);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException('Media download returned HTTP ${response.statusCode}.');
    }
    final finalUri = response.request?.url ?? uri;
    if (!_isPublicHttps(finalUri)) {
      await response.stream.drain<void>();
      throw const HttpException('Media redirected outside public HTTPS.');
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (!(contentType.startsWith('image/') || contentType.startsWith('video/') ||
        contentType.startsWith('audio/'))) {
      await response.stream.drain<void>();
      throw const HttpException('Only image, video and audio media can be saved.');
    }
    final declared = int.tryParse(response.headers['content-length'] ?? '') ?? response.contentLength;
    if (declared != null && declared > itemLimitBytes) {
      await response.stream.drain<void>();
      throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
    }

    final root = await _root();
    final extension = _extensionFor(contentType);
    final filename = '$key$extension';
    final temporary = File('${root.path}/$filename.part');
    final destination = File('${root.path}/$filename');
    final sink = temporary.openWrite();
    var written = 0;
    try {
      await for (final chunk in response.stream) {
        written += chunk.length;
        if (written > itemLimitBytes) {
          throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (declared != null && declared >= 0 && written != declared) {
        throw const HttpException('Downloaded media size did not match its response.');
      }
      await _makeRoom(rows, written);
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      rows.add({
        'key': key,
        'account': _accountKey(id),
        'url': uri.toString(),
        'file': filename,
        'bytes': written,
        'contentType': contentType.split(';').first,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
      });
      await _writeIndex(rows);
      return destination.path;
    } catch (_) {
      await sink.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  });

  String _extensionFor(String contentType) {
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('mp4')) return '.mp4';
    if (contentType.contains('mpeg')) return '.mp3';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    if (contentType.contains('jpeg')) return '.jpg';
    return '.media';
  }

  Future<void> _makeRoom(List<Map<String, dynamic>> rows, int incoming) async {
    if (incoming > deviceBudgetBytes) {
      throw HttpException('Media exceeds the $deviceBudgetBytes byte device offline budget.');
    }
    var used = rows.fold<int>(0, (sum, row) => sum + (row['bytes'] as int));
    final root = await _root();
    rows.sort((a, b) => (a['lastAccessed'] as int).compareTo(b['lastAccessed'] as int));
    while (used + incoming > deviceBudgetBytes && rows.isNotEmpty) {
      final victim = rows.removeAt(0);
      final file = File('${root.path}/${victim['file']}');
      if (await file.exists()) await file.delete();
      used -= victim['bytes'] as int;
    }
    if (used + incoming > deviceBudgetBytes) {
      throw const FileSystemException('Unable to free enough space for offline media.');
    }
  }

  Future<String?> findSavedPath({required String accountId, required String url}) =>
      _serialized(() async {
        final uri = Uri.tryParse(url.trim());
        if (accountId.trim().isEmpty || uri == null || !_isPublicHttps(uri)) return null;
        final key = _assetKey(accountId, uri);
        final rows = await _readIndex();
        for (final row in rows.where((item) =>
            item['key'] == key && item['account'] == _accountKey(accountId))) {
          final file = File('${(await _root()).path}/${row['file']}');
          if (await file.exists()) {
            row['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
            await _writeIndex(rows);
            return file.path;
          }
        }
        return null;
      });

  Future<int> usedBytes() => _serialized(() async => (await _readIndex()).fold<int>(
      0, (sum, row) => sum + (row['bytes'] as int)));

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
)
            .hasMatch(filename) ||
        bytes is! int || bytes < 0 || bytes > itemLimitBytes ||
        savedAt is! int || lastAccessed is! int ||
        contentType is! String ||
        !(contentType.startsWith('image/') || contentType.startsWith('video/') ||
          contentType.startsWith('audio/')) ||
        rawUrl is! String) {
      return false;
    }
    final uri = Uri.tryParse(rawUrl);
    return uri != null && _isPublicHttps(uri);
  }

  /// Downloads an explicitly selected public asset. Authenticated/private
  /// endpoints are deliberately not supported by this store.
  Future<String> savePublicMedia({
    required String accountId,
    required String url,
  }) => _serialized(() async {
    final id = accountId.trim();
    final uri = Uri.tryParse(url.trim());
    if (id.isEmpty || uri == null || !_isPublicHttps(uri)) {
      throw ArgumentError('Only public HTTPS media can be saved offline.');
    }
    final key = _assetKey(id, uri);
    final rows = await _readIndex();
    final existing = rows.where((row) => row['key'] == key).firstOrNull;
    if (existing != null) {
      final existingFile = File('${(await _root()).path}/${existing['file']}');
      if (await existingFile.exists()) {
        existing['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
        await _writeIndex(rows);
        return existingFile.path;
      }
      rows.removeWhere((row) => row['key'] == key);
    }

    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(request);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException('Media download returned HTTP ${response.statusCode}.');
    }
    final finalUri = response.request?.url ?? uri;
    if (!_isPublicHttps(finalUri)) {
      await response.stream.drain<void>();
      throw const HttpException('Media redirected outside public HTTPS.');
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (!(contentType.startsWith('image/') || contentType.startsWith('video/') ||
        contentType.startsWith('audio/'))) {
      await response.stream.drain<void>();
      throw const HttpException('Only image, video and audio media can be saved.');
    }
    final declared = int.tryParse(response.headers['content-length'] ?? '') ?? response.contentLength;
    if (declared != null && declared > itemLimitBytes) {
      await response.stream.drain<void>();
      throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
    }

    final root = await _root();
    final extension = _extensionFor(contentType);
    final filename = '$key$extension';
    final temporary = File('${root.path}/$filename.part');
    final destination = File('${root.path}/$filename');
    final sink = temporary.openWrite();
    var written = 0;
    try {
      await for (final chunk in response.stream) {
        written += chunk.length;
        if (written > itemLimitBytes) {
          throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (declared != null && declared >= 0 && written != declared) {
        throw const HttpException('Downloaded media size did not match its response.');
      }
      await _makeRoom(rows, written);
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      rows.add({
        'key': key,
        'account': _accountKey(id),
        'url': uri.toString(),
        'file': filename,
        'bytes': written,
        'contentType': contentType.split(';').first,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
      });
      await _writeIndex(rows);
      return destination.path;
    } catch (_) {
      await sink.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  });

  String _extensionFor(String contentType) {
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('mp4')) return '.mp4';
    if (contentType.contains('mpeg')) return '.mp3';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    if (contentType.contains('jpeg')) return '.jpg';
    return '.media';
  }

  Future<void> _makeRoom(List<Map<String, dynamic>> rows, int incoming) async {
    if (incoming > deviceBudgetBytes) {
      throw HttpException('Media exceeds the $deviceBudgetBytes byte device offline budget.');
    }
    var used = rows.fold<int>(0, (sum, row) => sum + (row['bytes'] as int));
    final root = await _root();
    rows.sort((a, b) => (a['lastAccessed'] as int).compareTo(b['lastAccessed'] as int));
    while (used + incoming > deviceBudgetBytes && rows.isNotEmpty) {
      final victim = rows.removeAt(0);
      final file = File('${root.path}/${victim['file']}');
      if (await file.exists()) await file.delete();
      used -= victim['bytes'] as int;
    }
    if (used + incoming > deviceBudgetBytes) {
      throw const FileSystemException('Unable to free enough space for offline media.');
    }
  }

  Future<String?> findSavedPath({required String accountId, required String url}) =>
      _serialized(() async {
        final uri = Uri.tryParse(url.trim());
        if (accountId.trim().isEmpty || uri == null || !_isPublicHttps(uri)) return null;
        final key = _assetKey(accountId, uri);
        final rows = await _readIndex();
        for (final row in rows.where((item) =>
            item['key'] == key && item['account'] == _accountKey(accountId))) {
          final file = File('${(await _root()).path}/${row['file']}');
          if (await file.exists()) {
            row['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
            await _writeIndex(rows);
            return file.path;
          }
        }
        return null;
      });

  Future<int> usedBytes() => _serialized(() async => (await _readIndex()).fold<int>(
      0, (sum, row) => sum + (row['bytes'] as int)));

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
);
    await for (final entity in root.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.endsWith('.part') || name.endsWith('.tmp') ||
          (mediaName.hasMatch(name) && !referenced.contains(name))) {
        await entity.delete();
      }
    }
    return used;
  });

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
).hasMatch(key) ||
        account is! String || !RegExp(r'^[a-f0-9]{64}

  /// Downloads an explicitly selected public asset. Authenticated/private
  /// endpoints are deliberately not supported by this store.
  Future<String> savePublicMedia({
    required String accountId,
    required String url,
  }) => _serialized(() async {
    final id = accountId.trim();
    final uri = Uri.tryParse(url.trim());
    if (id.isEmpty || uri == null || !_isPublicHttps(uri)) {
      throw ArgumentError('Only public HTTPS media can be saved offline.');
    }
    final key = _assetKey(id, uri);
    final rows = await _readIndex();
    final existing = rows.where((row) => row['key'] == key).firstOrNull;
    if (existing != null) {
      final existingFile = File('${(await _root()).path}/${existing['file']}');
      if (await existingFile.exists()) {
        existing['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
        await _writeIndex(rows);
        return existingFile.path;
      }
      rows.removeWhere((row) => row['key'] == key);
    }

    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(request);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException('Media download returned HTTP ${response.statusCode}.');
    }
    final finalUri = response.request?.url ?? uri;
    if (!_isPublicHttps(finalUri)) {
      await response.stream.drain<void>();
      throw const HttpException('Media redirected outside public HTTPS.');
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (!(contentType.startsWith('image/') || contentType.startsWith('video/') ||
        contentType.startsWith('audio/'))) {
      await response.stream.drain<void>();
      throw const HttpException('Only image, video and audio media can be saved.');
    }
    final declared = int.tryParse(response.headers['content-length'] ?? '') ?? response.contentLength;
    if (declared != null && declared > itemLimitBytes) {
      await response.stream.drain<void>();
      throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
    }

    final root = await _root();
    final extension = _extensionFor(contentType);
    final filename = '$key$extension';
    final temporary = File('${root.path}/$filename.part');
    final destination = File('${root.path}/$filename');
    final sink = temporary.openWrite();
    var written = 0;
    try {
      await for (final chunk in response.stream) {
        written += chunk.length;
        if (written > itemLimitBytes) {
          throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (declared != null && declared >= 0 && written != declared) {
        throw const HttpException('Downloaded media size did not match its response.');
      }
      await _makeRoom(rows, written);
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      rows.add({
        'key': key,
        'account': _accountKey(id),
        'url': uri.toString(),
        'file': filename,
        'bytes': written,
        'contentType': contentType.split(';').first,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
      });
      await _writeIndex(rows);
      return destination.path;
    } catch (_) {
      await sink.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  });

  String _extensionFor(String contentType) {
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('mp4')) return '.mp4';
    if (contentType.contains('mpeg')) return '.mp3';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    if (contentType.contains('jpeg')) return '.jpg';
    return '.media';
  }

  Future<void> _makeRoom(List<Map<String, dynamic>> rows, int incoming) async {
    if (incoming > deviceBudgetBytes) {
      throw HttpException('Media exceeds the $deviceBudgetBytes byte device offline budget.');
    }
    var used = rows.fold<int>(0, (sum, row) => sum + (row['bytes'] as int));
    final root = await _root();
    rows.sort((a, b) => (a['lastAccessed'] as int).compareTo(b['lastAccessed'] as int));
    while (used + incoming > deviceBudgetBytes && rows.isNotEmpty) {
      final victim = rows.removeAt(0);
      final file = File('${root.path}/${victim['file']}');
      if (await file.exists()) await file.delete();
      used -= victim['bytes'] as int;
    }
    if (used + incoming > deviceBudgetBytes) {
      throw const FileSystemException('Unable to free enough space for offline media.');
    }
  }

  Future<String?> findSavedPath({required String accountId, required String url}) =>
      _serialized(() async {
        final uri = Uri.tryParse(url.trim());
        if (accountId.trim().isEmpty || uri == null || !_isPublicHttps(uri)) return null;
        final key = _assetKey(accountId, uri);
        final rows = await _readIndex();
        for (final row in rows.where((item) =>
            item['key'] == key && item['account'] == _accountKey(accountId))) {
          final file = File('${(await _root()).path}/${row['file']}');
          if (await file.exists()) {
            row['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
            await _writeIndex(rows);
            return file.path;
          }
        }
        return null;
      });

  Future<int> usedBytes() => _serialized(() async => (await _readIndex()).fold<int>(
      0, (sum, row) => sum + (row['bytes'] as int)));

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
).hasMatch(account) ||
        filename is! String ||
        !RegExp('^\${RegExp.escape(key)}\\.(?:webm|mp4|mp3|ogg|png|webp|gif|jpg|media)

  /// Downloads an explicitly selected public asset. Authenticated/private
  /// endpoints are deliberately not supported by this store.
  Future<String> savePublicMedia({
    required String accountId,
    required String url,
  }) => _serialized(() async {
    final id = accountId.trim();
    final uri = Uri.tryParse(url.trim());
    if (id.isEmpty || uri == null || !_isPublicHttps(uri)) {
      throw ArgumentError('Only public HTTPS media can be saved offline.');
    }
    final key = _assetKey(id, uri);
    final rows = await _readIndex();
    final existing = rows.where((row) => row['key'] == key).firstOrNull;
    if (existing != null) {
      final existingFile = File('${(await _root()).path}/${existing['file']}');
      if (await existingFile.exists()) {
        existing['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
        await _writeIndex(rows);
        return existingFile.path;
      }
      rows.removeWhere((row) => row['key'] == key);
    }

    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(request);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException('Media download returned HTTP ${response.statusCode}.');
    }
    final finalUri = response.request?.url ?? uri;
    if (!_isPublicHttps(finalUri)) {
      await response.stream.drain<void>();
      throw const HttpException('Media redirected outside public HTTPS.');
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (!(contentType.startsWith('image/') || contentType.startsWith('video/') ||
        contentType.startsWith('audio/'))) {
      await response.stream.drain<void>();
      throw const HttpException('Only image, video and audio media can be saved.');
    }
    final declared = int.tryParse(response.headers['content-length'] ?? '') ?? response.contentLength;
    if (declared != null && declared > itemLimitBytes) {
      await response.stream.drain<void>();
      throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
    }

    final root = await _root();
    final extension = _extensionFor(contentType);
    final filename = '$key$extension';
    final temporary = File('${root.path}/$filename.part');
    final destination = File('${root.path}/$filename');
    final sink = temporary.openWrite();
    var written = 0;
    try {
      await for (final chunk in response.stream) {
        written += chunk.length;
        if (written > itemLimitBytes) {
          throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (declared != null && declared >= 0 && written != declared) {
        throw const HttpException('Downloaded media size did not match its response.');
      }
      await _makeRoom(rows, written);
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      rows.add({
        'key': key,
        'account': _accountKey(id),
        'url': uri.toString(),
        'file': filename,
        'bytes': written,
        'contentType': contentType.split(';').first,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
      });
      await _writeIndex(rows);
      return destination.path;
    } catch (_) {
      await sink.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  });

  String _extensionFor(String contentType) {
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('mp4')) return '.mp4';
    if (contentType.contains('mpeg')) return '.mp3';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    if (contentType.contains('jpeg')) return '.jpg';
    return '.media';
  }

  Future<void> _makeRoom(List<Map<String, dynamic>> rows, int incoming) async {
    if (incoming > deviceBudgetBytes) {
      throw HttpException('Media exceeds the $deviceBudgetBytes byte device offline budget.');
    }
    var used = rows.fold<int>(0, (sum, row) => sum + (row['bytes'] as int));
    final root = await _root();
    rows.sort((a, b) => (a['lastAccessed'] as int).compareTo(b['lastAccessed'] as int));
    while (used + incoming > deviceBudgetBytes && rows.isNotEmpty) {
      final victim = rows.removeAt(0);
      final file = File('${root.path}/${victim['file']}');
      if (await file.exists()) await file.delete();
      used -= victim['bytes'] as int;
    }
    if (used + incoming > deviceBudgetBytes) {
      throw const FileSystemException('Unable to free enough space for offline media.');
    }
  }

  Future<String?> findSavedPath({required String accountId, required String url}) =>
      _serialized(() async {
        final uri = Uri.tryParse(url.trim());
        if (accountId.trim().isEmpty || uri == null || !_isPublicHttps(uri)) return null;
        final key = _assetKey(accountId, uri);
        final rows = await _readIndex();
        for (final row in rows.where((item) =>
            item['key'] == key && item['account'] == _accountKey(accountId))) {
          final file = File('${(await _root()).path}/${row['file']}');
          if (await file.exists()) {
            row['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
            await _writeIndex(rows);
            return file.path;
          }
        }
        return null;
      });

  Future<int> usedBytes() => _serialized(() async => (await _readIndex()).fold<int>(
      0, (sum, row) => sum + (row['bytes'] as int)));

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
)
            .hasMatch(filename) ||
        bytes is! int || bytes < 0 || bytes > itemLimitBytes ||
        savedAt is! int || lastAccessed is! int ||
        contentType is! String ||
        !(contentType.startsWith('image/') || contentType.startsWith('video/') ||
          contentType.startsWith('audio/')) ||
        rawUrl is! String) {
      return false;
    }
    final uri = Uri.tryParse(rawUrl);
    return uri != null && _isPublicHttps(uri);
  }

  /// Downloads an explicitly selected public asset. Authenticated/private
  /// endpoints are deliberately not supported by this store.
  Future<String> savePublicMedia({
    required String accountId,
    required String url,
  }) => _serialized(() async {
    final id = accountId.trim();
    final uri = Uri.tryParse(url.trim());
    if (id.isEmpty || uri == null || !_isPublicHttps(uri)) {
      throw ArgumentError('Only public HTTPS media can be saved offline.');
    }
    final key = _assetKey(id, uri);
    final rows = await _readIndex();
    final existing = rows.where((row) => row['key'] == key).firstOrNull;
    if (existing != null) {
      final existingFile = File('${(await _root()).path}/${existing['file']}');
      if (await existingFile.exists()) {
        existing['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
        await _writeIndex(rows);
        return existingFile.path;
      }
      rows.removeWhere((row) => row['key'] == key);
    }

    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await _client.send(request);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException('Media download returned HTTP ${response.statusCode}.');
    }
    final finalUri = response.request?.url ?? uri;
    if (!_isPublicHttps(finalUri)) {
      await response.stream.drain<void>();
      throw const HttpException('Media redirected outside public HTTPS.');
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (!(contentType.startsWith('image/') || contentType.startsWith('video/') ||
        contentType.startsWith('audio/'))) {
      await response.stream.drain<void>();
      throw const HttpException('Only image, video and audio media can be saved.');
    }
    final declared = int.tryParse(response.headers['content-length'] ?? '') ?? response.contentLength;
    if (declared != null && declared > itemLimitBytes) {
      await response.stream.drain<void>();
      throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
    }

    final root = await _root();
    final extension = _extensionFor(contentType);
    final filename = '$key$extension';
    final temporary = File('${root.path}/$filename.part');
    final destination = File('${root.path}/$filename');
    final sink = temporary.openWrite();
    var written = 0;
    try {
      await for (final chunk in response.stream) {
        written += chunk.length;
        if (written > itemLimitBytes) {
          throw HttpException('This media file exceeds the $itemLimitBytes byte per-item limit.');
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (declared != null && declared >= 0 && written != declared) {
        throw const HttpException('Downloaded media size did not match its response.');
      }
      await _makeRoom(rows, written);
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      rows.add({
        'key': key,
        'account': _accountKey(id),
        'url': uri.toString(),
        'file': filename,
        'bytes': written,
        'contentType': contentType.split(';').first,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
      });
      await _writeIndex(rows);
      return destination.path;
    } catch (_) {
      await sink.close();
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  });

  String _extensionFor(String contentType) {
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('mp4')) return '.mp4';
    if (contentType.contains('mpeg')) return '.mp3';
    if (contentType.contains('ogg')) return '.ogg';
    if (contentType.contains('png')) return '.png';
    if (contentType.contains('webp')) return '.webp';
    if (contentType.contains('gif')) return '.gif';
    if (contentType.contains('jpeg')) return '.jpg';
    return '.media';
  }

  Future<void> _makeRoom(List<Map<String, dynamic>> rows, int incoming) async {
    if (incoming > deviceBudgetBytes) {
      throw HttpException('Media exceeds the $deviceBudgetBytes byte device offline budget.');
    }
    var used = rows.fold<int>(0, (sum, row) => sum + (row['bytes'] as int));
    final root = await _root();
    rows.sort((a, b) => (a['lastAccessed'] as int).compareTo(b['lastAccessed'] as int));
    while (used + incoming > deviceBudgetBytes && rows.isNotEmpty) {
      final victim = rows.removeAt(0);
      final file = File('${root.path}/${victim['file']}');
      if (await file.exists()) await file.delete();
      used -= victim['bytes'] as int;
    }
    if (used + incoming > deviceBudgetBytes) {
      throw const FileSystemException('Unable to free enough space for offline media.');
    }
  }

  Future<String?> findSavedPath({required String accountId, required String url}) =>
      _serialized(() async {
        final uri = Uri.tryParse(url.trim());
        if (accountId.trim().isEmpty || uri == null || !_isPublicHttps(uri)) return null;
        final key = _assetKey(accountId, uri);
        final rows = await _readIndex();
        for (final row in rows.where((item) =>
            item['key'] == key && item['account'] == _accountKey(accountId))) {
          final file = File('${(await _root()).path}/${row['file']}');
          if (await file.exists()) {
            row['lastAccessed'] = DateTime.now().millisecondsSinceEpoch;
            await _writeIndex(rows);
            return file.path;
          }
        }
        return null;
      });

  Future<int> usedBytes() => _serialized(() async => (await _readIndex()).fold<int>(
      0, (sum, row) => sum + (row['bytes'] as int)));

  Future<void> removeAccount(String accountId) => _serialized(() async {
    final account = _accountKey(accountId);
    final rows = await _readIndex();
    final root = await _root();
    final removed = rows.where((row) => row['account'] == account).toList();
    for (final row in removed) {
      final file = File('${root.path}/${row['file']}');
      if (await file.exists()) await file.delete();
    }
    rows.removeWhere((row) => row['account'] == account);
    await _writeIndex(rows);
  });

  Future<void> clearAll() => _serialized(() async {
    final root = await _root();
    if (await root.exists()) {
      await for (final entity in root.list()) {
        if (entity is File) await entity.delete();
      }
    }
  });

  void dispose() => _client.close();
}
