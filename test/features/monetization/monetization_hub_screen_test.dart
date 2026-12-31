import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/monetization/monetization_hub_screen.dart';

void main() {
  late BackendApi api;

  setUp(() {
    api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => null,
    );
  });

  tearDown(() => api.close());

  testWidgets('lists the wallet and every planned monetization destination',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: MonetizationHubScreen(api: api)),
    );

    expect(find.text('Monetization'), findsOneWidget);
    expect(find.text('Wallet'), findsOneWidget);
    for (final label in const [
      'Ad campaigns',
      'Creator earnings',
      'Premium membership',
      'Subscriptions',
      'Promotions and boosts',
      'Payouts',
      'Gifts and tips',
    ]) {
      await tester.scrollUntilVisible(
        find.text(label),
        320,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(label), findsOneWidget);
    }
    await tester.scrollUntilVisible(
      find.textContaining('invented earnings'),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('invented earnings'), findsOneWidget);
  });


  testWidgets('shows balanced creator earnings separately from the spendable wallet',
      (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'session-jwt',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/me/wallet') {
          return http.Response(jsonEncode({
            'currency': 'KES',
            'availableMinor': 12000,
            'reservedMinor': 3000,
            'pendingMinor': 5000,
            'lifetimeEarnedMinor': 25000,
            'lifetimePaidMinor': 0,
            'payoutsEnabled': false,
            'payoutStatus': 'not_configured',
            'sources': {
              'supporterPayments': 'confirmed_from_balanced_ledger',
              'advertising': 'not_yet_live',
            },
          }), 200);
        }
        return http.Response('{}', 404);
      }),
    );

    await tester.pumpWidget(
      MaterialApp(home: MonetizationHubScreen(api: api)),
    );
    await tester.pumpAndSettle();

    expect(requests.any((request) =>
        request.method == 'GET' && request.url.path == '/api/me/wallet'), isTrue);
    expect(find.text('Creator wallet'), findsOneWidget);
    expect(find.text('Available'), findsOneWidget);
    expect(find.text('KES 120.00'), findsOneWidget);
    expect(find.text('Reserved'), findsOneWidget);
    expect(find.text('KES 30.00'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('KES 50.00'), findsOneWidget);
    expect(find.text('Lifetime earned'), findsOneWidget);
    expect(find.text('KES 250.00'), findsOneWidget);
    expect(find.text('Lifetime withdrawn'), findsOneWidget);
    expect(find.text('KES 0.00'), findsOneWidget);
    api.close();
  });

  testWidgets('unwired monetization destination fails closed with honest status',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: MonetizationHubScreen(api: api)),
    );

    await tester.tap(find.text('Ad campaigns'));
    await tester.pumpAndSettle();

    expect(find.text('Backend integration required'), findsOneWidget);
    expect(find.textContaining('has been simulated'), findsOneWidget);
  });
}
