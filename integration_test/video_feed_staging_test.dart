import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:testagram/core/backend_api.dart';
import 'package:testagram/features/video/video_feed_screen.dart';
import 'package:video_player/video_player.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const apiOrigin = String.fromEnvironment('TESTAGRAM_STAGING_API_URL');
  const accessToken = String.fromEnvironment('TESTAGRAM_STAGING_ACCESS_TOKEN');
  const expectedVideoId = String.fromEnvironment('TESTAGRAM_STAGING_VIDEO_ID');
  const expectedVideoTitle = String.fromEnvironment('TESTAGRAM_STAGING_VIDEO_TITLE');
  const expectedBloggerVideoUrl = String.fromEnvironment('TESTAGRAM_STAGING_BLOGGER_VIDEO_URL');

  testWidgets(
    'real Android feed plays and seeks a direct Blogger-hosted video without YouTube or HLS',
    (tester) async {
      expect(apiOrigin, isNotEmpty, reason: 'Main Worker API origin must be supplied');
      expect(accessToken, isNotEmpty, reason: 'Short-lived staging access token must be supplied');
      expect(expectedVideoId, isNotEmpty, reason: 'Exact disposable Blogger post ID must be supplied');
      expect(expectedVideoTitle, isNotEmpty, reason: 'Exact disposable Blogger video title must be supplied');
      expect(expectedBloggerVideoUrl, startsWith('https://blogger.googleusercontent.com/'),
          reason: 'Acceptance requires a direct Blogger-hosted file URL');

      final api = BackendApi(
        baseUri: Uri.parse(apiOrigin),
        getAccessToken: ({bool forceRefresh = false}) async => accessToken,
      );
      final items = await api.getVideoFeed();
      final target = items.firstWhere((item) => item['id'] == expectedVideoId);
      expect(target['provider'], 'blogger');
      expect(target['video_url'], expectedBloggerVideoUrl);
      expect(target['native_player_url'], isNull,
          reason: 'This acceptance case exercises direct native playback, not Blogger iframe fallback');

      await tester.pumpWidget(MaterialApp(
        home: VideoFeedScreen(api: api, videoApiBaseUri: null, initialVideos: [target]),
      ));
      final titleFinder = find.text(expectedVideoTitle);
      final playerFinder = find.byType(VideoPlayer);
      VideoPlayerController? controller;
      for (var attempt = 0; attempt < 90; attempt++) {
        await tester.pump(const Duration(seconds: 1));
        if (playerFinder.evaluate().isNotEmpty) {
          controller = tester.widget<VideoPlayer>(playerFinder.first).controller;
          if (controller.value.isInitialized && controller.value.isPlaying) break;
        }
      }
      expect(titleFinder, findsOneWidget);
      expect(playerFinder, findsOneWidget);
      expect(controller, isNotNull);
      expect(controller!.value.isInitialized, isTrue,
          reason: 'Flutter video_player must initialize the original Blogger URL');
      expect(controller.value.isPlaying, isTrue,
          reason: 'Native Blogger media playback must actually start');

      await controller.seekTo(const Duration(seconds: 5));
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.pump(const Duration(milliseconds: 250));
        if (controller.value.position >= const Duration(seconds: 4)) break;
      }
      expect(controller.value.position, greaterThanOrEqualTo(const Duration(seconds: 4)),
          reason: 'Native Blogger playback must seek successfully');

      await tester.pumpWidget(const SizedBox.shrink());
      api.close();
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
