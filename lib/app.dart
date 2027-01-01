import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app_config.dart';
import 'core/auth/native_auth_client.dart';
import 'core/backend_api.dart';
import 'core/main_blogger_api.dart';
import 'core/firebase_push_registration.dart';
import 'core/testagram_theme.dart';
import 'features/auth/auth_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/settings/email_notification_settings_screen.dart';
import 'app/main_shell.dart';
import 'features/main_blogger/main_blogger_shell.dart';

class TestagramApp extends StatefulWidget {
  const TestagramApp({super.key, this.authClient});

  final NativeAuthSession? authClient;

  @override
  State<TestagramApp> createState() => _TestagramAppState();
}

class _TestagramAppState extends State<TestagramApp> {
  ThemeMode _themeMode = ThemeMode.system;
  late final NativeAuthSession _authClient =
      widget.authClient ?? MainMobileAuthClient(baseUri: AppConfig.backendOrigin);

  @override
  void dispose() {
    if (widget.authClient == null) {
      if (_authClient is MainMobileAuthClient) _authClient.close();
      if (_authClient is NativeAuthClient) _authClient.close();
    }
    super.dispose();
  }

  String get _initialDeepLink =>
      WidgetsBinding.instance.platformDispatcher.defaultRouteName;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Testagram',
      debugShowCheckedModeBanner: false,
      theme: TestagramTheme.light(),
      darkTheme: TestagramTheme.dark(),
      themeMode: _themeMode,
      home: AppConfig.isConfigured
          ? AuthGate(
              authClient: _authClient,
              initialDeepLink: _initialDeepLink,
              themeMode: _themeMode,
              onThemeModeChanged: (value) => setState(() => _themeMode = value),
            )
          : const _ConfigurationRequired(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    required this.authClient,
    this.initialDeepLink = '/',
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final NativeAuthSession authClient;
  final String initialDeepLink;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _loading = true;
  bool _signedIn = false;
  String? _restoreError;
  BackendApi? _api;
  MainBloggerApi? _mainApi;
  FirebasePushRegistration? _pushRegistration;
  Future<void>? _pushRegistrationStart;
  bool _consentPromptChecked = false;
  late final AppLinks _appLinks;
  StreamSubscription<Uri>? _deepLinkSubscription;
  late String _pendingDeepLink;

  @override
  void initState() {
    super.initState();
    _pendingDeepLink = widget.initialDeepLink;
    _appLinks = AppLinks();
    _deepLinkSubscription = _appLinks.uriLinkStream.listen((uri) {
      if (!mounted) return;
      final incoming = uri.toString();
      if (incoming == _pendingDeepLink) return;
      setState(() => _pendingDeepLink = incoming);
    }, onError: (_) {
      // Invalid platform link events do not change the pending authenticated destination.
    });
    _restore();
  }

  BackendApi _createApi() => BackendApi(
        baseUri: AppConfig.backendOrigin,
        getAccessToken: widget.authClient.accessToken,
      );

  MainBloggerApi _createMainApi() => MainBloggerApi(
        baseUri: AppConfig.backendOrigin,
        getAccessToken: widget.authClient.accessToken,
      );

  Future<void> _restore() async {
    if (mounted) setState(() => _loading = true);
    _restoreError = null;
    try {
      if (widget.authClient is MainMobileAuthClient) {
        final mobileAuth = widget.authClient as MainMobileAuthClient;
        await mobileAuth.completeInitialLink();
        final token = await mobileAuth.accessToken();
        if (token != null && token.isNotEmpty) {
          final api = _createMainApi();
          try {
            await api.getMe();
            _mainApi = api;
            _signedIn = true;
          } catch (error) {
            api.close();
            _signedIn = false;
            _restoreError = error is BloggerPublishingException
                ? error.message
                : 'Testagram could not validate your Main mobile session.';
          }
        } else {
          _signedIn = false;
        }
      } else {
        final token = await widget.authClient.accessToken();
        if (token != null && token.isNotEmpty) {
          final api = _createApi();
          try {
            await api.getMyProfile();
            _api = api;
            _signedIn = true;
          } catch (error) {
            api.close();
            _signedIn = false;
            _restoreError = error is BackendApiException
                ? error.message
                : 'Testagram could not validate your saved session. Check your connection and retry.';
          }
        } else {
          _signedIn = false;
        }
      }
    } catch (error) {
      _signedIn = false;
      _restoreError = error is NativeAuthException
          ? error.message
          : 'Testagram could not restore your secure session. Sign in again.';
    }
    if (mounted) {
      setState(() => _loading = false);
      if (_signedIn) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _maybePromptSocialEmailConsent();
          _startPushRegistration();
        });
      }
    }
  }

  void _onSignedIn() {
    _consentPromptChecked = false;
    _api?.close();
    _mainApi?.close();
    setState(() {
      if (widget.authClient is MainMobileAuthClient) {
        _mainApi = _createMainApi();
        _api = null;
      } else {
        _api = _createApi();
        _mainApi = null;
      }
      _signedIn = true;
      _restoreError = null;
    });
    if (_mainApi != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybePromptSocialEmailConsent();
      _startPushRegistration();
    });
  }

  Future<void> _startPushRegistration() {
    final existing = _pushRegistrationStart;
    if (existing != null) return existing;
    late final Future<void> operation;
    operation = _startPushRegistrationOnce().whenComplete(() {
      if (identical(_pushRegistrationStart, operation)) {
        _pushRegistrationStart = null;
      }
    });
    _pushRegistrationStart = operation;
    return operation;
  }

  Future<void> _startPushRegistrationOnce() async {
    final api = _api;
    if (!mounted || !_signedIn || api == null || _mainApi != null) return;
    final registration = await FirebasePushRegistration.start(
      api: api,
      onNotificationTap: _openNotificationsFromPush,
      onForegroundMessage: _showForegroundNotification,
    );
    if (!mounted || !_signedIn || !identical(_api, api)) {
      // Sign-out may race Firebase initialization. If token registration
      // completed after the auth state changed, revoke it before disposal.
      if (registration != null) {
        try {
          await registration.revokeCurrentDevice();
        } catch (_) {
          // Generic push payloads expose no private content; retry on next
          // authenticated startup if the Backend was temporarily unavailable.
        }
        await registration.dispose();
      }
      return;
    }
    final previous = _pushRegistration;
    _pushRegistration = registration;
    if (previous != null && !identical(previous, registration)) {
      await previous.dispose();
    }
  }

  void _showForegroundNotification() {
    if (!mounted || !_signedIn) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: const Text('You have new activity'),
        action: SnackBarAction(
          label: 'View',
          onPressed: _openNotificationsFromPush,
        ),
      ),
    );
  }

  void _openNotificationsFromPush() {
    final api = _api;
    if (!mounted || !_signedIn || api == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NotificationsScreen(api: api),
    ));
  }

  Future<void> _maybePromptSocialEmailConsent() async {
    final api = _api;
    if (!mounted || !_signedIn || api == null || _mainApi != null || _consentPromptChecked) return;
    _consentPromptChecked = true;
    try {
      final response = await api.getMyEmailNotificationPreferences();
      final value = response['data'];
      final data = value is Map ? Map<String, dynamic>.from(value) : response;
      if (!mounted || data['consent_prompt_required'] != true) return;
      final chooseSettings = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Choose your email updates'),
          content: const Text(
            'Would you like Testagram to email you when someone follows you '
            'or when people you follow share a new post? These updates are '
            'optional. Nothing is emailed until you choose the categories '
            'and save your consent.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Choose settings'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (chooseSettings == true) {
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => EmailNotificationSettingsScreen(
            api: api,
            skipInitialPrompt: true,
          ),
        ));
      } else if (chooseSettings == false) {
        await api.updateMyEmailNotificationPreferences(
          newFollowerEmailEnabled: false,
          newPostEmailEnabled: false,
        );
      }
    } catch (_) {
      // Keep social email disabled if the consent state cannot be read or saved.
      _consentPromptChecked = false;
    }
  }

  Future<void> _signOut() async {
    // Wait for a token registration already in flight so a successful
    // registration cannot race past the sign-out revocation step.
    final registrationStart = _pushRegistrationStart;
    if (registrationStart != null) {
      try {
        await registrationStart;
      } catch (_) {
        // Push setup must never prevent account sign-out.
      }
    }
    final pushRegistration = _pushRegistration;
    if (pushRegistration != null) {
      try {
        await pushRegistration.revokeCurrentDevice();
      } catch (_) {
        // Sign-out must remain available during provider/network outages. Push
        // payloads contain only an opaque inbox pointer, never private content.
      }
      await pushRegistration.dispose();
      _pushRegistration = null;
    }
    try {
      await widget.authClient.signOut();
    } catch (error) {
      if (mounted) {
        final message = error is NativeAuthException
            ? error.message
            : 'Testagram could not confirm sign-out. Check your connection and retry.';
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
      // Keep the authenticated shell and its secure refresh credential so the
      // user can retry server-side revocation when connectivity returns. Re-arm
      // push registration because its device token was revoked before logout.
      _startPushRegistration();
      return;
    }
    _api?.close();
    _mainApi?.close();
    if (mounted) {
      setState(() {
        _signedIn = false;
        _consentPromptChecked = false;
        _restoreError = null;
        _api = null;
        _mainApi = null;
      });
    }
  }

  @override
  void dispose() {
    _deepLinkSubscription?.cancel();
    final pushRegistration = _pushRegistration;
    if (pushRegistration != null) {
      unawaited(pushRegistration.dispose());
    }
    _api?.close();
    _mainApi?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_restoreError != null && !_signedIn) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(Icons.link_off_rounded,
                        size: 48, color: Theme.of(context).colorScheme.error),
                    const SizedBox(height: 16),
                    Text('Restoring your secure sign-in',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 10),
                    const Text(
                      'Your saved Testagram session could not be confirmed. Your feed and posting remain locked until the Backend validates the session.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    Text(_restoreError!, textAlign: TextAlign.center),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _loading ? null : _restore,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry connection'),
                    ),
                    TextButton(
                      onPressed: _loading ? null : _signOut,
                      child: const Text('Clear session and return to sign in'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (!_signedIn) {
      return AuthScreen(
        authClient: widget.authClient,
        onSignedIn: _onSignedIn,
        initialDeepLink: _pendingDeepLink,
        enableIdentityRegistration: AppConfig.enableIdentityRegistrationUi,
      );
    }
    if (_mainApi != null) {
      return MainBloggerShell(api: _mainApi!, onSignOut: _signOut, initialDeepLink: _pendingDeepLink);
    }
    return MainShell(
      api: _api!,
      initialDeepLink: _pendingDeepLink,
      onSignOut: _signOut,
      themeMode: widget.themeMode,
      onThemeModeChanged: widget.onThemeModeChanged,
    );
  }
}

class _ConfigurationRequired extends StatelessWidget {
  const _ConfigurationRequired();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.settings_suggest_outlined, size: 48),
                  SizedBox(height: 16),
                  Text('Testagram needs a valid HTTPS Backend URL and site URL before it can start.'),
                ],
              ),
            ),
          ),
        ),
      );
}
