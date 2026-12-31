import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/features/video/blogger_video_feed_screen.dart';
import 'package:testagram/features/video/blogger_feed_video_player.dart';

void main() {
  group('Blogger native player URL validation', () {
    test('accepts exactly one sufficiently long token on the HTTPS Blogger player', () {
      final uri = Uri.parse(
        'https://www.blogger.com/video.g?token=0123456789abcdef&origin=creator.example&sig=opaque',
      );
      expect(BloggerVideoPost.isBloggerNativePlayerUrl(uri), isTrue);
    });

    test('rejects missing, duplicate, short and non-HTTPS tokens', () {
      for (final value in [
        'https://www.blogger.com/video.g?origin=creator.example',
        'https://www.blogger.com/video.g?token=0123456789abcdef&token=abcdef0123456789',
        'https://www.blogger.com/video.g?token=short',
        'http://www.blogger.com/video.g?token=0123456789abcdef',
        'https://attacker.example/video.g?token=0123456789abcdef',
      ]) {
        expect(
          BloggerVideoPost.isBloggerNativePlayerUrl(Uri.parse(value)),
          isFalse,
          reason: value,
        );
      }
    });
  });

  group('Federated video attachment validation', () {
    Map<String, dynamic> post(String mediaUrl) => {
      'id': 'https://social.example/objects/1',
      'url': 'https://social.example/posts/1',
      'actorUrl': 'https://social.example/users/alice',
      'attachments': [
        {'type': 'Video', 'mediaType': 'video/mp4', 'url': mediaUrl},
      ],
    };

    test('accepts HTTPS public media URLs', () {
      final result = BloggerVideoPost.fromFederated(
        post('https://cdn.social.example/media/clip.mp4'),
      );
      expect(result, isNotNull);
      expect(result!.videoUrl, 'https://cdn.social.example/media/clip.mp4');
      expect(result.isFederated, isTrue);
    });

    test('rejects localhost, private-address literals and insecure media URLs', () {
      for (final value in [
        'http://cdn.social.example/media/clip.mp4',
        'https://localhost/media/clip.mp4',
        'https://127.0.0.1/media/clip.mp4',
        'https://10.0.0.8/media/clip.mp4',
        'https://media.example.test/clip.mp4',
      ]) {
        expect(
          BloggerVideoPost.fromFederated(post(value)),
          isNull,
          reason: value,
        );
      }
    });
  });
  group('Ordinary Blogger feed video URL validation', () {
    test('accepts HTTPS Blogger CDN media without rewriting its signed query', () {
      const url = 'https://blogger.googleusercontent.com/video/clip.mp4?token=opaque%2Fvalue&sig=provider';
      expect(BloggerFeedVideoPlayer.isTrustedBloggerMediaUrl(url), isTrue);
    });

    test('rejects untrusted and unsafe media origins', () {
      for (final url in [
        'http://blogger.googleusercontent.com/video/clip.mp4',
        'https://attacker.example/video/clip.mp4',
        'https://user@blogger.googleusercontent.com/video/clip.mp4',
        'https://blogger.googleusercontent.com:8443/video/clip.mp4',
        'https://blogger.googleusercontent.com/video/clip.mp4#fragment',
      ]) {
        expect(BloggerFeedVideoPlayer.isTrustedBloggerMediaUrl(url), isFalse,
            reason: url);
      }
    });
  });

}
