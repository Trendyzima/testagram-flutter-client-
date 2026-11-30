import 'dart:convert';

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
  testWidgets('Audio Space reconciles a completed transfer without sending a second debit',
      (tester) async {
    const note = 'Thanks for hosting';
    const spaceId = '22222222-2222-4222-8222-222222222222';
    final attempt = WalletTransferAttemptRecord(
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
    final store = _MemorySuperchatAttemptStore(attempt);
    final requested = <String>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final capability = body['capability'] as String;
        requested.add(capability);
        if (capability == 'testagram.audio_spaces.list_live') {
          return http.Response(jsonEncode({'items': []}), 200);
        }
        if (capability == 'testagram.wallet.transfer.status') {
          return http.Response(jsonEncode({
            'transfer_id': '55555555-5555-4555-8555-555555555555',
            'status': 'completed',
          }), 200);
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: AudioSpacesScreen(api: api, superchatAttemptStore: store),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check or safely retry Super Chat'));
    await tester.pumpAndSettle();

    expect(requested, contains('testagram.wallet.transfer.status'));
    expect(requested, isNot(contains('testagram.audio_spaces.superchat')));
    expect(store.attempt, isNull);
    expect(find.text('Unfinished Super Chat needs reconciliation'), findsNothing);
    api.close();
  });

}

void main() {
  testWidgets('Audio Space restores an unfinished Super Chat and blocks new payments',
      (tester) async {
    final note = 'Thanks for hosting';
    final spaceId = '22222222-2222-4222-8222-222222222222';
    final attempt = WalletTransferAttemptRecord(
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
    final store = _MemorySuperchatAttemptStore(attempt);
    final requested = <String>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final capability = body['capability'] as String;
        requested.add(capability);
        if (capability == 'testagram.audio_spaces.list_live') {
          return http.Response(jsonEncode({'items': []}), 200);
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: AudioSpacesScreen(api: api, superchatAttemptStore: store),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Unfinished Super Chat needs reconciliation'), findsOneWidget);
    expect(find.textContaining('KES 100.00'), findsOneWidget);
    expect(find.textContaining(note), findsOneWidget);
    expect(find.text('Check or safely retry Super Chat'), findsOneWidget);
    expect(store.attempt?.idempotencyKey, attempt.idempotencyKey);
    expect(requested, contains('testagram.audio_spaces.list_live'));
    expect(requested, isNot(contains('testagram.audio_spaces.superchat')));
    api.close();
  });
}
