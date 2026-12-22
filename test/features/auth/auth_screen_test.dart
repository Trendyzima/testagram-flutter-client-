import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/auth/native_auth_client.dart';
import 'package:testagram/features/auth/auth_screen.dart';
import 'package:testagram/features/auth/identity_application_store.dart';

class _MemoryNativeAuthStorage implements NativeAuthStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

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

class _FakeNativeAuthSession implements NativeAuthSession {
  int signUpCalls = 0;
  int resendCalls = 0;
  String? resentEmail;
  int verifyCalls = 0;
  String? verifiedToken;
  String? verifiedEmail;
  String? signedUpEmail;
  String? signedUpUsername;
  String? signedUpPassword;
  bool? signedUpTermsAccepted;
  bool? signedUpPrivacyAccepted;
  bool? signedUpAgeConfirmed;
  String? signedUpTermsVersion;
  String? signedUpPrivacyVersion;

  @override
  Future<void> signUp({required String email, required String username, required String password, required bool termsAccepted, required bool privacyAccepted, required bool ageConfirmed, String? termsVersion, String? privacyVersion}) async {
    signUpCalls++;
    signedUpEmail = email;
    signedUpUsername = username;
    signedUpPassword = password;
    signedUpTermsAccepted = termsAccepted;
    signedUpPrivacyAccepted = privacyAccepted;
    signedUpAgeConfirmed = ageConfirmed;
    signedUpTermsVersion = termsVersion;
    signedUpPrivacyVersion = privacyVersion;
  }

  @override
  Future<void> resendVerification(String email) async {
    resendCalls++;
    resentEmail = email;
  }

  @override
  Future<void> verifyEmail(String token, {String? email}) async {
    verifyCalls++;
    verifiedToken = token;
    verifiedEmail = email;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecoveryReadyNativeAuthSession extends _FakeNativeAuthSession {
  int attempts = 0;
  String? lastEmail;
  String? lastPassword;

  @override
  Future<Map<String, dynamic>> signIn({
    required String email,
    required String password,
  }) async {
    attempts += 1;
    lastEmail = email;
    lastPassword = password;
    if (attempts == 1) {
      throw const NativeAuthException(
        'Testagram authentication is temporarily unavailable. Your sign-in details are still here; retry when ready.',
        statusCode: 503,
        code: 'MAIN_API_TEMPORARILY_UNAVAILABLE',
      );
    }
    throw const NativeAuthException(
      'The explicit retry reached the authentication client.',
      code: 'TEST_EXPLICIT_RETRY_REACHED',
    );
  }
}

void main() {
  late NativeAuthSession authClient;
  late IdentityApplicationStore identityStore;

  setUp(() {
    // These screen tests exercise local navigation and optional signup declarations;
    // no network or platform implementation should be constructed.
    authClient = _FakeNativeAuthSession();
    identityStore = IdentityApplicationStore(storage: _MemoryIdentityStorage());
  });

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('automatically verifies a token from the platform initial route', (tester) async {
    final callbackAuth = _FakeNativeAuthSession();
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: callbackAuth,
        onSignedIn: () {},
        initialDeepLink: '/verify-email?token=mobile-one-time-token',
        identityApplicationStore: identityStore,
      ),
    ));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(callbackAuth.verifyCalls, 1);
    expect(callbackAuth.verifiedToken, 'mobile-one-time-token');
    expect(find.text('Your email is verified. Sign in to start using Testagram.'), findsOneWidget);
  });

  testWidgets('keeps login form intent after a temporary Main API outage and allows explicit retry',
      (tester) async {
    final recoveryAuth = _RecoveryReadyNativeAuthSession();
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: recoveryAuth,
        onSignedIn: () {},
        enableIdentityRegistration: false,
        identityApplicationStore: identityStore,
      ),
    ));

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    final email = fields.at(0);
    final password = fields.at(1);
    expect(email, findsOneWidget);
    expect(password, findsOneWidget);

    await tester.enterText(email, 'person@example.test');
    await tester.enterText(password, 'correct-password-123');
    await tapVisible(tester, find.widgetWithText(FilledButton, 'Sign in'));

    expect(find.textContaining('Your sign-in details are still here'), findsOneWidget);
    expect(tester.widget<TextFormField>(email).controller?.text, 'person@example.test');
    expect(tester.widget<TextFormField>(password).controller?.text, 'correct-password-123');
    expect(recoveryAuth.attempts, 1);
    expect(recoveryAuth.lastEmail, 'person@example.test');
    expect(recoveryAuth.lastPassword, 'correct-password-123');

    await tapVisible(tester, find.widgetWithText(FilledButton, 'Sign in'));
    expect(recoveryAuth.attempts, 2);
    expect(recoveryAuth.lastEmail, 'person@example.test');
    expect(recoveryAuth.lastPassword, 'correct-password-123');
  });

  testWidgets('public signup entry explicitly says government identity evidence is not required', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: authClient,
        onSignedIn: () {},
        enableIdentityRegistration: false,
        identityApplicationStore: identityStore,
      ),
    ));

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('NEW HERE?'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    await tapVisible(tester, find.text('Sign up'));
    expect(find.widgetWithText(FilledButton, 'Create account'), findsOneWidget);
    expect(find.text('Create your Testagram account'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    expect(find.textContaining('You do not need an ID document'), findsWidgets);
  });

  testWidgets('native signup does not restore an old identity application',
      (tester) async {
    final draft = IdentityApplicationDraft(
      email: 'saved-applicant@example.test',
      username: 'saved_applicant',
      displayName: 'Saved Applicant',
      idempotencyKey: List.filled(43, 'a').join(),
      createdAt: DateTime.utc(2026, 11, 20),
    );
    await identityStore.save(draft);

    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: authClient,
        onSignedIn: () {},
        requireIdentityReview: false,
        enableIdentityRegistration: false,
        identityApplicationStore: identityStore,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    await tapVisible(tester, find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Create your Testagram account'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('saved-applicant@example.test'), findsNothing);
    // Preserve the user's encrypted draft for a future, deliberate reopening.
    expect((await identityStore.load())?.email, 'saved-applicant@example.test');
  });

  testWidgets('sign-in page links to account creation and recovery',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(authClient: authClient, onSignedIn: () {}, enableIdentityRegistration: true, identityApplicationStore: identityStore),
    ));

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('NEW HERE?'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Create account'), findsOneWidget);
    expect(find.text('Sign up'), findsOneWidget);
    expect(find.text('Reset password'), findsOneWidget);

    await tapVisible(tester, find.text('Sign up'));
    await tester.pumpAndSettle();
    expect(find.text('Create your Testagram account'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Create account'), findsOneWidget);

    await tapVisible(tester, find.text('Reset password'));
    await tester.pumpAndSettle();
    expect(find.text('Reset your password'), findsOneWidget);
    expect(find.text('Send reset link'), findsOneWidget);

    await tapVisible(tester, find.text('Sign in').first);
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('legacy identity entry cannot force the public identity application', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(authClient: authClient, onSignedIn: () {}, requireIdentityReview: true, enableIdentityRegistration: true, identityApplicationStore: identityStore),
    ));
    expect(find.text('Create your Testagram account'), findsOneWidget);
    expect(find.text('Submit application'), findsNothing);
    expect(find.textContaining('You do not need an ID document'), findsOneWidget);
  });

  testWidgets('basic signup requires legal consent but never requires identity evidence', (tester) async {
    final nativeAuth = _FakeNativeAuthSession();
    Future<Map<String, dynamic>> loadDocument(String slug) async => {
      'slug': slug,
      'title': slug == 'terms' ? 'Terms of Service' : 'Privacy Policy',
      'effectiveDate': '22 December 2026',
      'version': '2026-12-22.1',
      'contentHtml': '<p>Current published policy.</p>',
    };
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: nativeAuth,
        onSignedIn: () {},
        identityApplicationStore: identityStore,
        legalDocumentLoader: loadDocument,
      ),
    ));
    await tapVisible(tester, find.text('Sign up'));
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(4));
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    await tester.enterText(fields.at(0), 'basic_member');
    await tester.enterText(fields.at(1), 'basic@example.test');
    await tester.enterText(fields.at(2), 'a-strong-password-123');
    await tester.enterText(fields.at(3), 'a-strong-password-123');
    for (var index = 0; index < 3; index++) {
      final consent = find.byType(CheckboxListTile).at(index);
      await tester.ensureVisible(consent);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: consent, matching: find.byType(Checkbox)));
      await tester.pumpAndSettle();
    }
    await tapVisible(tester, find.widgetWithText(FilledButton, 'Create account'));
    expect(nativeAuth.signUpCalls, 1);
    expect(nativeAuth.signedUpEmail, 'basic@example.test');
    expect(nativeAuth.signedUpUsername, 'basic_member');
    expect(nativeAuth.signedUpPassword, 'a-strong-password-123');
    expect(nativeAuth.signedUpTermsAccepted, isTrue);
    expect(nativeAuth.signedUpPrivacyAccepted, isTrue);
    expect(nativeAuth.signedUpAgeConfirmed, isTrue);
    expect(nativeAuth.signedUpTermsVersion, '2026-12-22.1');
    expect(nativeAuth.signedUpPrivacyVersion, '2026-12-22.1');
    expect(find.text('Verify your email'), findsOneWidget);
    expect(find.textContaining('verification email has been queued'), findsOneWidget);
    expect(find.textContaining('delivery to your mailbox is not confirmed yet'), findsOneWidget);
    for (final forbidden in ['Upload ID document', 'Enter ID number', 'National ID number', 'Passport number', 'Take selfie', 'Submit evidence', 'Approve identity']) {
      expect(find.textContaining(forbidden, skipOffstage: false), findsNothing, reason: 'Ordinary signup must not demand $forbidden.');
    }
  });

  testWidgets('verification screen lets users enter an email and resend safely', (tester) async {
    final nativeAuth = _FakeNativeAuthSession();
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: nativeAuth,
        onSignedIn: () {},
        requireVerification: true,
      ),
    ));

    expect(find.text('Verify your email'), findsOneWidget);
    expect(find.text('Email address'), findsOneWidget);
    expect(find.text('Resend code and link'), findsOneWidget);

    await tapVisible(tester, find.text('Resend code and link'));
    await tester.pumpAndSettle();
    expect(nativeAuth.resendCalls, 0);
    expect(find.text('Enter your email address.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, 'person@example.test');
    await tapVisible(tester, find.text('Resend code and link'));
    await tester.pumpAndSettle();

    expect(nativeAuth.resendCalls, 1);
    expect(nativeAuth.resentEmail, 'person@example.test');
    expect(find.textContaining('Testagram will send a fresh verification code and link'), findsOneWidget);
    final cooldownButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Resend available in 60s'),
    );
    expect(cooldownButton.onPressed, isNull);

    await tester.pump(const Duration(seconds: 60));
    expect(find.text('Resend code and link'), findsOneWidget);
    final readyButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Resend code and link'),
    );
    expect(readyButton.onPressed, isNotNull);
  });

  testWidgets('verification page accepts the emailed six-digit OTP', (tester) async {
    final nativeAuth = _FakeNativeAuthSession();
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: nativeAuth,
        onSignedIn: () {},
        requireVerification: true,
        initialEmail: 'person@example.test',
      ),
    ));

    expect(find.text('Six-digit email code'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, '012345');
    await tapVisible(tester, find.text('Verify email'));

    expect(nativeAuth.verifyCalls, 1);
    expect(nativeAuth.verifiedToken, '012345');
    expect(nativeAuth.verifiedEmail, 'person@example.test');
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('verification page has a clear route back to sign in without unrelated tabs', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: authClient,
        onSignedIn: () {},
        requireVerification: true,
      ),
    ));

    expect(find.text('Verify your email'), findsOneWidget);
    expect(find.text('Sign up'), findsNothing);
    expect(find.text('Reset password'), findsNothing);
    expect(find.text('Back to sign in'), findsOneWidget);

    await tapVisible(tester, find.text('Back to sign in'));
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
  });

  testWidgets('legacy identity-review route cannot make basic signup require evidence', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(authClient: authClient, onSignedIn: () {}, requireIdentityReview: true, enableIdentityRegistration: true, identityApplicationStore: identityStore),
    ));
    expect(find.text('Create your Testagram account'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('Submit application'), findsNothing);
    expect(find.text('Full name'), findsNothing);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('I confirm that I meet the minimum age requirement to use Testagram and Google services.'), findsOneWidget);
    expect(find.textContaining('You do not need an ID document'), findsWidgets);
  });

  testWidgets('application links load the current Terms and Privacy from Main', (tester) async {
    final requested = <String>[];
    Future<Map<String, dynamic>> loadDocument(String slug) async {
      requested.add(slug);
      return {
        'slug': slug,
        'title': slug == 'terms' ? 'Testagram Terms of Service' : 'Testagram Privacy Policy',
        'effectiveDate': '22 December 2026',
        'version': '2026-12-22.1',
        'contentHtml': '<h1>Current policy</h1><p>Published dynamically by Main.</p>',
      };
    }
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: authClient,
        onSignedIn: () {},
        enableIdentityRegistration: true,
        identityApplicationStore: identityStore,
        legalDocumentLoader: loadDocument,
      ),
    ));
    await tapVisible(tester, find.text('Create account'));
    await tester.pumpAndSettle();

    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    expect(find.text('Read Terms'), findsOneWidget);
    expect(find.text('Read Privacy Policy'), findsOneWidget);
    await tapVisible(tester, find.text('Read Terms'));
    expect(find.text('Testagram Terms of Service'), findsOneWidget);
    expect(find.textContaining('Version: 2026-12-22.1'), findsOneWidget);
    expect(find.textContaining('Published dynamically by Main.'), findsOneWidget);
    await tapVisible(tester, find.text('Close'));
    await tapVisible(tester, find.text('Read Privacy Policy'));
    expect(find.text('Testagram Privacy Policy'), findsOneWidget);
    expect(requested, ['terms', 'privacy']);
  });

  testWidgets('forgot-password page is reachable from sign in',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(authClient: authClient, onSignedIn: () {}, enableIdentityRegistration: true, identityApplicationStore: identityStore),
    ));

    await tapVisible(tester, find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.text('Reset your password'), findsOneWidget);
    expect(find.text('Send reset link'), findsOneWidget);
  });
  testWidgets('mobile authentication uses the new branded hero and uncluttered form layout',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: authClient,
        onSignedIn: () {},
        enableIdentityRegistration: true,
        identityApplicationStore: identityStore,
      ),
    ));

    expect(find.text('More than a feed.\nA world of voices.'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in'), findsWidgets);
    expect(find.text('Your voice'), findsOneWidget);
    expect(find.text('Open conversations'), findsOneWidget);
    expect(find.text('Communities'), findsOneWidget);
  });

  testWidgets('wide authentication retains the two-column branded experience',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: authClient,
        onSignedIn: () {},
        enableIdentityRegistration: true,
        identityApplicationStore: identityStore,
      ),
    ));

    expect(find.text('More than a feed.\nA world of voices.'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in'), findsWidgets);
  });

  testWidgets('Google mobile auth explains password reset deep links when email auth is disabled', (tester) async {
    final client = MainMobileAuthClient(
      baseUri: Uri.parse('https://testagram.site'),
      storage: _MemoryNativeAuthStorage(),
      httpClient: MockClient((request) async => http.Response(
        '{"ok":true,"data":{"emailPasswordEnabled":false}}',
        200,
      )),
    );
    addTearDown(client.close);
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: client,
        onSignedIn: () {},
        initialDeepLink: '/reset-password?token=one-time-reset-token',
        identityApplicationStore: identityStore,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.textContaining('Email/password recovery is not enabled on this app yet'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('One secure sign-in'), findsOneWidget);
    expect(find.textContaining('Blogger is connected separately'), findsOneWidget);
  });

  testWidgets('Google mobile signup deep link explains Google registration when email auth is disabled', (tester) async {
    final client = MainMobileAuthClient(
      baseUri: Uri.parse('https://testagram.site'),
      storage: _MemoryNativeAuthStorage(),
      httpClient: MockClient((request) async => http.Response(
        '{"ok":true,"data":{"emailPasswordEnabled":false}}',
        200,
      )),
    );
    addTearDown(client.close);
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: client,
        onSignedIn: () {},
        initialDeepLink: '/?mode=signup',
        identityApplicationStore: identityStore,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('New members can create a Testagram profile securely by continuing with Google'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Create your Testagram account'), findsNothing);
  });

  testWidgets('Main mobile exposes email/password only when Main capability is enabled', (tester) async {
    final client = MainMobileAuthClient(
      baseUri: Uri.parse('https://testagram.site'),
      storage: _MemoryNativeAuthStorage(),
      httpClient: MockClient((request) async => http.Response(
        '{"ok":true,"data":{"emailPasswordEnabled":true}}',
        200,
      )),
    );
    addTearDown(client.close);
    await tester.pumpWidget(MaterialApp(
      home: AuthScreen(
        authClient: client,
        onSignedIn: () {},
        identityApplicationStore: identityStore,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('Sign in'), findsWidgets);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
  });
}
