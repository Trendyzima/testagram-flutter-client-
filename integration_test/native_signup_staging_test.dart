import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/core/app_config.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/auth/native_auth_client.dart';
import 'package:testagram/features/auth/auth_screen.dart';
import 'package:testagram/features/auth/identity_application_store.dart';

class _MemoryIdentityStorage implements IdentityApplicationSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const email = String.fromEnvironment('TESTAGRAM_STAGING_SIGNUP_EMAIL');
  const password = String.fromEnvironment('TESTAGRAM_STAGING_SIGNUP_PASSWORD');
  const username = String.fromEnvironment('TESTAGRAM_STAGING_SIGNUP_USERNAME');

  testWidgets(
    'Android AuthScreen creates a pending account and requests real email verification',
    (tester) async {
      expect(email, contains('@'));
      expect(password.length, greaterThanOrEqualTo(12));
      expect(username, matches(RegExp(r'^[a-zA-Z0-9_]{3,30}$')));

      final client = NativeAuthClient(baseUri: AppConfig.backendOrigin);
      await client.clearSession();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AuthScreen(
              authClient: client,
              onSignedIn: () {},
              enableIdentityRegistration: false,
              identityApplicationStore: IdentityApplicationStore(
                storage: _MemoryIdentityStorage(),
              ),
            ),
          ),
        );

        final createAccountLink = find.widgetWithText(
          OutlinedButton,
          'Create account',
        );
        await tester.ensureVisible(createAccountLink);
        await tester.tap(createAccountLink);
        await tester.pumpAndSettle();

        final fields = find.byType(TextFormField);
        expect(fields, findsNWidgets(4));
        await tester.enterText(fields.at(0), username);
        await tester.enterText(fields.at(1), email);
        await tester.enterText(fields.at(2), password);
        await tester.enterText(fields.at(3), password);

        final submit = find.widgetWithText(FilledButton, 'Create account');
        await tester.ensureVisible(submit);
        await tester.tap(submit);

        for (var attempt = 0; attempt < 180; attempt++) {
          await tester.pump(const Duration(milliseconds: 500));
          if (find.textContaining('verification email has been queued').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(
          find.textContaining('verification email has been queued'),
          findsOneWidget,
          reason: 'The real Backend signup request must be accepted and the app must move to email verification.',
        );
        expect(find.text('Verify your email'), findsOneWidget);
        expect(find.text('Resend code and link'), findsOneWidget);
      } finally {
        await client.clearSession();
        client.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
