import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/core/app_config.dart';

void main() {
  group('Video API origin', () {
    test('uses the canonical Backend origin for video operations', () {
      expect(AppConfig.videoApiOrigin, AppConfig.backendOrigin);
      expect(AppConfig.videoApiUrl, AppConfig.backendApiUrl);
      expect(AppConfig.videoApiOrigin.host, 'api.flixnet.testagram.site');
    });
  });

  group('Main Worker origin', () {
    test('uses the authoritative Main Worker custom domain for public Blogger media', () {
      expect(AppConfig.mainWorkerOrigin, AppConfig.backendOrigin);
      expect(AppConfig.mainWorkerOrigin.host, 'api.flixnet.testagram.site');
    });
  });

  group('Native Firebase configuration', () {
    test('remains disabled when public Firebase build options are absent', () {
      expect(AppConfig.firebaseProjectId, isEmpty);
      expect(AppConfig.firebaseMessagingSenderId, isEmpty);
      expect(AppConfig.firebaseAndroidApiKey, isEmpty);
      expect(AppConfig.firebaseAndroidAppId, isEmpty);
      expect(AppConfig.firebaseIosApiKey, isEmpty);
      expect(AppConfig.firebaseIosAppId, isEmpty);
    });
  });
}
