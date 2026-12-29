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
      _prefix + base64Url.encode(utf8.encode(accountId)).replaceAll('=', '');

  String? _safePublicHttps(dynamic value) {
    final uri = Uri.tryParse((value ?? '').toString().trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasPort || uri.hasFragment) {
      return null;
    }
    var host = uri.host.toLowerCase();
    while (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    const blockedSuffixes = <String>[
      '.localhost', '.local', '.internal', '.home.arpa', '.lan',
      '.test', '.invalid', '.example',
    ];
    if (host == 'localhost' || !host.contains('.') || host.contains(':') ||
        RegExp(r'^[0-9.]+
        blockedSuffixes.any(host.endsWith)) {
      return null;
    }
    return uri.toString();
  }

  String _boundedText(dynamic value, {int max = 2048}) {
    final normalized = (value ?? '').toString()
        .replaceAll(RegExp(r'[\u0000-\u001F]'), ' ')
        .trim();
    final end = normalized.length < max ? normalized.length : max;
    return normalized.substring(0, end);
  }

  int _boundedCount(dynamic value) {
    final count = value is num ? value.toInt() : int.tryParse((value ?? '').toString()) ?? 0;
    return count.clamp(0, 100000000).toInt();
  }

  String _plainText(dynamic value, {int max = 3000}) =>
      _boundedText(value, max: max)
          .replaceAll(RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  Map<String, dynamic> _publicBloggerEntry(Map<String, dynamic> row) {
    final author = row['author'];
    final authorName = author is List && author.isNotEmpty && author.first is Map
        ? (author.first as Map)['name'] : null;
    final rawContent = row['content'];
    final content = rawContent is Map
        ? (rawContent[r'$t'] ?? '').toString()
        : (rawContent ?? '').toString();
    final links = row['link'];
    final safeLinks = links is List
        ? links.whereType<Map>().where((item) =>
            item['rel'] == 'alternate' && _safePublicHttps(item['href']) != null)
            .take(1).map((item) => {
              'rel': 'alternate',
              'href': _safePublicHttps(item['href']),
            }).toList()
        : const [];
    final thumbnail = row[r'media$thumbnail'];
    final thumbnailUrl = thumbnail is Map
        ? _safePublicHttps(thumbnail['url'])
        : null;
    return {
      'id': _boundedText(row['id'], max: 512),
      'title': _plainText(row['title'], max: 512),
      'content': _plainText(content),
      'published': _boundedText(row['published'], max: 64),
      'author': authorName == null
          ? const []
          : [{'name': _boundedText(authorName, max: 256)}],
      'link': safeLinks,
      r'media$thumbnail': thumbnailUrl == null ? null : {'url': thumbnailUrl},
    };
  }

  Map<String, dynamic> _publicFederatedEntry(Map<String, dynamic> row) {
    final attachments = row['attachments'];
    final safeAttachments = attachments is List
        ? attachments.whereType<Map>().where((item) =>
            _safePublicHttps(item['url']) != null).take(4).map((item) => {
              'type': _boundedText(item['type'], max: 32),
              'mediaType': _boundedText(item['mediaType'], max: 128),
              'url': _safePublicHttps(item['url']),
              'name': _boundedText(item['name'], max: 512),
            }).toList()
        : const [];
    return {
      'objectId': _boundedText(row['objectId'], max: 2048),
      'url': _safePublicHttps(row['url']),
      'actorUrl': _safePublicHttps(row['actorUrl']),
      'author': _boundedText(row['author'], max: 256),
      'handle': _boundedText(row['handle'], max: 128),
      'title': _plainText(row['title'], max: 512),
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
    final mediaType = RegExp(r'^(video|audio)/[a-z0-9.+-]{1,64}$').hasMatch(rawType)
        ? rawType : null;
    final origin = row['origin'] == 'activitypub' ? 'activitypub' : 'blogger';
    return {
      'postKey': _boundedText(row['postKey']),
      'title': _plainText(row['title'], max: 512),
      'author': _boundedText(row['author'], max: 256),
      'description': _plainText(row['description']),
      'thumbnailUrl': _safePublicHttps(row['thumbnailUrl']),
      'videoUrl': _safePublicHttps(row['videoUrl']),
      'origin': origin,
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
      'videos': videos.take(_maxEntries).map(_publicVideoEntry).toList(),
    };
    if (utf8.encode(jsonEncode(payload)).length > _maxBytes) {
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
    final expected = expectedAccountId?.trim() ?? '';
    final id = expected.isNotEmpty ? expected : await _storage.read(key: _latestKey);
    if (id == null || id.isEmpty) return null;
    final raw = await _storage.read(key: _key(id));
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['version'] != 1 || value['accountId'] != id) return null;
      final savedAt = DateTime.tryParse((value['savedAt'] ?? '').toString());
      if (savedAt == null) return null;
      final age = DateTime.now().toUtc().difference(savedAt.toUtc());
      if (age.isNegative || age > _maxAge) return null;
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
        blockedSuffixes.any(host.endsWith)) {
      return null;
    }
    return uri.toString();
  }

  String _boundedText(dynamic value, {int max = 2048}) {
    final normalized = (value ?? '').toString()
        .replaceAll(RegExp(r'[\u0000-\u001F]'), ' ')
        .trim();
    final end = normalized.length < max ? normalized.length : max;
    return normalized.substring(0, end);
  }

  int _boundedCount(dynamic value) {
    final count = value is num ? value.toInt() : int.tryParse((value ?? '').toString()) ?? 0;
    return count.clamp(0, 100000000).toInt();
  }

  String _plainText(dynamic value, {int max = 3000}) =>
      _boundedText(value, max: max)
          .replaceAll(RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  Map<String, dynamic> _publicBloggerEntry(Map<String, dynamic> row) {
    final author = row['author'];
    final authorName = author is List && author.isNotEmpty && author.first is Map
        ? (author.first as Map)['name'] : null;
    final rawContent = row['content'];
    final content = rawContent is Map
        ? (rawContent[r'$t'] ?? '').toString()
        : (rawContent ?? '').toString();
    final links = row['link'];
    final safeLinks = links is List
        ? links.whereType<Map>().where((item) =>
            item['rel'] == 'alternate' && _safePublicHttps(item['href']) != null)
            .take(1).map((item) => {
              'rel': 'alternate',
              'href': _safePublicHttps(item['href']),
            }).toList()
        : const [];
    final thumbnail = row[r'media$thumbnail'];
    final thumbnailUrl = thumbnail is Map
        ? _safePublicHttps(thumbnail['url'])
        : null;
    return {
      'id': _boundedText(row['id'], max: 512),
      'title': _plainText(row['title'], max: 512),
      'content': _plainText(content),
      'published': _boundedText(row['published'], max: 64),
      'author': authorName == null
          ? const []
          : [{'name': _boundedText(authorName, max: 256)}],
      'link': safeLinks,
      r'media$thumbnail': thumbnailUrl == null ? null : {'url': thumbnailUrl},
    };
  }

  Map<String, dynamic> _publicFederatedEntry(Map<String, dynamic> row) {
    final attachments = row['attachments'];
    final safeAttachments = attachments is List
        ? attachments.whereType<Map>().where((item) =>
            _safePublicHttps(item['url']) != null).take(4).map((item) => {
              'type': _boundedText(item['type'], max: 32),
              'mediaType': _boundedText(item['mediaType'], max: 128),
              'url': _safePublicHttps(item['url']),
              'name': _boundedText(item['name'], max: 512),
            }).toList()
        : const [];
    return {
      'objectId': _boundedText(row['objectId'], max: 2048),
      'url': _safePublicHttps(row['url']),
      'actorUrl': _safePublicHttps(row['actorUrl']),
      'author': _boundedText(row['author'], max: 256),
      'handle': _boundedText(row['handle'], max: 128),
      'title': _plainText(row['title'], max: 512),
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
    final mediaType = RegExp(r'^(video|audio)/[a-z0-9.+-]{1,64}$').hasMatch(rawType)
        ? rawType : null;
    final origin = row['origin'] == 'activitypub' ? 'activitypub' : 'blogger';
    return {
      'postKey': _boundedText(row['postKey']),
      'title': _plainText(row['title'], max: 512),
      'author': _boundedText(row['author'], max: 256),
      'description': _plainText(row['description']),
      'thumbnailUrl': _safePublicHttps(row['thumbnailUrl']),
      'videoUrl': _safePublicHttps(row['videoUrl']),
      'origin': origin,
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
      'videos': videos.take(_maxEntries).map(_publicVideoEntry).toList(),
    };
    if (utf8.encode(jsonEncode(payload)).length > _maxBytes) {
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
    final expected = expectedAccountId?.trim() ?? '';
    final id = expected.isNotEmpty ? expected : await _storage.read(key: _latestKey);
    if (id == null || id.isEmpty) return null;
    final raw = await _storage.read(key: _key(id));
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['version'] != 1 || value['accountId'] != id) return null;
      final savedAt = DateTime.tryParse((value['savedAt'] ?? '').toString());
      if (savedAt == null) return null;
      final age = DateTime.now().toUtc().difference(savedAt.toUtc());
      if (age.isNegative || age > _maxAge) return null;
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
