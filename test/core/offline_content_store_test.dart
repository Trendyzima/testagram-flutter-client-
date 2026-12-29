import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:testagram/core/offline_content_store.dart';

class _FixedClient extends http.BaseClient {
  _FixedClient(this.response);
  final http.StreamedResponse response;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async => response;
}

void main() {
  test('rejects non-HTTPS media before touching device storage', () async {
    final store = OfflineContentStore(client: _FixedClient(
      http.StreamedResponse(const Stream<List<int>>.empty(), 200),
    ));
    await expectLater(
      store.savePublicMedia(accountId: 'member-1', url: 'http://example.com/video.mp4'),
      throwsArgumentError,
    );
    store.dispose();
  });

  test('rejects empty account scope', () async {
    final store = OfflineContentStore(client: _FixedClient(
      http.StreamedResponse(const Stream<List<int>>.empty(), 200),
    ));
    await expectLater(
      store.savePublicMedia(accountId: ' ', url: 'https://media.example.com/video.mp4'),
      throwsArgumentError,
    );
    store.dispose();
  });

  test('rejects media whose declared size exceeds the per-item limit', () async {
    final client = _FixedClient(http.StreamedResponse(
      const Stream<List<int>>.empty(),
      200,
      headers: const {'content-type': 'video/mp4'},
      contentLength: 512 * 1024 * 1024 + 1,
    ));
    final store = OfflineContentStore(client: client);
    await expectLater(
      store.savePublicMedia(accountId: 'member-1', url: 'https://media.example.com/video.mp4'),
      throwsA(isA<HttpException>()),
    );
    store.dispose();
  });
}
