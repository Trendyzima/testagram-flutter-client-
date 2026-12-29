import 'dart:convert';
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

class _QueueClient extends http.BaseClient {
  _QueueClient(this.responses);
  final List<http.StreamedResponse> responses;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (responses.isEmpty) throw StateError('No test response remains.');
    return responses.removeAt(0);
  }
}

http.StreamedResponse _media(List<int> bytes) => http.StreamedResponse(
  Stream<List<int>>.value(bytes),
  200,
  headers: {
    'content-type': 'video/mp4',
    'content-length': '${bytes.length}',
  },
  contentLength: bytes.length,
);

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

  test('rejects IP literals and local/internal media hosts before network access', () async {
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _FixedClient(http.StreamedResponse(const Stream<List<int>>.empty(), 200)),
    );
    for (final url in <String>[
      'https://127.0.0.1/video.mp4',
      'https://192.168.1.10/video.mp4',
      'https://[::1]/video.mp4',
      'https://router.local/video.mp4',
      'https://media.internal/video.mp4',
      'https://localhost./video.mp4',
      'https://router.local./video.mp4',
      'https://media.internal./video.mp4',
      'https://media.test./video.mp4',
      'https://media.invalid./video.mp4',
    ]) {
      await expectLater(
        store.savePublicMedia(accountId: 'member-1', url: url),
        throwsArgumentError,
      );
    }
    store.dispose();
  });

  test('ignores index rows with path traversal filenames', () async {
    final root = Directory('${tempDirectory.path}/blueski-offline-content-v1');
    await root.create(recursive: true);
    final victim = File('${tempDirectory.path}/victim.mp4');
    await victim.writeAsBytes([1, 2, 3, 4]);
    final index = File('${root.path}/index-v1.json');
    await index.writeAsString(jsonEncode([
      {
        'key': List.filled(64, 'b').join(),
        'account': List.filled(64, 'a').join(),
        'file': '../victim.mp4',
        'bytes': 4,
        'contentType': 'video/mp4',
        'savedAt': 1,
        'lastAccessed': 1,
        'url': 'https://media.example.com/victim.mp4',
      },
      {
        'key': List.filled(64, 'b').join(),
        'account': List.filled(64, 'a').join(),
        'file': '${List.filled(64, "b").join()}..${String.fromCharCode(92)}victim.mp4',
        'bytes': 4,
        'contentType': 'video/mp4',
        'savedAt': 1,
        'lastAccessed': 1,
        'url': 'https://media.example.com/victim.mp4',
      },
    ]));
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _FixedClient(http.StreamedResponse(const Stream<List<int>>.empty(), 200)),
    );
    expect(await store.usedBytes(), 0);
    expect(await victim.exists(), isTrue);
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

  test('keeps saved media isolated between account scopes', () async {
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _QueueClient([_media([1, 2]), _media([3, 4])]),
      deviceBudgetBytes: 16,
      itemLimitBytes: 8,
    );
    const url = 'https://media.example.com/shared.mp4';
    final first = await store.savePublicMedia(accountId: 'member-a', url: url);
    final second = await store.savePublicMedia(accountId: 'member-b', url: url);
    expect(first, isNot(second));
    expect(await store.findSavedPath(accountId: 'member-a', url: url), first);
    expect(await store.findSavedPath(accountId: 'member-b', url: url), second);
    expect(await store.findSavedPath(accountId: 'member-c', url: url), isNull);
    store.dispose();
  });

  test('evicts the least recently accessed media when the device budget is full', () async {
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _QueueClient([
        _media([1, 2, 3, 4]),
        _media([5, 6, 7, 8]),
        _media([9, 10, 11, 12]),
      ]),
      deviceBudgetBytes: 8,
      itemLimitBytes: 4,
    );
    const firstUrl = 'https://media.example.com/first.mp4';
    const secondUrl = 'https://media.example.com/second.mp4';
    const thirdUrl = 'https://media.example.com/third.mp4';
    final first = await store.savePublicMedia(accountId: 'member-a', url: firstUrl);
    await store.savePublicMedia(accountId: 'member-a', url: secondUrl);
    // Refresh the first asset's access time before pressure is applied; this
    // makes the expected LRU victim deterministic rather than relying on
    // millisecond timestamp ordering for two consecutive downloads.
    expect(await store.findSavedPath(accountId: 'member-a', url: firstUrl), first);
    final third = await store.savePublicMedia(accountId: 'member-a', url: thirdUrl);
    expect(await store.usedBytes(), 8);
    expect(await store.findSavedPath(accountId: 'member-a', url: firstUrl), first);
    expect(await store.findSavedPath(accountId: 'member-a', url: secondUrl), isNull);
    expect(await store.findSavedPath(accountId: 'member-a', url: thirdUrl), third);
    store.dispose();
  });

  test('saved media remains readable from local storage without a network client', () async {
    final client = _FixedClient(_media([0, 1, 2, 3, 4, 5]));
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: client,
      deviceBudgetBytes: 32,
      itemLimitBytes: 16,
    );
    const url = 'https://media.example.com/airplane-mode.mp4';
    final savedPath = await store.savePublicMedia(accountId: 'member-offline', url: url);
    store.dispose();

    // Once saved, playback lookup and byte reads are local-only. No HTTP
    // client remains available, modelling the airplane-mode playback path.
    final offlineStore = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _FixedClient(http.StreamedResponse(const Stream<List<int>>.empty(), 503)),
      deviceBudgetBytes: 32,
      itemLimitBytes: 16,
    );
    final resolvedPath = await offlineStore.findSavedPath(
      accountId: 'member-offline', url: url,
    );
    expect(resolvedPath, savedPath);
    expect(await File(resolvedPath!).readAsBytes(), [0, 1, 2, 3, 4, 5]);
    expect(await offlineStore.findSavedPath(
      accountId: 'different-account', url: url,
    ), isNull);
    offlineStore.dispose();
  });

  test('reconciles missing and orphaned media before reporting usage', () async {
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _FixedClient(_media([1, 2, 3])),
      deviceBudgetBytes: 16,
      itemLimitBytes: 8,
    );
    final saved = await store.savePublicMedia(
      accountId: 'member-a',
      url: 'https://media.example.com/saved.mp4',
    );
    await File(saved).delete();

    final root = Directory('${tempDirectory.path}/blueski-offline-content-v1');
    final orphan = File('${root.path}/${List.filled(64, "c").join()}.mp4');
    final partial = File('${root.path}/${List.filled(64, "d").join()}.mp4.part');
    await orphan.writeAsBytes([9, 8]);
    await partial.writeAsBytes([7]);

    expect(await store.usedBytes(), 0);
    expect(await orphan.exists(), isFalse);
    expect(await partial.exists(), isFalse);
    store.dispose();
  });

  test('preserves previous media when index persistence fails during eviction', () async {
    var writes = 0;
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _QueueClient([_media([1, 2, 3, 4]), _media([5, 6, 7, 8])]),
      deviceBudgetBytes: 4,
      itemLimitBytes: 4,
      indexWriter: (file, content) async {
        writes++;
        if (writes == 2) {
          throw const FileSystemException('Simulated index persistence failure.');
        }
        final temporary = File('${file.path}.test-tmp');
        await temporary.writeAsString(content, flush: true);
        await temporary.rename(file.path);
      },
    );
    const firstUrl = 'https://media.example.com/first.mp4';
    const secondUrl = 'https://media.example.com/second.mp4';
    final first = await store.savePublicMedia(accountId: 'member-a', url: firstUrl);

    await expectLater(
      store.savePublicMedia(accountId: 'member-a', url: secondUrl),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File(first).exists(), isTrue);
    expect(await store.findSavedPath(accountId: 'member-a', url: firstUrl), first);
    expect(await store.usedBytes(), 4);
    store.dispose();
  });

  test('failed media responses do not evict previously saved media', () async {
    final store = OfflineContentStore(
      directoryProvider: () async => tempDirectory,
      client: _QueueClient([
        _media([1, 2, 3, 4]),
        http.StreamedResponse(const Stream<List<int>>.empty(), 503),
      ]),
      deviceBudgetBytes: 4,
      itemLimitBytes: 4,
    );
    const firstUrl = 'https://media.example.com/first.mp4';
    final first = await store.savePublicMedia(accountId: 'member-a', url: firstUrl);

    await expectLater(
      store.savePublicMedia(
        accountId: 'member-a',
        url: 'https://media.example.com/unavailable.mp4',
      ),
      throwsA(isA<HttpException>()),
    );
    expect(await File(first).exists(), isTrue);
    expect(await store.findSavedPath(accountId: 'member-a', url: firstUrl), first);
    expect(await store.usedBytes(), 4);
    store.dispose();
  });

}
