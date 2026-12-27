import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('ActivityPub Like and Announce actions use signed-interaction API contract', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.example.test'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'active': request.method == 'POST', 'queued': true}), 200);
      }),
    );

    final like = await api.setRemoteFederatedInteraction(
      objectId: 'https://remote.example/objects/post-1',
      type: 'Like',
      active: true,
    );
    final boost = await api.setRemoteFederatedInteraction(
      objectId: 'https://remote.example/objects/post-1',
      type: 'Announce',
      active: false,
    );

    expect(like['active'], isTrue);
    expect(boost['active'], isFalse);
    expect(requests.map((request) => request.method), ['POST', 'DELETE']);
    expect(requests.map((request) => request.url.path), [
      '/api/federation/interactions',
      '/api/federation/interactions',
    ]);
    expect(jsonDecode(requests.first.body), {
      'objectId': 'https://remote.example/objects/post-1',
      'type': 'Like',
    });
    expect(jsonDecode(requests.last.body), {
      'objectId': 'https://remote.example/objects/post-1',
      'type': 'Announce',
    });
    expect(requests.every((request) => request.headers['authorization'] == 'Bearer native-session'), isTrue);
    api.close();
  });

  test('remote reply and follow use canonical ActivityPub endpoints', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.example.test'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/federation/replies') {
          return http.Response(jsonEncode({'published': true}), 202);
        }
        if (request.method == 'POST') {
          return http.Response(jsonEncode({'following': false, 'pending': true}), 202);
        }
        return http.Response(jsonEncode({'following': false}), 200);
      }),
    );

    final reply = await api.replyToRemoteFederatedPost(
      objectId: 'https://remote.example/objects/post-2',
      content: 'A native reply from Testagram.',
    );
    final follow = await api.setRemoteActivityPubFollow(
      actorUrl: 'https://remote.example/users/alex',
      following: true,
    );
    final unfollow = await api.setRemoteActivityPubFollow(
      actorUrl: 'https://remote.example/users/alex',
      following: false,
    );

    expect(reply['published'], isTrue);
    expect(follow['pending'], isTrue);
    expect(unfollow['following'], isFalse);
    expect(requests.map((request) => request.url.path), [
      '/api/federation/replies',
      '/api/federation/follow',
      '/api/federation/follow',
    ]);
    expect(requests.map((request) => request.method), ['POST', 'POST', 'DELETE']);
    expect(jsonDecode(requests.first.body), {
      'objectId': 'https://remote.example/objects/post-2',
      'content': 'A native reply from Testagram.',
    });
    expect(jsonDecode(requests[1].body), {'actorUrl': 'https://remote.example/users/alex'});
    expect(jsonDecode(requests[2].body), {'actorUrl': 'https://remote.example/users/alex'});
    api.close();
  });

  test('remote interaction methods reject unsafe or unsupported inputs before network access', () async {
    var requests = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.example.test'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-session',
      client: MockClient((request) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );

    expect(
      () => api.setRemoteFederatedInteraction(
        objectId: 'http://127.0.0.1/private',
        type: 'Like',
        active: true,
      ),
      throwsArgumentError,
    );
    expect(
      () => api.setRemoteFederatedInteraction(
        objectId: 'https://remote.example/post',
        type: 'Delete',
        active: true,
      ),
      throwsArgumentError,
    );
    expect(
      () => api.replyToRemoteFederatedPost(
        objectId: 'https://remote.example/post',
        content: '   ',
      ),
      throwsArgumentError,
    );
    expect(
      () => api.setRemoteActivityPubFollow(
        actorUrl: 'https://remote.example/users/alex?redirect=elsewhere',
        following: true,
      ),
      throwsArgumentError,
    );
    expect(requests, 0);
    api.close();
  });
}
