import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:testagram/core/backend_api.dart';

void main() {
  test('M-Pesa top-up uses the Backend capability with KES and idempotency', () async {
    http.Request? captured;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'status': 'pending',
            'checkout_request_id': 'ws_CO_123456789',
          }),
          202,
        );
      }),
    );

    final result = await api.requestMpesaTopUp(
      phone: '0712345678',
      amountKes: 500,
      idempotencyKey: 'topup-test-123',
    );

    expect(result['status'], 'pending');
    expect(captured!.method, 'POST');
    expect(captured!.url.path, '/api/capability');
    expect(captured!.headers['Authorization'], 'Bearer session-jwt');
    final body = jsonDecode(captured!.body) as Map<String, dynamic>;
    expect(body['capability'], 'testagram.wallet.mpesa.stk_push');
    expect(body['input'], {
      'phone': '0712345678',
      'amount_kes': 500,
      'currency': 'KES',
      'idempotency_key': 'topup-test-123',
    });
    api.close();
  });

  test('M-Pesa top-up rejects out-of-range amounts before network access', () async {
    var requests = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );

    expect(
      () => api.requestMpesaTopUp(
        phone: '0712345678',
        amountKes: 9,
        idempotencyKey: 'topup-test-123',
      ),
      throwsArgumentError,
    );
    expect(requests, 0);
    api.close();
  });

  test('wallet transfer status uses the authenticated sender-scoped capability', () async {
    http.Request? captured;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'status': 'completed',
          'transfer_id': 'transfer-1',
          'recipient_id': 'recipient-1',
        }), 200);
      }),
    );

    final result = await api.getWalletTransferStatus('wallet-transfer-123');

    expect(result['status'], 'completed');
    expect(captured!.method, 'POST');
    final body = jsonDecode(captured!.body) as Map<String, dynamic>;
    expect(body['capability'], 'testagram.wallet.transfer.status');
    expect(body['input'], {'idempotency_key': 'wallet-transfer-123'});
    api.close();
  });

  test('wallet transfer status retries the exact read-only capability after wake readiness', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        requests.add(request);
        if (requests.length == 1) {
          return http.Response(
            jsonEncode({'error': 'application_ready_retry_required'}),
            503,
            headers: {
              'x-testagram-recovery': 'ready',
              'retry-after': '0',
            },
          );
        }
        return http.Response(jsonEncode({
          'status': 'completed',
          'transfer_id': 'transfer-1',
          'recipient_id': 'recipient-1',
        }), 200);
      }),
    );

    final result = await api.getWalletTransferStatus('wallet-transfer-123');

    expect(result['status'], 'completed');
    expect(requests, hasLength(2));
    expect(requests[0].method, 'POST');
    expect(requests[0].url.path, '/api/capability');
    expect(requests[1].body, requests[0].body);
    expect(requests[1].headers['Authorization'], 'Bearer session-jwt');
    expect(
      (jsonDecode(requests[1].body) as Map<String, dynamic>)['capability'],
      'testagram.wallet.transfer.status',
    );
    api.close();
  });

  test('M-Pesa STK Push is never replayed on a wake-ready response', () async {
    var requests = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        requests++;
        return http.Response(
          jsonEncode({'error': 'application_ready_retry_required'}),
          503,
          headers: {
            'x-testagram-recovery': 'ready',
            'retry-after': '0',
          },
        );
      }),
    );

    await expectLater(
      api.requestMpesaTopUp(
        phone: '0712345678',
        amountKes: 500,
        idempotencyKey: 'topup-test-123',
      ),
      throwsA(isA<BackendApiException>()),
    );
    expect(requests, 1);
    api.close();
  });

}
