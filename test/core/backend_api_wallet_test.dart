import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:testagram/core/backend_api.dart';

void main() {
  test('M-Pesa top-up uses the Backend capability with KES and idempotency', () async {
    http.Request? captured;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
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
      baseUri: Uri.parse('https://api.blueski.top'),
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
      baseUri: Uri.parse('https://api.blueski.top'),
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

  test('wallet transfer status does not retry a Main API 503 response', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({'error': 'application_temporarily_unavailable'}),
          503,
          headers: {'x-testagram-recovery': 'ready', 'retry-after': '0'},
        );
      }),
    );

    await expectLater(
      api.getWalletTransferStatus('wallet-transfer-123'),
      throwsA(isA<BackendApiException>()
          .having((error) => error.statusCode, 'statusCode', 503)
          .having((error) => error.code, 'code', 'application_temporarily_unavailable')),
    );
    expect(requests, hasLength(1));
    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/capability');
    expect(
      (jsonDecode(requests.single.body) as Map<String, dynamic>)['capability'],
      'testagram.wallet.transfer.status',
    );
    api.close();
  });

  test('M-Pesa STK Push is never replayed on a wake-ready response', () async {
    var requests = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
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

  test('creator earnings summary reads the authenticated Main profile wallet', () async {
    http.Request? captured;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'currency': 'KES',
          'availableMinor': 12000,
          'reservedMinor': 3000,
          'pendingMinor': 5000,
          'lifetimePaidMinor': 8000,
          'payoutsEnabled': false,
        }), 200);
      }),
    );

    final result = await api.getCreatorEarningsSummary();

    expect(captured!.method, 'GET');
    expect(captured!.url.path, '/api/me/wallet');
    expect(captured!.headers['Authorization'], 'Bearer session-jwt');
    expect(result['availableMinor'], 12000);
    expect(result['payoutsEnabled'], false);
    api.close();
  });

  test('creator analytics reads server-measured owner-scoped activity', () async {
    http.Request? captured;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        captured = request;
        return http.Response(jsonEncode({
          'totals': {
            'posts': 12,
            'followers': 45,
            'following': 20,
            'likes': 90,
            'reposts': 7,
            'comments': 11,
            'bookmarks': 5,
            'views': 1300,
          },
          'topPosts': [],
          'dailyPosts': [],
          'dailyFollowers': [],
          'measuredMetrics': ['published posts', 'followers', 'qualified views'],
        }), 200);
      }),
    );

    final result = await api.getCreatorAnalytics();

    expect(captured!.method, 'GET');
    expect(captured!.url.path, '/api/creator/analytics');
    expect(captured!.headers['Authorization'], 'Bearer session-jwt');
    expect((result['totals'] as Map)['views'], 1300);
    expect(result['measuredMetrics'], contains('qualified views'));
    api.close();
  });

}
