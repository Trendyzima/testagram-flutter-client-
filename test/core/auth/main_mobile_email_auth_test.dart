import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/auth/native_auth_client.dart';
import 'package:testagram/features/auth/auth_legal_documents.dart';

class _MemoryStorage implements NativeAuthStorage {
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

void main() {
  const origin = 'https://api.testagram.site';
  final access = List<String>.filled(64, 'a').join();
  final refresh = List<String>.filled(64, 'r').join();

  Map<String, dynamic> session() => {
        'ok': true,
        'data': {
          'access_token': access,
          'refresh_token': refresh,
          'expires_in': 900,
          'refresh_expires_in': 2592000,
          'token_type': 'Bearer',
        },
      };

  test('fails closed when Main reports email/password capability disabled', () async {
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: _MemoryStorage(),
      httpClient: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/auth/capabilities');
        return http.Response(
          jsonEncode({'ok': true, 'data': {'emailPasswordEnabled': false}}),
          200,
        );
      }),
    );

    expect(await client.emailPasswordEnabled(), isFalse);
    client.close();
  });

  test('enables email/password only when Main capability is explicitly true', () async {
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: _MemoryStorage(),
      httpClient: MockClient((request) async => http.Response(
            jsonEncode({'ok': true, 'data': {'emailPasswordEnabled': true}}),
            200,
          )),
    );

    expect(await client.emailPasswordEnabled(), isTrue);
    client.close();
  });

  test('signup sends normalized identity and current legal consent versions', () async {
    final requests = <http.Request>[];
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: _MemoryStorage(),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {'verification_required': true}}), 202);
      }),
    );

    await client.signUp(
      email: ' New.Member@Example.Test ',
      username: '@New_Member',
      password: 'StrongPassword-123!',
      termsAccepted: true,
      privacyAccepted: true,
      ageConfirmed: true,
      termsVersion: '2026-12-22.1',
      privacyVersion: '2026-12-22.1',
    );

    final request = requests.single;
    expect(request.url.path, '/api/auth/signup');
    expect(request.headers['X-Testagram-Client'], 'mobile');
    expect(jsonDecode(request.body), {
      'email': 'new.member@example.test',
      'username': 'new_member',
      'password': 'StrongPassword-123!',
      'terms_accepted': true,
      'privacy_accepted': true,
      'age_confirmed': true,
      'terms_version': '2026-12-22.1',
      'privacy_version': '2026-12-22.1',
    });
    client.close();
  });

  test('resends verification and verifies a one-time token', () async {
    final requests = <http.Request>[];
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: _MemoryStorage(),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {}}), 200);
      }),
    );

    await client.resendVerification(' Member@Example.Test ');
    await client.verifyEmail('a'.padRight(48, 'b'), email: 'Member@Example.Test');

    expect(requests.map((r) => r.url.path), [
      '/api/auth/resend-verification',
      '/api/auth/verify-email',
    ]);
    expect(jsonDecode(requests[0].body), {'email': 'member@example.test'});
    expect(jsonDecode(requests[1].body), {
      'token': 'a'.padRight(48, 'b'),
      'email': 'member@example.test',
    });
    expect(requests.every((r) => r.headers['X-Testagram-Client'] == 'mobile'), isTrue);
    client.close();
  });

  test('mobile password login persists only the refresh token', () async {
    final storage = _MemoryStorage();
    late http.Request login;
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: storage,
      httpClient: MockClient((request) async {
        login = request;
        return http.Response(jsonEncode(session()), 200);
      }),
    );

    await client.signIn(email: ' Member@Example.Test ', password: 'StrongPassword-123!');
    expect(login.url.path, '/api/auth/login');
    expect(login.headers['X-Testagram-Client'], 'mobile');
    expect(jsonDecode(login.body), {
      'email': 'member@example.test',
      'password': 'StrongPassword-123!',
    });
    expect(storage.values, {'testagram.main.mobile.refresh.v1': refresh});
    expect(await client.accessToken(), access);
    client.close();
  });

  test('preserves backend error codes for verification-required states', () async {
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: _MemoryStorage(),
      httpClient: MockClient((request) async => http.Response(
            jsonEncode({
              'ok': false,
              'error': {
                'code': 'EMAIL_VERIFICATION_REQUIRED',
                'message': 'Verify your email before signing in.',
              },
            }),
            403,
          )),
    );

    await expectLater(
      client.signIn(email: 'member@example.test', password: 'StrongPassword-123!'),
      throwsA(isA<NativeAuthException>()
          .having((error) => error.code, 'code', 'EMAIL_VERIFICATION_REQUIRED')
          .having((error) => error.statusCode, 'statusCode', 403)),
    );
    client.close();
  });

  test('password recovery and reset use Main endpoints and clear local session', () async {
    final storage = _MemoryStorage()
      ..values['testagram.main.mobile.refresh.v1'] = refresh;
    final requests = <http.Request>[];
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: storage,
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {'sign_in_required': true}}), 200);
      }),
    );

    await client.requestPasswordReset(' Member@Example.Test ');
    await client.resetPassword(token: 'one-time-reset-token', password: 'NewStrongPassword-456!');

    expect(requests.map((r) => r.url.path), [
      '/api/auth/forgot-password',
      '/api/auth/reset-password',
    ]);
    expect(jsonDecode(requests[0].body), {'email': 'member@example.test'});
    expect(jsonDecode(requests[1].body), {
      'token': 'one-time-reset-token',
      'password': 'NewStrongPassword-456!',
    });
    expect(storage.values, isEmpty);
    client.close();
  });

  test('mobile sign-out revokes and clears refresh credentials on success', () async {
    final storage = _MemoryStorage()
      ..values['testagram.main.mobile.refresh.v1'] = refresh;
    final paths = <String>[];
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: storage,
      httpClient: MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/api/mobile/auth/refresh') {
          return http.Response(jsonEncode(session()), 200);
        }
        if (request.url.path == '/api/mobile/auth/logout') {
          expect(request.headers['Authorization'], 'Bearer $access');
          expect(jsonDecode(request.body), {'refresh_token': refresh});
          return http.Response('', 204);
        }
        return http.Response('unexpected route', 404);
      }),
    );

    await client.signOut();
    expect(paths, ['/api/mobile/auth/refresh', '/api/mobile/auth/logout']);
    expect(storage.values, isEmpty);
    client.close();
  });

  test('mobile sign-out clears credentials when the server says the session is invalid', () async {
    final storage = _MemoryStorage()
      ..values['testagram.main.mobile.refresh.v1'] = refresh;
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: storage,
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/mobile/auth/refresh') {
          return http.Response(jsonEncode(session()), 200);
        }
        if (request.url.path == '/api/mobile/auth/logout') {
          return http.Response(
            jsonEncode({'ok': false, 'error': {'code': 'INVALID_ACCESS_TOKEN', 'message': 'invalid'}}),
            401,
          );
        }
        return http.Response('unexpected route', 404);
      }),
    );

    await client.signOut();
    expect(storage.values, isEmpty);
    client.close();
  });

  test('mobile sign-out retains credentials for transient revocation failures', () async {
    final storage = _MemoryStorage()
      ..values['testagram.main.mobile.refresh.v1'] = refresh;
    final client = MainMobileAuthClient(
      baseUri: Uri.parse(origin),
      storage: storage,
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/mobile/auth/refresh') {
          return http.Response(jsonEncode(session()), 200);
        }
        if (request.url.path == '/api/mobile/auth/logout') {
          return http.Response('unavailable', 503);
        }
        return http.Response('unexpected route', 404);
      }),
    );

    await expectLater(client.signOut(), throwsA(isA<NativeAuthException>()));
    expect(storage.values['testagram.main.mobile.refresh.v1'], refresh);
    client.close();
  });

  test('native legal document model reads the current Main policy response', () {
    final document = AuthLegalDocument.fromJson({
      'slug': 'terms',
      'title': 'Terms of Service',
      'effectiveDate': '22 December 2026',
      'version': '2026-12-22.1',
      'contentHtml': '<h1>Terms</h1><p>Current &amp; published</p><li>Member-owned Blogger</li>',
    });
    expect(document.version, '2026-12-22.1');
    expect(document.readableText, contains('Current & published'));
    expect(document.readableText, contains('Member-owned Blogger'));
  });
}
