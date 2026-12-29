import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Account-scoped, encrypted snapshot of public feed metadata for read-only
/// offline browsing. Never stores messages, tokens, private posts or mutations.
class OfflineFeedCache {
  OfflineFeedCache({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _latestKey = 'testagram.offline.feed.latest.v1';
  static const _activeKey = 'testagram.offline.feed.active-account.v1';
  static const _prefix = 'testagram.offline.feed.account.v1.';
  static const _maxBytes = 220 * 1024;
  static const _maxEntries = 40;
  static const _maxAge = Duration(days: 7);

  String _key(String accountId) =>
      '$_prefix${base64Url.encode(utf8.encode(accountId)).replaceAll('=', '')}';

  String? _safePublicHttps(dynamic value) {
    final uri = Uri.tryParse((value ?? '').toString().trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasPort || uri.hasFragment) return null;
    final host = uri.host.toLowerCase();
    if (host == 'localhost' || host.endsWith('.local') ||
        host.endsWith('.localhost') || host.endsWith('.internal') ||
        RegExp(r'^\\d{1,3}(?:\\.\\d{1,3}){3}
  Map<String, dynamic> _publicBloggerEntry(Map<String, dynamic> row) {
    final author = row['author'];
    final authorName = author is List && author.isNotEmpty && author.first is Map
        ? (author.first as Map)['name'] : null;
    final rawContent = row['content'];
    final content = rawContent is Map ? (rawContent[r'$t'] ?? '').toString() : (rawContent ?? '').toString();
    final safeContent = content
        .replaceAll(RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ');
    final links = row['link'];
    final safeLinks = links is List
        ? links.whereType<Map>().where((item) => item['rel'] == 'alternate' &&
            _safePublicHttps(item['href']) != null)
            .take(1).map((item) => {'rel': 'alternate', 'href': _safePublicHttps(item['href'])}).toList()
        : const [];
    return {
      'id': row['id'],
      'title': row['title'],
      'content': safeContent,
      'published': row['published'],
      'author': authorName == null ? const [] : [{'name': authorName}],
      'link': safeLinks,
      r'media$thumbnail': row[r'media$thumbnail'],
    };
  }

  Map<String, dynamic> _publicFederatedEntry(Map<String, dynamic> row) {
    final attachments = row['attachments'];
    final safeAttachments = attachments is List
        ? attachments.whereType<Map>().where((item) {
            final safeUrl = _safePublicHttps(item['url']);
            return safeUrl != null;
          }).take(4).map((item) => {
            'type': item['type'],
            'mediaType': item['mediaType'],
            'url': _safePublicHttps(item['url']),
            'name': _boundedText(item['name'], max: 512),
          }).toList()
        : const [];
    return {
      'objectId': row['objectId'],
      'url': _safePublicHttps(row['url']),
      'actorUrl': _safePublicHttps(row['actorUrl']),
      'author': _boundedText(row['author'], max: 256),
      'handle': _boundedText(row['handle'], max: 128),
      'title': _boundedText(row['title'], max: 512),
      'published': _boundedText(row['published'], max: 64),
      'attachments': safeAttachments,
      'likes': _boundedCount(row['likes']),
      'replies': _boundedCount(row['replies']),
      'boosted': row['boosted'] == true,
      'liked': row['liked'] == true,
    };
  }


  Map<String, dynamic> _publicVideoEntry(Map<String, dynamic> row) {
    final rawType = (row['mediaType'] ?? '').toString().toLowerCase();
    final mediaType = RegExp(r'^(video|audio)/[a-z0-9.+-]{1,64}
    required String accountId,
    required List<Map<String, dynamic>> blogger,
    required List<Map<String, dynamic>> federated,
    required List<Map<String, dynamic>> videos,
  }) async {
    final id = accountId.trim();
    if (id.isEmpty) return;
    final payload = <String, dynamic>{
      'version': 1,
      'accountId': id,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'blogger': blogger.take(_maxEntries).map(_publicBloggerEntry).toList(),
      'federated': federated.take(_maxEntries).map(_publicFederatedEntry).toList(),
      'videos': videos.take(_maxEntries).map(_publicVideoEntry).toList(),
    };
    final encoded = jsonEncode(payload);
    if (utf8.encode(encoded).length > _maxBytes) {
      // Retry with smaller post counts before declining to persist the snapshot.
      payload['blogger'] = (payload['blogger'] as List).take(15).toList();
      payload['federated'] = (payload['federated'] as List).take(10).toList();
      payload['videos'] = (payload['videos'] as List).take(10).toList();
    }
    final compact = jsonEncode(payload);
    if (utf8.encode(compact).length > _maxBytes) return;
    await _storage.write(key: _key(id), value: compact);
    await _storage.write(key: _latestKey, value: id);
    await _storage.write(key: _activeKey, value: id);
  }

  Future<String?> readActiveAccountId() async {
    final id = await _storage.read(key: _activeKey);
    return id == null || id.isEmpty ? null : id;
  }

  Future<Map<String, dynamic>?> readLatest({String? expectedAccountId}) async {
    // Prefer the explicitly authenticated account's snapshot. The global
    // latest pointer is only a fallback for startup before identity is known;
    // it must never hide another account's independently cached feed.
    final expected = expectedAccountId?.trim() ?? '';
    final id = expected.isNotEmpty
        ? expected
        : await _storage.read(key: _latestKey);
    if (id == null || id.isEmpty) return null;
    final raw = await _storage.read(key: _key(id));
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['version'] != 1 || value['accountId'] != id) return null;
      final savedAt = DateTime.tryParse((value['savedAt'] ?? '').toString());
      if (savedAt == null || DateTime.now().toUtc().difference(savedAt.toUtc()) > _maxAge) return null;
      return Map<String, dynamic>.from(value);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLatest() async {
    await _storage.delete(key: _latestKey);
    await _storage.delete(key: _activeKey);
  }
}
).hasMatch(host) ||
        host.contains(':')) return null;
    return uri.toString();
  }

  String _boundedText(dynamic value, {int max = 2048}) =>
      (value ?? '').toString().replaceAll(RegExp(r'[\\u0000-\\u001F]'), ' ').trim().substring(
        0,
        (value ?? '').toString().replaceAll(RegExp(r'[\\u0000-\\u001F]'), ' ').trim().length.clamp(0, max),
      );

  int _boundedCount(dynamic value) {
    final count = value is num ? value.toInt() : int.tryParse((value ?? '').toString()) ?? 0;
    return count.clamp(0, 100000000);
  }

  Map<String, dynamic> _publicBloggerEntry(Map<String, dynamic> row) {
    final author = row['author'];
    final authorName = author is List && author.isNotEmpty && author.first is Map
        ? (author.first as Map)['name'] : null;
    final rawContent = row['content'];
    final content = rawContent is Map ? (rawContent[r'$t'] ?? '').toString() : (rawContent ?? '').toString();
    final safeContent = content
        .replaceAll(RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ');
    final links = row['link'];
    final safeLinks = links is List
        ? links.whereType<Map>().where((item) => item['rel'] == 'alternate' &&
            Uri.tryParse((item['href'] ?? '').toString())?.scheme == 'https')
            .take(1).map((item) => {'rel': 'alternate', 'href': item['href']}).toList()
        : const [];
    return {
      'id': row['id'],
      'title': row['title'],
      'content': safeContent,
      'published': row['published'],
      'author': authorName == null ? const [] : [{'name': authorName}],
      'link': safeLinks,
      r'media$thumbnail': row[r'media$thumbnail'],
    };
  }

  Map<String, dynamic> _publicFederatedEntry(Map<String, dynamic> row) {
    final attachments = row['attachments'];
    final safeAttachments = attachments is List
        ? attachments.whereType<Map>().where((item) {
            final uri = Uri.tryParse((item['url'] ?? '').toString());
            return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
                uri.userInfo.isEmpty && !uri.hasFragment;
          }).take(4).map((item) => {
            'type': item['type'],
            'mediaType': item['mediaType'],
            'url': item['url'],
            'name': item['name'],
          }).toList()
        : const [];
    return {
      'objectId': row['objectId'],
      'url': row['url'],
      'actorUrl': row['actorUrl'],
      'author': row['author'],
      'handle': row['handle'],
      'title': row['title'],
      'published': row['published'],
      'attachments': safeAttachments,
      'likes': row['likes'],
      'replies': row['replies'],
      'boosted': row['boosted'],
      'liked': row['liked'],
    };
  }

  Future<void> save({
    required String accountId,
    required List<Map<String, dynamic>> blogger,
    required List<Map<String, dynamic>> federated,
    required List<Map<String, dynamic>> videos,
  }) async {
    final id = accountId.trim();
    if (id.isEmpty) return;
    final payload = <String, dynamic>{
      'version': 1,
      'accountId': id,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'blogger': blogger.take(_maxEntries).map(_publicBloggerEntry).toList(),
      'federated': federated.take(_maxEntries).map(_publicFederatedEntry).toList(),
      'videos': videos.take(_maxEntries).toList(),
    };
    final encoded = jsonEncode(payload);
    if (utf8.encode(encoded).length > _maxBytes) {
      // Retry with smaller post counts before declining to persist the snapshot.
      payload['blogger'] = (payload['blogger'] as List).take(15).toList();
      payload['federated'] = (payload['federated'] as List).take(10).toList();
      payload['videos'] = (payload['videos'] as List).take(10).toList();
    }
    final compact = jsonEncode(payload);
    if (utf8.encode(compact).length > _maxBytes) return;
    await _storage.write(key: _key(id), value: compact);
    await _storage.write(key: _latestKey, value: id);
    await _storage.write(key: _activeKey, value: id);
  }

  Future<String?> readActiveAccountId() async {
    final id = await _storage.read(key: _activeKey);
    return id == null || id.isEmpty ? null : id;
  }

  Future<Map<String, dynamic>?> readLatest({String? expectedAccountId}) async {
    // Prefer the explicitly authenticated account's snapshot. The global
    // latest pointer is only a fallback for startup before identity is known;
    // it must never hide another account's independently cached feed.
    final expected = expectedAccountId?.trim() ?? '';
    final id = expected.isNotEmpty
        ? expected
        : await _storage.read(key: _latestKey);
    if (id == null || id.isEmpty) return null;
    final raw = await _storage.read(key: _key(id));
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['version'] != 1 || value['accountId'] != id) return null;
      final savedAt = DateTime.tryParse((value['savedAt'] ?? '').toString());
      if (savedAt == null || DateTime.now().toUtc().difference(savedAt.toUtc()) > _maxAge) return null;
      return Map<String, dynamic>.from(value);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLatest() async {
    await _storage.delete(key: _latestKey);
    await _storage.delete(key: _activeKey);
  }
}
).hasMatch(rawType)
        ? rawType : null;
    final rawOrigin = row['origin'] == 'activitypub' ? 'activitypub' : 'blogger';
    final description = _boundedText(row['description'], max: 3000)
        .replaceAll(RegExp(r'<script\\b[^>]*>[\\s\\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style\\b[^>]*>[\\s\\S]*?</style>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]*>'), ' ');
    return {
      'postKey': _boundedText(row['postKey']),
      'title': _boundedText(row['title'], max: 512),
      'author': _boundedText(row['author'], max: 256),
      'description': description,
      'thumbnailUrl': _safePublicHttps(row['thumbnailUrl']),
      'videoUrl': _safePublicHttps(row['videoUrl']),
      'origin': rawOrigin,
      'canonicalUrl': _safePublicHttps(row['canonicalUrl']),
      'publishedAt': _boundedText(row['publishedAt'], max: 64),
      'mediaType': mediaType,
      'liked': row['liked'] == true,
      'boosted': row['boosted'] == true,
      'following': row['following'] == true,
      'likes': _boundedCount(row['likes']),
      'replies': _boundedCount(row['replies']),
      'reposts': _boundedCount(row['reposts']),
    };
  }

  Future<void> save({
    required String accountId,
    required List<Map<String, dynamic>> blogger,
    required List<Map<String, dynamic>> federated,
    required List<Map<String, dynamic>> videos,
  }) async {
    final id = accountId.trim();
    if (id.isEmpty) return;
    final payload = <String, dynamic>{
      'version': 1,
      'accountId': id,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'blogger': blogger.take(_maxEntries).map(_publicBloggerEntry).toList(),
      'federated': federated.take(_maxEntries).map(_publicFederatedEntry).toList(),
      'videos': videos.take(_maxEntries).toList(),
    };
    final encoded = jsonEncode(payload);
    if (utf8.encode(encoded).length > _maxBytes) {
      // Retry with smaller post counts before declining to persist the snapshot.
      payload['blogger'] = (payload['blogger'] as List).take(15).toList();
      payload['federated'] = (payload['federated'] as List).take(10).toList();
      payload['videos'] = (payload['videos'] as List).take(10).toList();
    }
    final compact = jsonEncode(payload);
    if (utf8.encode(compact).length > _maxBytes) return;
    await _storage.write(key: _key(id), value: compact);
    await _storage.write(key: _latestKey, value: id);
    await _storage.write(key: _activeKey, value: id);
  }

  Future<String?> readActiveAccountId() async {
    final id = await _storage.read(key: _activeKey);
    return id == null || id.isEmpty ? null : id;
  }

  Future<Map<String, dynamic>?> readLatest({String? expectedAccountId}) async {
    // Prefer the explicitly authenticated account's snapshot. The global
    // latest pointer is only a fallback for startup before identity is known;
    // it must never hide another account's independently cached feed.
    final expected = expectedAccountId?.trim() ?? '';
    final id = expected.isNotEmpty
        ? expected
        : await _storage.read(key: _latestKey);
    if (id == null || id.isEmpty) return null;
    final raw = await _storage.read(key: _key(id));
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['version'] != 1 || value['accountId'] != id) return null;
      final savedAt = DateTime.tryParse((value['savedAt'] ?? '').toString());
      if (savedAt == null || DateTime.now().toUtc().difference(savedAt.toUtc()) > _maxAge) return null;
      return Map<String, dynamic>.from(value);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLatest() async {
    await _storage.delete(key: _latestKey);
    await _storage.delete(key: _activeKey);
  }
}
).hasMatch(host) ||
        host.contains(':')) return null;
    return uri.toString();
  }

  String _boundedText(dynamic value, {int max = 2048}) =>
      (value ?? '').toString().replaceAll(RegExp(r'[\\u0000-\\u001F]'), ' ').trim().substring(
        0,
        (value ?? '').toString().replaceAll(RegExp(r'[\\u0000-\\u001F]'), ' ').trim().length.clamp(0, max),
      );

  int _boundedCount(dynamic value) {
    final count = value is num ? value.toInt() : int.tryParse((value ?? '').toString()) ?? 0;
    return count.clamp(0, 100000000);
  }

  Map<String, dynamic> _publicBloggerEntry(Map<String, dynamic> row) {
    final author = row['author'];
    final authorName = author is List && author.isNotEmpty && author.first is Map
        ? (author.first as Map)['name'] : null;
    final rawContent = row['content'];
    final content = rawContent is Map ? (rawContent[r'$t'] ?? '').toString() : (rawContent ?? '').toString();
    final safeContent = content
        .replaceAll(RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ');
    final links = row['link'];
    final safeLinks = links is List
        ? links.whereType<Map>().where((item) => item['rel'] == 'alternate' &&
            Uri.tryParse((item['href'] ?? '').toString())?.scheme == 'https')
            .take(1).map((item) => {'rel': 'alternate', 'href': item['href']}).toList()
        : const [];
    return {
      'id': row['id'],
      'title': row['title'],
      'content': safeContent,
      'published': row['published'],
      'author': authorName == null ? const [] : [{'name': authorName}],
      'link': safeLinks,
      r'media$thumbnail': row[r'media$thumbnail'],
    };
  }

  Map<String, dynamic> _publicFederatedEntry(Map<String, dynamic> row) {
    final attachments = row['attachments'];
    final safeAttachments = attachments is List
        ? attachments.whereType<Map>().where((item) {
            final uri = Uri.tryParse((item['url'] ?? '').toString());
            return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
                uri.userInfo.isEmpty && !uri.hasFragment;
          }).take(4).map((item) => {
            'type': item['type'],
            'mediaType': item['mediaType'],
            'url': item['url'],
            'name': item['name'],
          }).toList()
        : const [];
    return {
      'objectId': row['objectId'],
      'url': row['url'],
      'actorUrl': row['actorUrl'],
      'author': row['author'],
      'handle': row['handle'],
      'title': row['title'],
      'published': row['published'],
      'attachments': safeAttachments,
      'likes': row['likes'],
      'replies': row['replies'],
      'boosted': row['boosted'],
      'liked': row['liked'],
    };
  }

  Future<void> save({
    required String accountId,
    required List<Map<String, dynamic>> blogger,
    required List<Map<String, dynamic>> federated,
    required List<Map<String, dynamic>> videos,
  }) async {
    final id = accountId.trim();
    if (id.isEmpty) return;
    final payload = <String, dynamic>{
      'version': 1,
      'accountId': id,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'blogger': blogger.take(_maxEntries).map(_publicBloggerEntry).toList(),
      'federated': federated.take(_maxEntries).map(_publicFederatedEntry).toList(),
      'videos': videos.take(_maxEntries).toList(),
    };
    final encoded = jsonEncode(payload);
    if (utf8.encode(encoded).length > _maxBytes) {
      // Retry with smaller post counts before declining to persist the snapshot.
      payload['blogger'] = (payload['blogger'] as List).take(15).toList();
      payload['federated'] = (payload['federated'] as List).take(10).toList();
      payload['videos'] = (payload['videos'] as List).take(10).toList();
    }
    final compact = jsonEncode(payload);
    if (utf8.encode(compact).length > _maxBytes) return;
    await _storage.write(key: _key(id), value: compact);
    await _storage.write(key: _latestKey, value: id);
    await _storage.write(key: _activeKey, value: id);
  }

  Future<String?> readActiveAccountId() async {
    final id = await _storage.read(key: _activeKey);
    return id == null || id.isEmpty ? null : id;
  }

  Future<Map<String, dynamic>?> readLatest({String? expectedAccountId}) async {
    // Prefer the explicitly authenticated account's snapshot. The global
    // latest pointer is only a fallback for startup before identity is known;
    // it must never hide another account's independently cached feed.
    final expected = expectedAccountId?.trim() ?? '';
    final id = expected.isNotEmpty
        ? expected
        : await _storage.read(key: _latestKey);
    if (id == null || id.isEmpty) return null;
    final raw = await _storage.read(key: _key(id));
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['version'] != 1 || value['accountId'] != id) return null;
      final savedAt = DateTime.tryParse((value['savedAt'] ?? '').toString());
      if (savedAt == null || DateTime.now().toUtc().difference(savedAt.toUtc()) > _maxAge) return null;
      return Map<String, dynamic>.from(value);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLatest() async {
    await _storage.delete(key: _latestKey);
    await _storage.delete(key: _activeKey);
  }
}
