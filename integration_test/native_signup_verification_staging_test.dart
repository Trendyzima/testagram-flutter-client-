import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/app_config.dart';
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
  const otp = String.fromEnvironment('TESTAGRAM_STAGING_SIGNUP_OTP');

  testWidgets('real mailbox OTP verifies the Flutter signup and permits login', (tester) async {
    expect(email, contains('@'));
    expect(password.length, greaterThanOrEqualTo(12));
    expect(otp, matches(RegExp(r'^\d{6}$')));

    final client = NativeAuthClient(baseUri: AppConfig.backendOrigin);
    await client.clearSession();
    var signedIn = false;
    try {
      await tester.pumpWidget(MaterialApp(
        home: AuthScreen(
          authClient: client,
          onSignedIn: () => signedIn = true,
          requireVerification: true,
          initialEmail: email,
          enableIdentityRegistration: false,
          identityApplicationStore: IdentityApplicationStore(
            storage: _MemoryIdentityStorage(),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final verificationFields = find.byType(TextFormField);
      expect(verificationFields, findsNWidgets(2));
      await tester.enterText(verificationFields.at(1), otp);
      final verifyButton = find.widgetWithText(FilledButton, 'Verify email');
      await tester.ensureVisible(verifyButton);
      await tester.tap(verifyButton);

      for (var attempt = 0; attempt < 180; attempt++) {
        await tester.pump(const Duration(milliseconds: 500));
        if (find.text('Your email is verified. Sign in to start using Testagram.')
            .evaluate().isNotEmpty) {
          break;
        }
      }
      expect(
        find.text('Your email is verified. Sign in to start using Testagram.'),
        findsOneWidget,
      );

      final signInFields = find.byType(TextFormField);
      expect(signInFields, findsNWidgets(2));
      await tester.enterText(signInFields.at(0), email);
      await tester.enterText(signInFields.at(1), password);
      final signInButton = find.widgetWithText(FilledButton, 'Sign in');
      await tester.ensureVisible(signInButton);
      await tester.tap(signInButton);

      for (var attempt = 0; attempt < 180 && !signedIn; attempt++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(signedIn, isTrue,
          reason: 'Sign-in callback is reached only after Backend profile validation.');
      final accessToken = await client.accessToken();
      expect(accessToken, isNotNull);
      expect(accessToken!.length, greaterThanOrEqualTo(32));
    } finally {
      try {
        await client.signOut();
      } catch (_) {
        // Always clear local credentials even if staging logout is unavailable.
      }
      await client.clearSession();
      client.close();
    }
  }, timeout: const Timeout(Duration(minutes: 6)));
}
