import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/features/profile/profile_social_link.dart';

void main() {
  group('socialProfileUri', () {
    test('normalizes X, Bluesky, Instagram, LinkedIn and Facebook handles', () {
      expect(socialProfileUri('x', '@test_user'), Uri.https('x.com', '/test_user'));
      expect(socialProfileUri('bluesky', 'test.example'), Uri.https('bsky.app', '/profile/test.example'));
      expect(socialProfileUri('instagram', 'test_user'), Uri.https('instagram.com', '/test_user'));
      expect(socialProfileUri('linkedin', 'test-user'), Uri.https('linkedin.com', '/in/test-user'));
      expect(socialProfileUri('facebook', 'test.user'), Uri.https('facebook.com', '/test.user'));
    });

    test('accepts HTTPS Mastodon instance profile URLs and federated handles', () {
      expect(
        socialProfileUri('mastodon', 'https://mastodon.social/@test_user'),
        Uri.parse('https://mastodon.social/@test_user'),
      );
      expect(
        socialProfileUri('mastodon', '@test_user@mastodon.social'),
        Uri.parse('https://mastodon.social/@test_user'),
      );
    });

    test('rejects unsafe schemes, credentials and unsupported hosts', () {
      expect(socialProfileUri('x', 'javascript:alert(1)'), isNull);
      expect(socialProfileUri('x', 'http://x.com/test_user'), isNull);
      expect(socialProfileUri('x', 'https://evil.example/test_user'), isNull);
      expect(socialProfileUri('bluesky', 'https://evil.example/profile/test'), isNull);
      expect(socialProfileUri('facebook', 'https://user:pass@facebook.com/test'), isNull);
      expect(socialProfileUri('instagram', 'bad handle'), isNull);
      expect(socialProfileUri('unknown', 'test_user'), isNull);
    });

    test('rejects empty and overlong values', () {
      expect(socialProfileUri('x', ' '), isNull);
      expect(socialProfileUri('x', List.filled(257, 'a').join()), isNull);
    });
  });
}
