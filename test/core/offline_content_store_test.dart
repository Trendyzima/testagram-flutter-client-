import 'dart:io';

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
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDirectory;
  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('blueski-offline-test-');
  });
  tearDown(() async {
    if (await tempDirectory.exists()) await tempDirectory.delete(recursive: true);
  });

  test('enforces a 2 GiB device budget and 512 MiB per-item ceiling', () {
    expect(OfflineContentStore.maxDeviceBytes, 2 * 1024 * 1024 * 1024);
    expect(OfflineContentStore.maxItemBytes, 512 * 1024 * 1024);
  });

  test('rejects non-HTTPS media before touching device storage', () async {
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _FixedClient(http.StreamedResponse(const Stream<List<int>>.empty(), 200)),
    );
    await expectLater(
      store.savePublicMedia(accountId: 'member-1', url: 'http://example.com/video.mp4'),
      throwsArgumentError,
    );
    store.dispose();
  });

  test('rejects empty account scope', () async {
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _FixedClient(http.StreamedResponse(const Stream<List<int>>.empty(), 200)),
    );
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
      headers: const {
        'content-type': 'video/mp4',
        'content-length': '536870913',
      },
      contentLength: 512 * 1024 * 1024 + 1,
    ));
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: client,
    );
    await expectLater(
      store.savePublicMedia(accountId: 'member-1', url: 'https://media.example.com/video.mp4'),
      throwsA(isA<HttpException>()),
    );
    store.dispose();
  });
}
