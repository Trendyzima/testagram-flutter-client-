class AppConfig {
  const AppConfig._();

  static const termsVersion = String.fromEnvironment(
    'TESTAGRAM_TERMS_VERSION',
    defaultValue: '2026-11-11',
  );
  static const privacyVersion = String.fromEnvironment(
    'TESTAGRAM_PRIVACY_VERSION',
    defaultValue: '2026-11-11',
  );
  static const backendApiUrl = String.fromEnvironment(
    'TESTAGRAM_API_URL',
    defaultValue: 'https://api.flixnet.testagram.site',
  );
  static const siteUrl = String.fromEnvironment(
    'TESTAGRAM_SITE_URL',
    defaultValue: 'https://testagram.site',
  );

  // Firebase client configuration is public app metadata, supplied per native
  // platform at build time. Provider service-account and APNs signing secrets
  // remain exclusively in the Backend deployment environment.
  static const firebaseProjectId = String.fromEnvironment(
    'TESTAGRAM_FIREBASE_PROJECT_ID',
  );
  static const firebaseMessagingSenderId = String.fromEnvironment(
    'TESTAGRAM_FIREBASE_MESSAGING_SENDER_ID',
  );
  static const firebaseAndroidApiKey = String.fromEnvironment(
    'TESTAGRAM_FIREBASE_ANDROID_API_KEY',
  );
  static const firebaseAndroidAppId = String.fromEnvironment(
    'TESTAGRAM_FIREBASE_ANDROID_APP_ID',
  );
  static const firebaseIosApiKey = String.fromEnvironment(
    'TESTAGRAM_FIREBASE_IOS_API_KEY',
  );
  static const firebaseIosAppId = String.fromEnvironment(
    'TESTAGRAM_FIREBASE_IOS_APP_ID',
  );
  static const firebaseIosBundleId = String.fromEnvironment(
    'TESTAGRAM_FIREBASE_IOS_BUNDLE_ID',
    defaultValue: 'com.testagram.app',
  );


  // Public identity-review enrollment is deliberately disabled in every build.
  // Re-enabling it requires an explicit reviewed source change and CI policy update;
  // no --dart-define or deployment environment variable can turn it back on.
  static const enableIdentityRegistrationUi = false;

  static const enableTvCatalogue = bool.fromEnvironment(
    'TESTAGRAM_TV_ENABLED',
    defaultValue: false,
  );

  static const tvPlaybackHostsRaw = String.fromEnvironment(
    'TESTAGRAM_TV_PLAYBACK_HOSTS',
    defaultValue: 'media.testagram.site',
  );

  static Set<String> get tvPlaybackHosts => tvPlaybackHostsRaw
      .split(',')
      .map((host) => host.trim().toLowerCase())
      .where((host) => host.isNotEmpty)
      .toSet();

  // Legacy TV/HLS endpoints are retained only for compatibility during migration.
  // The production Blogger video feed uses mainWorkerOrigin and never depends on YouTube.
  static String get videoApiUrl => backendApiUrl;
  static Uri get videoApiOrigin => backendOrigin;

  static bool get isConfigured =>
      _isHttpsUrl(backendApiUrl) && _isHttpsUrl(siteUrl);

  static Uri get backendOrigin => Uri.parse(backendApiUrl);

  /// Main Blogger-first Worker origin. Public video discovery and playback
  /// resolve through the authoritative Main repository, not the legacy HLS API.
  static Uri get mainWorkerOrigin => backendOrigin;

  static bool _isHttpsUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }
}
