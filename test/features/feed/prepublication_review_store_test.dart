import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/features/feed/prepublication_review_store.dart';

void main() {
  group('PrepublicationReviewRecord', () {
  test('secure review storage is isolated by canonical account UUID', () {
    const accountId = '550e8400-e29b-41d4-a716-446655440002';
    final store = SecurePrepublicationReviewStore(accountId: accountId);

    expect(store.storageKey, endsWith(accountId));
    expect(
      () => SecurePrepublicationReviewStore(accountId: 'not-an-account'),
      throwsArgumentError,
    );
  });

    const reviewId = '550e8400-e29b-41d4-a716-446655440001';

    test('round-trips a pending review record', () {
      final submittedAt = DateTime.utc(2026, 12, 2, 12);
      final record = PrepublicationReviewRecord(
        reviewId: reviewId,
        status: 'pending',
        submittedAt: submittedAt,
      );

      final restored = PrepublicationReviewRecord.fromJson(record.toJson());

      expect(restored, isNotNull);
      expect(restored!.reviewId, reviewId);
      expect(restored.status, 'pending');
      expect(restored.submittedAt, submittedAt);
    });

    test('round-trips a cancelled review record', () {
      final record = PrepublicationReviewRecord(
        reviewId: reviewId,
        status: 'cancelled',
        submittedAt: DateTime.utc(2026, 12, 2, 12),
        visibility: 'followers',
      );

      final restored = PrepublicationReviewRecord.fromJson(record.toJson());

      expect(restored, isNotNull);
      expect(restored!.status, 'cancelled');
      expect(restored.visibility, 'followers');
    });

    test('normalizes review IDs and statuses', () {
      final record = PrepublicationReviewRecord.fromJson({
        'review_id': reviewId.toUpperCase(),
        'status': 'APPROVED',
        'submitted_at': '2026-12-02T12:00:00Z',
      });

      expect(record, isNotNull);
      expect(record!.reviewId, reviewId);
      expect(record.status, 'approved');
    });

    test('round-trips the approved post and its original audience', () {
      const postId = '550e8400-e29b-41d4-a716-446655440003';
      final record = PrepublicationReviewRecord(
        reviewId: reviewId,
        status: 'approved',
        submittedAt: DateTime.utc(2026, 12, 2, 12),
        postId: postId,
        visibility: 'followers',
      );

      final restored = PrepublicationReviewRecord.fromJson(record.toJson());

      expect(restored, isNotNull);
      expect(restored!.postId, postId);
      expect(restored.visibility, 'followers');
    });

    test('rejects malformed IDs, unknown statuses and missing timestamps', () {
      for (final input in [
        {'review_id': 'not-a-uuid', 'status': 'pending', 'submitted_at': '2026-12-02T12:00:00Z'},
        {'review_id': reviewId, 'status': 'unknown', 'submitted_at': '2026-12-02T12:00:00Z'},
        {'review_id': reviewId, 'status': 'pending'},
      ]) {
        expect(PrepublicationReviewRecord.fromJson(input), isNull);
      }
    });
  });
}
