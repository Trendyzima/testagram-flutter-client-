import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:testagram/features/video/blogger_video_feed_screen.dart';
import 'package:testagram/core/main_blogger_api.dart';
import 'package:video_player/video_player.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const mainWorkerUrl = String.fromEnvironment('TESTAGRAM_STAGING_MAIN_WORKER_URL');
  const expectedPostUrl = String.fromEnvironment('TESTAGRAM_STAGING_BLOGGER_POST_URL');
  const expectedVideoTitle = String.fromEnvironment('TESTAGRAM_STAGING_VIDEO_TITLE');

  testWidgets(
    'real Android plays and seeks a Blogger-hosted video with the native player',
    (tester) async {
      expect(mainWorkerUrl, isNotEmpty, reason: 'Main Worker origin is required');
      expect(expectedPostUrl, isNotEmpty, reason: 'Exact public Blogger post URL is required');
      expect(expectedVideoTitle, isNotEmpty, reason: 'Exact Blogger video title is required');

      final baseUri = Uri.parse(mainWorkerUrl);
      expect(baseUri.host, isNot('api.blueski.top'),
          reason: 'Android video acceptance must use an isolated non-production Worker');
      final api = MainBloggerApi(
        baseUri: baseUri,
        getAccessToken: ({bool forceRefresh = false}) async => null,
      );
      final client = BloggerVideoFeedClient(api);
      final posts = await client.loadVideos();
      expect(posts, isNotEmpty, reason: 'Main public Blogger video feed must be available');
      expect(posts.first.postKey, expectedPostUrl,
          reason: 'The staging acceptance fixture must be the newest public Blogger video');
      final post = posts.first;
      final playback = await client.resolve(post.postKey);
      expect(playback.mode, BloggerPlaybackMode.native,
          reason: 'This acceptance fixture must expose a verified direct Blogger CDN video URL');
      expect(BloggerVideoFeedClient.isDirectBloggerUrl(playback.url), isTrue);

      await tester.pumpWidget(MaterialApp(
        home: BloggerVideoFeedScreen(api: api),
      ));

      final titleFinder = find.text(expectedVideoTitle);
      final playerFinder = find.byType(VideoPlayer);
      VideoPlayerController? active;
      for (var attempt = 0; attempt < 90; attempt++) {
        await tester.pump(const Duration(seconds: 1));
        if (titleFinder.evaluate().isNotEmpty && playerFinder.evaluate().isNotEmpty) {
          active = tester.widget<VideoPlayer>(playerFinder.first).controller;
          if (active.value.isInitialized && active.value.isPlaying) break;
        }
      }

      expect(titleFinder, findsOneWidget);
      expect(playerFinder, findsOneWidget,
          reason: 'Android must use Flutter video_player / ExoPlayer for direct Blogger media');
      expect(active, isNotNull);
      final controller = active!;
      expect(controller.value.isInitialized, isTrue);
      expect(controller.value.isPlaying, isTrue);
      expect(controller.value.volume, 0,
          reason: 'The first active Reel must autoplay muted without a tap');

      // Background transitions must pause playback and resume the active
      // item automatically, without requiring another user tap.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.value.isPlaying, isFalse,
          reason: 'Native Blogger video must pause when the app backgrounds');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.pump(const Duration(milliseconds: 250));
        if (controller.value.isPlaying) break;
      }
      expect(controller.value.isPlaying, isTrue,
          reason: 'Active Blogger video must resume muted after the app foregrounds');

      // Moving the feed off-screen must stop the current player; returning to
      // the feed must resume the active item without requiring another tap.
      await tester.pumpWidget(MaterialApp(
        home: BloggerVideoFeedScreen(api: api, isActive: false),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.value.isPlaying, isFalse,
          reason: 'Inactive Reels must not continue playing in the background');

      await tester.pumpWidget(MaterialApp(
        home: BloggerVideoFeedScreen(api: api, isActive: true),
      ));
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.pump(const Duration(milliseconds: 250));
        if (controller.value.isPlaying) break;
      }
      expect(controller.value.isPlaying, isTrue,
          reason: 'Returning to Reels must resume muted playback automatically');

      await controller.seekTo(const Duration(seconds: 5));
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.pump(const Duration(milliseconds: 250));
        if (controller.value.position >= const Duration(seconds: 4)) break;
      }
      expect(controller.value.position, greaterThanOrEqualTo(const Duration(seconds: 4)),
          reason: 'Blogger CDN byte-range playback must seek successfully');

      await tester.pumpWidget(const SizedBox.shrink());
      client.close();
      api.close();
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

