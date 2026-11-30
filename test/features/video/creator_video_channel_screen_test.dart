import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/video/creator_video_channel_screen.dart';

void main() {
  testWidgets('public creator channel screen displays channel identity and public videos',
      (tester) async {
    final requests = <http.Request>[];
    final api = BackendApi(
      baseUri: Uri.parse('https://api.testagram.site'),
      getAccessToken: ({bool forceRefresh = false}) async => null,
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({
          'id': '00000000-0000-4000-8000-000000000001',
          'handle': 'creator',
          'name': 'Creator Channel',
          'description': 'Videos from the creator',
          'subscriber_count': 123,
          'video_count': 1,
          'videos': [
            {
              'id': '00000000-0000-4000-8000-000000000002',
              'title': 'A public video',
              'duration_ms': 65000,
              'views': 1200,
              'likes': 34,
            },
          ],
        }), 200);
      }),
    );

    await tester.pumpWidget(MaterialApp(
      home: CreatorVideoChannelScreen(
        api: api,
        channelId: '00000000-0000-4000-8000-000000000001',
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Creator Channel'), findsWidgets);
    expect(find.text('@creator'), findsOneWidget);
    expect(find.text('Videos from the creator'), findsOneWidget);
    expect(find.text('123 Subscribers'), findsOneWidget);
    expect(find.text('A public video'), findsOneWidget);
    expect(requests, hasLength(1));
    expect(requests.single.url.path,
        '/api/video/channels/00000000-0000-4000-8000-000000000001');
    expect(requests.single.headers.containsKey('authorization'), isFalse);

    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text']?.toString();
      }
      return null;
    });
    await tester.tap(find.byTooltip('Copy channel link'));
    await tester.pump();
    expect(copiedText,
        'https://testagram.site/channel/00000000-0000-4000-8000-000000000001');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    api.close();
  });
}
