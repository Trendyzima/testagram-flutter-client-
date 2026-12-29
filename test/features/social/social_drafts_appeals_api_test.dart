import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('preserves authenticated private drafts and moderation appeals beside canonical Stories', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-social-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true, 'data': {}}), 200);
      }),
    );
    const draftId = '123e4567-e89b-42d3-a456-426614174000';
    const actionId = '323e4567-e89b-42d3-a456-426614174000';
    const appealId = '423e4567-e89b-42d3-a456-426614174000';

    await api.getSocialDrafts();
    await api.createSocialDraft(
      clientDraftId: 'draft-client-0001',
      content: 'private draft',
      visibility: 'private',
      mediaKeys: const ['users/owner/0123456789abcdef0123456789abcdef'],
      pollPayload: const {'question': 'Choose'},
    );
    await api.getSocialDraft(draftId);
    await api.updateSocialDraft(draftId: draftId, content: 'updated');
    await api.deleteSocialDraft(draftId);
    await api.createModerationAppeal(actionId: actionId, reason: 'Please review this decision.');
    await api.getModerationAppealStatus(appealId);

    expect(requests.map((request) => '${request.method} ${request.url.path}').toList(), [
      'GET /api/social/drafts',
      'POST /api/social/drafts',
      'GET /api/social/drafts/$draftId',
      'PUT /api/social/drafts/$draftId',
      'DELETE /api/social/drafts/$draftId',
      'POST /api/social/moderation/appeals',
      'GET /api/social/moderation/appeals/$appealId',
    ]);
    expect(jsonDecode(requests[1].body), {
      'client_draft_id': 'draft-client-0001',
      'content': 'private draft',
      'visibility': 'private',
      'media_keys': ['users/owner/0123456789abcdef0123456789abcdef'],
      'poll_payload': {'question': 'Choose'},
    });
    expect(jsonDecode(requests[5].body), {
      'action_id': actionId,
      'reason': 'Please review this decision.',
    });
    expect(requests.every((request) =>
        request.headers['authorization'] == 'Bearer native-social-token'), isTrue);
    api.close();
  });

  test('rejects malformed private draft and moderation appeal IDs before network access', () {
    var requests = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'jwt',
      client: MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );
    expect(() => api.getSocialDraft('not-a-uuid'), throwsArgumentError);
    expect(() => api.updateSocialDraft(draftId: 'not-a-uuid', content: 'x'), throwsArgumentError);
    expect(() => api.getModerationAppealStatus('not-a-uuid'), throwsArgumentError);
    expect(() => api.createModerationAppeal(actionId: 'not-a-uuid', reason: 'A valid appeal reason'), throwsArgumentError);
    expect(() => api.createSocialDraft(clientDraftId: 'short', content: 'draft'), throwsArgumentError);
    expect(requests, 0);
    api.close();
  });
}
