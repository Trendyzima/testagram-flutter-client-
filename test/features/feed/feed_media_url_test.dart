import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/features/feed/feed_media_url.dart';

void main() {
  group('FeedMediaUrl', () {
    test('preserves direct Blogger Googleusercontent CDN URLs', () {
      const url = 'https://blogger.googleusercontent.com/img/b/R29vZ2xl/asset.webp';
      expect(FeedMediaUrl.normalize(url), url);
    });

    test('preserves legacy Blogger bp.blogspot.com CDN URLs', () {
      const url = 'https://1.bp.blogspot.com/path/video.mp4?token=public';
      expect(FeedMediaUrl.normalize(url), url);
    });

    test('rejects Cloudflare API metadata endpoints as media byte origins', () {\n      expect(FeedMediaUrl.normalize('https://api.blueski.top/media/med_123456789012345678901234'), isNull);\n    });\n\n    test('rejects the retired Testagram custom media host', () {
      expect(
        FeedMediaUrl.normalize('https://media.testagram.site/v1/users/u1/video.mp4'),
        isNull,
      );
    });

    test('rejects unrelated external HTTPS media hosts', () {
      expect(FeedMediaUrl.normalize('https://cdn.example/video.mp4'), isNull);
      expect(
        FeedMediaUrl.normalize('https://blogger.googleusercontent.com.evil.example/a.mp4'),
        isNull,
      );
    });

    test('rejects HTTP, credentials, nonstandard ports, fragments and malformed URLs', () {
      expect(
        FeedMediaUrl.normalize('http://blogger.googleusercontent.com/video.mp4'),
        isNull,
      );
      expect(
        FeedMediaUrl.normalize('https://user:pass@blogger.googleusercontent.com/a.mp4'),
        isNull,
      );
      expect(
        FeedMediaUrl.normalize('https://blogger.googleusercontent.com:8443/a.mp4'),
        isNull,
      );
      expect(
        FeedMediaUrl.normalize('https://blogger.googleusercontent.com/a.mp4#fragment'),
        isNull,
      );
      expect(FeedMediaUrl.normalize('javascript:alert(1)'), isNull);
      expect(FeedMediaUrl.normalize('file:///tmp/video.mp4'), isNull);
      expect(FeedMediaUrl.normalize('https:///missing-host.mp4'), isNull);
      expect(FeedMediaUrl.normalize('  '), isNull);
      expect(FeedMediaUrl.normalize(42), isNull);
    });
  });
}
