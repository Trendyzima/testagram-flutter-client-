import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/wallet/wallet_screen.dart';
import 'package:testagram/features/wallet/topup_attempt_store.dart';
import 'package:testagram/features/wallet/transfer_idempotency.dart';

void main() {
  testWidgets('wallet shows KES balance and M-Pesa deposit action', (tester) async {
    final client = MockClient((request) async {
      if (request.url.path == '/api/me/wallet') {
        return http.Response(jsonEncode({
          'currency': 'KES', 'availableMinor': 123450, 'pendingMinor': 5000,
          'reservedMinor': 2500, 'lifetimeEarnedMinor': 180000,
          'lifetimePaidMinor': 50000, 'payoutsEnabled': false,
        }), 200);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final capability = body['capability'];
      if (capability == 'testagram.wallet.balance') {
        return http.Response(jsonEncode({
          'id': 'member-1',
          'balance': '250.00',
          'currency': 'KES',
          'status': 'active',
        }), 200);
      }
      if (capability == 'testagram.wallet.transactions.list') {
        return http.Response(jsonEncode({'items': []}), 200);
      }
      return http.Response('{}', 404);
    });
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: client,
    );

    await tester.pumpWidget(MaterialApp(home: WalletScreen(api: api, topUpAttemptStore: _MemoryWalletTopUpAttemptStore(), transferAttemptStore: _MemoryWalletTransferAttemptStore())));
    await tester.pumpAndSettle();

    expect(find.text('KES 250.00'), findsOneWidget);
    expect(find.text('Creator earnings'), findsOneWidget);
    expect(find.text('Available · KES 1234.50'), findsOneWidget);
    expect(find.text('Pending · KES 50.00'), findsOneWidget);
    expect(find.textContaining('withdrawals are not enabled yet'), findsOneWidget);
    expect(find.text('Add with M-Pesa'), findsOneWidget);
    expect(find.text('Send money'), findsOneWidget);
    api.close();
  });
  testWidgets('wallet rejects transfers with more than two decimal places', (tester) async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['capability'] == 'testagram.wallet.balance') {
        return http.Response(jsonEncode({
          'id': 'member-1',
          'balance': '250.00',
          'currency': 'KES',
          'status': 'active',
        }), 200);
      }
      if (body['capability'] == 'testagram.wallet.transactions.list') {
        return http.Response(jsonEncode({'items': []}), 200);
      }
      return http.Response('{}', 404);
    });
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: client,
    );

    await tester.pumpWidget(MaterialApp(home: WalletScreen(api: api, topUpAttemptStore: _MemoryWalletTopUpAttemptStore(), transferAttemptStore: _MemoryWalletTransferAttemptStore())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send money'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'recipient');
    await tester.enterText(find.byType(TextField).at(1), '10000.001');
    await tester.tap(find.text('Review transfer'));
    await tester.pumpAndSettle();

    expect(find.text('Review transfer'), findsOneWidget);
    expect(find.text('Confirm transfer'), findsNothing);
    api.close();
  });

  testWidgets('wallet restores a pending M-Pesa deposit from transaction history', (tester) async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['capability'] == 'testagram.wallet.balance') {
        return http.Response(jsonEncode({
          'id': 'member-1',
          'balance': '250.00',
          'currency': 'KES',
          'status': 'active',
        }), 200);
      }
      if (body['capability'] == 'testagram.wallet.transactions.list') {
        return http.Response(jsonEncode({
          'items': [{
            'kind': 'deposit',
            'status': 'pending',
            'provider': 'mpesa',
            'checkout_request_id': 'ws_CO_pending_123',
            'amount_kes': '500',
            'amount': '500.00',
            'currency': 'KES',
          }],
        }), 200);
      }
      return http.Response('{}', 404);
    });
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: client,
    );

    await tester.pumpWidget(MaterialApp(home: WalletScreen(api: api, topUpAttemptStore: _MemoryWalletTopUpAttemptStore(), transferAttemptStore: _MemoryWalletTransferAttemptStore())));
    await tester.pumpAndSettle();

    expect(find.text('M-Pesa deposit pending · KES 500'), findsOneWidget);
    expect(find.text('Check status'), findsOneWidget);
    final depositButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Deposit pending'),
        matching: find.byType(FilledButton),
      ).first,
    );
    expect(depositButton.onPressed, isNull);
    api.close();
  });


  testWidgets('wallet safely resumes an ambiguous transfer with the same idempotency key', (tester) async {
    final fingerprint = walletTransferFingerprint(
      recipientId: 'recipient-uuid',
      amount: '100.00',
      currency: 'KES',
      note: 'Lunch',
    );
    final store = _MemoryWalletTransferAttemptStore()
      ..value = WalletTransferAttemptRecord(
        fingerprint: fingerprint,
        idempotencyKey: 'wallet-transfer-123',
        recipientId: 'recipient-uuid',
        recipientUsername: 'recipient',
        amount: '100.00',
        currency: 'KES',
        note: 'Lunch',
      );
    final transferKeys = <String>[];
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      switch (body['capability']) {
        case 'testagram.wallet.balance':
          return http.Response(jsonEncode({
            'id': 'member-1',
            'balance': '250.00',
            'currency': 'KES',
            'status': 'active',
          }), 200);
        case 'testagram.wallet.transactions.list':
          return http.Response(jsonEncode({'items': []}), 200);
        case 'testagram.wallet.transfer.status':
          return http.Response(jsonEncode({
            'error': {'code': 'TRANSFER_NOT_FOUND', 'message': 'Not committed yet'},
          }), 404);
        case 'testagram.wallet.transfer':
          final input = body['input'] as Map<String, dynamic>;
          transferKeys.add(input['idempotency_key'].toString());
          return http.Response(jsonEncode({
            'status': 'completed',
            'transfer_id': 'transfer-1',
          }), 200);
        default:
          return http.Response('{}', 404);
      }
    });
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'test-jwt',
      client: client,
    );

    await tester.pumpWidget(MaterialApp(
      home: WalletScreen(
        api: api,
        topUpAttemptStore: _MemoryWalletTopUpAttemptStore(),
        transferAttemptStore: store,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Transfer awaiting confirmation'), findsOneWidget);
    await tester.tap(find.text('Check / retry safely'));
    await tester.pumpAndSettle();

    expect(transferKeys, ['wallet-transfer-123']);
    expect(store.value, isNull);
    expect(find.textContaining('Transfer awaiting confirmation'), findsNothing);
    api.close();
  });

}

class _MemoryWalletTopUpAttemptStore implements WalletTopUpAttemptStore {
  WalletTopUpAttempt? value;

  @override
  Future<WalletTopUpAttempt?> read() async => value;

  @override
  Future<void> save(WalletTopUpAttempt attempt) async {
    value = attempt;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}

class _MemoryWalletTransferAttemptStore implements WalletTransferAttemptStore {
  WalletTransferAttemptRecord? value;

  @override
  Future<WalletTransferAttemptRecord?> read() async => value;

  @override
  Future<void> save(WalletTransferAttemptRecord attempt) async {
    value = attempt;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}
