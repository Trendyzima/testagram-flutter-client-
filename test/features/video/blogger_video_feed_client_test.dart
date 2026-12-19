import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testagram/features/video/blogger_video_feed_screen.dart';

void main() {
  test('parses Blogger public video feed and ignores non-Blogger sources', () async {
    final client = BloggerVideoFeedClient(
      Uri.parse('https://api.blueski.top'),
      client: MockClient((request) async {
        expect(request.url.path, '/api/public/videos');
        return http.Response(jsonEncode({
          'feed': {
            'entry': [
              {
                'provider': 'blogger',
                'id': {r'$t': 'https://creator.blogspot.com/2026/12/video.html'},
                'title': {r'$t': 'My Blogger video'},
                'content': {r'$t': '<div><p>A short clip from the creator.</p></div>'},
                'author': [{'name': {r'$t': 'Creator'}}],
                'link': [{'rel': 'alternate', 'href': 'https://creator.blogspot.com/2026/12/video.html'}],
                r'media$thumbnail': {'url': 'https://blogger.googleusercontent.com/thumb.jpg'},
              },
              {
                'provider': 'youtube',
                'id': {r'$t': 'https://youtube.com/watch?v=abcdefghijk'},
                'title': {r'$t': 'External video'},
              },
            ],
          },
        }), 200);
      }),
    );

    final posts = await client.loadVideos();
    expect(posts, hasLength(1));
    expect(posts.single.title, 'My Blogger video');
    expect(posts.single.author, 'Creator');
    expect(posts.single.description, 'A short clip from the creator.');
    expect(posts.single.postKey, 'https://creator.blogspot.com/2026/12/video.html');
    expect(posts.single.thumbnailUrl, 'https://blogger.googleusercontent.com/thumb.jpg');
    client.close();
  });


  test('requests later Blogger Reels pages using the Main public-video offset', () async {
    final client = BloggerVideoFeedClient(
      Uri.parse('https://api.blueski.top'),
      client: MockClient((request) async {
        expect(request.url.queryParameters, {'maxResults': '30', 'startIndex': '31'});
        return http.Response(jsonEncode({'feed': {'entry': []}}), 200);
      }),
    );
    expect(await client.loadVideos(startIndex: 31), isEmpty);
    client.close();
  });

  test('resolves only range-verified direct Blogger CDN URLs for native playback', () async {
    final client = BloggerVideoFeedClient(
      Uri.parse('https://api.blueski.top'),
      client: MockClient((request) async => http.Response(jsonEncode({
        'provider': 'blogger',
        'resolved': true,
        'playerMode': 'native',
        'rangeVerified': true,
        'mimeType': 'video/mp4',
        'videoUrl': 'https://blogger.googleusercontent.com/img/b/R29vZ2xl/clip.mp4',
      }), 200)),
    );

    final playback = await client.resolve('https://creator.blogspot.com/video-post.html');
    expect(playback.mode, BloggerPlaybackMode.native);
    expect(BloggerVideoFeedClient.isDirectBloggerUrl(playback.url), isTrue);
    client.close();
  });

  test('rejects direct Blogger media without verified byte-range support', () async {
    final client = BloggerVideoFeedClient(
      Uri.parse('https://api.blueski.top'),
      client: MockClient((request) async => http.Response(jsonEncode({
        'provider': 'blogger',
        'resolved': true,
        'playerMode': 'native',
        'rangeVerified': false,
        'mimeType': 'video/mp4',
        'videoUrl': 'https://blogger.googleusercontent.com/img/b/R29vZ2xl/clip.mp4',
      }), 200)),
    );

    await expectLater(
      client.resolve('https://creator.blogspot.com/video-post.html'),
      throwsFormatException,
    );
    client.close();
  });

  test('resolves Blogger token player without inventing a direct media URL', () async {
    final client = BloggerVideoFeedClient(
      Uri.parse('https://api.blueski.top'),
      client: MockClient((request) async => http.Response(jsonEncode({
        'provider': 'blogger',
        'resolved': true,
        'playerMode': 'blogger_native',
        'rangeVerified': false,
        'mimeType': 'video/x-blogger-embed',
        'videoUrl': 'https://www.blogger.com/video.g?token=opaque-token',
      }), 200)),
    );

    final playback = await client.resolve('https://creator.blogspot.com/video-post.html');
    expect(playback.mode, BloggerPlaybackMode.bloggerNative);
    expect(playback.url.toString(), 'https://www.blogger.com/video.g?token=opaque-token');
    client.close();
  });

  test('accepts only Blogger native token players and rejects YouTube URLs', () async {
    expect(BloggerVideoFeedClient.isBloggerNativePlayerUrl(
      Uri.parse('https://www.blogger.com/video.g?token=opaque-token')), isTrue);
    expect(BloggerVideoFeedClient.isBloggerNativePlayerUrl(
      Uri.parse('https://www.youtube.com/embed/abcdefghijk')), isFalse);
    expect(BloggerVideoFeedClient.isDirectBloggerUrl(
      Uri.parse('https://attacker.example/clip.mp4')), isFalse);
  });
}
