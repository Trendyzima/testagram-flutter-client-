import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/core/backend_api.dart';

void main() {
  test('community directory and event reads use scoped Main routes', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'communities': [], 'events': []}), 200);
      }),
    );
    addTearDown(api.close);

    await api.getCommunities(limit: 20, sort: 'newest');
    await api.getCommunityEvents(communityId: 'community-1');

    expect(requests[0].method, 'GET');
    expect(requests[0].url.path, '/api/communities');
    expect(requests[0].url.queryParameters, {'limit': '20', 'sort': 'newest'});
    expect(requests[1].url.path, '/api/communities/events');
    expect(requests[1].url.queryParameters, {'communityId': 'community-1'});
    expect(requests.every((request) => request.headers['authorization'] == 'Bearer native-token'), isTrue);
  });

  test('event creation, RSVP, attendee reads and cancellation use the existing API contract', () async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true}), 200);
      }),
    );
    addTearDown(api.close);

    final start = DateTime.now().add(const Duration(days: 2));
    await api.createCommunityEvent(
      communityId: 'community-1',
      title: 'Nairobi builders meetup',
      description: 'A practical community session.',
      startsAt: start,
      location: 'Nairobi, Kenya',
      meetingUrl: 'https://meet.example.com/room',
      capacity: 40,
    );
    await api.rsvpCommunityEvent(eventId: 'event-1', status: 'going');
    await api.getCommunityEventAttendees(eventId: 'event-1');
    await api.cancelCommunityEvent(eventId: 'event-1');

    expect(requests.map((request) => request.method), ['POST', 'POST', 'GET', 'POST']);
    expect(requests.map((request) => request.url.path), [
      '/api/communities/events',
      '/api/communities/events/rsvp',
      '/api/communities/events/attendees',
      '/api/communities/events/manage',
    ]);
    final body = jsonDecode(requests[0].body) as Map<String, dynamic>;
    expect(body['communityId'], 'community-1');
    expect(body['title'], 'Nairobi builders meetup');
    expect(body['location'], 'Nairobi, Kenya');
    expect(body['capacity'], 40);
    expect(body['startsAt'], start.toUtc().toIso8601String());
    expect(jsonDecode(requests[1].body), {'eventId': 'event-1', 'status': 'going'});
    expect(requests[2].url.queryParameters, {'eventId': 'event-1'});
    expect(jsonDecode(requests[3].body), {'eventId': 'event-1', 'action': 'cancel'});
  });

  test('event client rejects unsafe meeting URLs and invalid RSVP states before sending', () async {
    var requestCount = 0;
    final api = BackendApi(
      baseUri: Uri.parse('https://api.blueski.top'),
      getAccessToken: ({bool forceRefresh = false}) async => 'native-token',
      client: MockClient((request) async {
        requestCount++;
        return http.Response('{}', 200);
      }),
    );
    addTearDown(api.close);

    expect(
      () => api.createCommunityEvent(
        communityId: 'community-1',
        title: 'Nairobi builders meetup',
        startsAt: DateTime.now().add(const Duration(days: 1)),
        meetingUrl: 'http://insecure.example.com',
      ),
      throwsArgumentError,
    );
    expect(
      () => api.rsvpCommunityEvent(eventId: 'event-1', status: 'maybe'),
      throwsArgumentError,
    );
    expect(requestCount, 0);
  });
}
