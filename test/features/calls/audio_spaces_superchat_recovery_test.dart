import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/calls/audio_spaces_screen.dart';
import 'package:testagram/features/wallet/transfer_idempotency.dart';

class _MemorySuperchatAttemptStore implements WalletTransferAttemptStore {
  _MemorySuperchatAttemptStore(this.attempt);

  WalletTransferAttemptRecord? attempt;

  @override
  Future<WalletTransferAttemptRecord?> read() async => attempt;

  @override
  Future<void> save(WalletTransferAttemptRecord value) async {
    attempt = value;
  }

  @override
  Future<void> clear() async {
    attempt = null;
  }
}

WalletTransferAttemptRecord _attempt() {
  const note = 'Thanks for hosting';
  const spaceId = '22222222-2222-4222-8222-222222222222';
  return WalletTransferAttemptRecord(
    fingerprint: walletTransferFingerprint(
      recipientId: spaceId,
      amount: '100.00',
      currency: 'KES',
      note: note,
    ),
    idempotencyKey: '0123456789abcdef0123456789abcdef',
    recipientId: spaceId,
    recipientUsername: 'Audio Space',
    amount: '100.00',
    currency: 'KES',
    note: note,
  );
}

BackendApi _api() => BackendApi(
  baseUri: Uri.parse('https://api.blueski.top'),
  getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
  client: MockClient((request) async {
    fail('Audio Spaces must not call the unimplemented legacy capability API.');
  }),
);

void main() {
  testWidgets('pending Super Chat is preserved locally and cannot be retried', (tester) async {
    final attempt = _attempt();
    final store = _MemorySuperchatAttemptStore(attempt);
    final api = _api();

    await tester.pumpWidget(MaterialApp(
      home: AudioSpacesScreen(api: api, superchatAttemptStore: store),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Unresolved Super Chat retained locally'), findsOneWidget);
    expect(find.textContaining('KES 100.00'), findsOneWidget);
    expect(find.textContaining('Thanks for hosting'), findsOneWidget);
    expect(find.textContaining('Do not retry, duplicate or create another payment'), findsOneWidget);
    expect(find.text('Check or safely retry Super Chat'), findsNothing);
    expect(store.attempt?.idempotencyKey, attempt.idempotencyKey);
    api.close();
  });

  testWidgets('Audio Spaces reports unavailable without contacting a legacy backend', (tester) async {
    final store = _MemorySuperchatAttemptStore(null);
    final api = _api();

    await tester.pumpWidget(MaterialApp(
      home: AudioSpacesScreen(api: api, superchatAttemptStore: store),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Audio Spaces are not available yet'), findsOneWidget);
    expect(find.textContaining('not part of the current Main API contract'), findsOneWidget);
    expect(store.attempt, isNull);
    api.close();
  });
}
