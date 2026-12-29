import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('Shorts reports canonical post keys through Main moderation intake', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'testagram-session-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'reported': true}), 201);
      }),
    );

    const postKey = 'https://creator.blogspot.com/2026/12/short-video.html';
    final result = await api.reportContent(
      targetType: 'post',
      targetKey: postKey,
      reason: 'Spam or misleading content',
      details: 'This clip contains a deceptive link.',
    );

    expect(result['reported'], isTrue);
    expect(requests, hasLength(1));
    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/reports');
    expect(jsonDecode(requests.single.body), {
      'targetType': 'post',
      'targetKey': postKey,
      'reason': 'Spam or misleading content',
      'details': 'This clip contains a deceptive link.',
    });
    expect(requests.single.headers['authorization'], 'Bearer testagram-session-token');
    api.close();
  });

  test('Shorts reporting rejects invalid input before network access', () {
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'testagram-session-token',
      client: MockClient((_) async => http.Response('{}', 201)),
    );

    expect(() => api.reportContent(
      targetType: 'video', targetKey: 'https://creator.blogspot.com/video', reason: 'Spam',
    ), throwsArgumentError);
    expect(() => api.reportContent(
      targetType: 'post', targetKey: '', reason: 'Spam',
    ), throwsArgumentError);
    expect(() => api.reportContent(
      targetType: 'post', targetKey: 'https://creator.blogspot.com/video', reason: ' ' ,
    ), throwsArgumentError);
    expect(() => api.reportContent(
      targetType: 'post', targetKey: 'https://creator.blogspot.com/video', reason: 'Spam', details: 'x' * 1001,
    ), throwsArgumentError);
    api.close();
  });
}
