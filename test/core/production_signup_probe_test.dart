import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Flutter cannot deploy production web and uses Main mobile OAuth', () {
    final pagesWorkflow = File(
      '.github/workflows/deploy-cloudflare-pages-production.yml',
    ).readAsStringSync();
    final authClient = File('lib/core/auth/native_auth_client.dart').readAsStringSync();
    final storeRelease = File('.github/workflows/native-store-release.yml').readAsStringSync();

    expect(pagesWorkflow, contains('if: false'));
    expect(pagesWorkflow, contains('Main owns production web'));
    expect(authClient, contains('/auth/google/mobile/start'));
    expect(authClient, contains('/api/mobile/auth/exchange'));
    expect(authClient, contains('/api/mobile/auth/refresh'));
    expect(authClient, contains('/api/mobile/auth/logout'));
    expect(storeRelease, contains('TESTAGRAM_MOBILE_API_READY'));
    expect(storeRelease, contains('https://api.flixnet.testagram.site'));
  });
}
