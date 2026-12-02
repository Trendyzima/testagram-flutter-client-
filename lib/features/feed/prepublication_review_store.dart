import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class PrepublicationReviewRecord {
  const PrepublicationReviewRecord({
    required this.reviewId,
    required this.status,
    required this.submittedAt,
    this.postId,
    this.visibility = 'public',
  });

  final String reviewId;
  final String status;
  final DateTime submittedAt;
  final String? postId;
  final String visibility;

  Map<String, Object?> toJson() => {
        'review_id': reviewId,
        'status': status,
        'submitted_at': submittedAt.toUtc().toIso8601String(),
        'post_id': postId,
        'visibility': visibility,
      };

  static PrepublicationReviewRecord? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = (value['review_id'] ?? '').toString().toLowerCase();
    final status = (value['status'] ?? '').toString().toLowerCase();
    final submittedAt = DateTime.tryParse((value['submitted_at'] ?? '').toString());
    final rawPostId = (value['post_id'] ?? '').toString().toLowerCase();
    final postId = rawPostId.isEmpty ? null : rawPostId;
    final visibility = (value['visibility'] ?? 'public').toString().toLowerCase();
    final uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
      return null;
    }
    return PrepublicationReviewRecord(
      reviewId: id,
      status: status,
      submittedAt: submittedAt.toUtc(),
      postId: postId,
      visibility: visibility,
    );
  }
}

abstract interface class PrepublicationReviewStore {
  Future<List<PrepublicationReviewRecord>> read();
  Future<void> save(PrepublicationReviewRecord record);
  Future<void> replace(List<PrepublicationReviewRecord> records);
}

class SecurePrepublicationReviewStore implements PrepublicationReviewStore {
  SecurePrepublicationReviewStore({
    required String accountId,
    FlutterSecureStorage? storage,
  })  : accountId = accountId.toLowerCase(),
        _storage = storage ?? const FlutterSecureStorage() {
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
        .hasMatch(this.accountId)) {
      throw ArgumentError.value(accountId, 'accountId', 'A canonical account UUID is required');
    }
  }

  static const storageKeyPrefix = 'testagram.social.prepublication-reviews.v1.';
  static const maxRecords = 20;
  final String accountId;
  final FlutterSecureStorage _storage;
  String get storageKey => '$storageKeyPrefix$accountId';

  @override
  Future<List<PrepublicationReviewRecord>> read() async {
    final raw = await _storage.read(key: storageKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Stored moderation review history is invalid');
    }
    final records = <PrepublicationReviewRecord>[];
    for (final item in decoded) {
      final record = PrepublicationReviewRecord.fromJson(item);
      if (record == null) {
        throw const FormatException('Stored moderation review record is invalid');
      }
      records.add(record);
    }
    return records.take(maxRecords).toList(growable: false);
  }

  @override
  Future<void> save(PrepublicationReviewRecord record) async {
    final records = await read();
    final updated = [
      record,
      ...records.where((item) => item.reviewId != record.reviewId),
    ].take(maxRecords).toList(growable: false);
    await replace(updated);
  }

  @override
  Future<void> replace(List<PrepublicationReviewRecord> records) async {
    final unique = <String, PrepublicationReviewRecord>{};
    for (final record in records) {
      unique[record.reviewId] = record;
    }
    final bounded = unique.values.take(maxRecords).map((item) => item.toJson()).toList();
    await _storage.write(key: storageKey, value: jsonEncode(bounded));
  }
}
);
    if (!uuid.hasMatch(id) ||
        (postId != null && !uuid.hasMatch(postId)) ||
        !const {'pending', 'approved', 'rejected'}.contains(status) ||
        !const {'public', 'followers', 'private'}.contains(visibility) ||
        submittedAt == null) {
      return null;
    }
    return PrepublicationReviewRecord(
      reviewId: id,
      status: status,
      submittedAt: submittedAt.toUtc(),
    );
  }
}

abstract interface class PrepublicationReviewStore {
  Future<List<PrepublicationReviewRecord>> read();
  Future<void> save(PrepublicationReviewRecord record);
  Future<void> replace(List<PrepublicationReviewRecord> records);
}

class SecurePrepublicationReviewStore implements PrepublicationReviewStore {
  SecurePrepublicationReviewStore({
    required String accountId,
    FlutterSecureStorage? storage,
  })  : accountId = accountId.toLowerCase(),
        _storage = storage ?? const FlutterSecureStorage() {
    if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
        .hasMatch(this.accountId)) {
      throw ArgumentError.value(accountId, 'accountId', 'A canonical account UUID is required');
    }
  }

  static const storageKeyPrefix = 'testagram.social.prepublication-reviews.v1.';
  static const maxRecords = 20;
  final String accountId;
  final FlutterSecureStorage _storage;
  String get storageKey => '$storageKeyPrefix$accountId';

  @override
  Future<List<PrepublicationReviewRecord>> read() async {
    final raw = await _storage.read(key: storageKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Stored moderation review history is invalid');
    }
    final records = <PrepublicationReviewRecord>[];
    for (final item in decoded) {
      final record = PrepublicationReviewRecord.fromJson(item);
      if (record == null) {
        throw const FormatException('Stored moderation review record is invalid');
      }
      records.add(record);
    }
    return records.take(maxRecords).toList(growable: false);
  }

  @override
  Future<void> save(PrepublicationReviewRecord record) async {
    final records = await read();
    final updated = [
      record,
      ...records.where((item) => item.reviewId != record.reviewId),
    ].take(maxRecords).toList(growable: false);
    await replace(updated);
  }

  @override
  Future<void> replace(List<PrepublicationReviewRecord> records) async {
    final unique = <String, PrepublicationReviewRecord>{};
    for (final record in records) {
      unique[record.reviewId] = record;
    }
    final bounded = unique.values.take(maxRecords).map((item) => item.toJson()).toList();
    await _storage.write(key: storageKey, value: jsonEncode(bounded));
  }
}
