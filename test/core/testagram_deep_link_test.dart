import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/core/testagram_deep_link.dart';
import 'package:testagram/features/main_blogger/main_blogger_navigation.dart';

void main() {
  group('Testagram deep links', () {
    test('resolves canonical username profile URLs', () {
      final cases = [
        'https://blueski.top/@Trendz_01',
        'https://www.blueski.top/u/Trendz_01',
        '/u/Trendz_01',
        'testagram://profile/Trendz_01',
      ];
      for (final value in cases) {
        final link = TestagramDeepLink.parse(value);
        expect(link?.kind, TestagramDeepLinkKind.profileUsername, reason: value);
        expect(link?.username, 'Trendz_01', reason: value);
      }
    });

    test('resolves wallet landing links without accepting payment instructions', () {
      for (final value in [
        'https://blueski.top/wallet',
        '/wallet',
        'testagram://wallet',
      ]) {
        expect(
          TestagramDeepLink.parse(value)?.kind,
          TestagramDeepLinkKind.wallet,
          reason: value,
        );
      }
      expect(TestagramDeepLink.parse('https://blueski.top/wallet?amount=500'), isNull);
      expect(TestagramDeepLink.parse('https://blueski.top/@user?redirect=https://evil.example'), isNull);
      expect(TestagramDeepLink.parse('testagram://wallet?amount=500'), isNull);
    });

    test('resolves canonical hashtag timeline links', () {
      for (final value in [
        'https://blueski.top/tags/KenyaTech',
        'https://www.blueski.top/tags/BuildInPublic',
        '/tags/KenyaTech',
        'testagram://tag/KenyaTech',
      ]) {
        final link = TestagramDeepLink.parse(value);
        expect(link?.kind, TestagramDeepLinkKind.hashtag, reason: value);
        expect(link?.tag, value.contains('BuildInPublic') ? 'BuildInPublic' : 'KenyaTech',
            reason: value);
      }
      for (final value in [
        'https://blueski.top/tags/bad%20tag',
        'https://blueski.top/tags/',
        'https://blueski.top/tags/a?redirect=https://evil.example',
        'https://evil.example/tags/KenyaTech',
      ]) {
        expect(TestagramDeepLink.parse(value), isNull, reason: value);
      }
    });

    test('accepts only canonical UUID profile links', () {
      const id = '123e4567-e89b-42d3-a456-426614174000';
      final link = TestagramDeepLink.parse('https://blueski.top/profile/$id');
      expect(link?.kind, TestagramDeepLinkKind.profileId);
      expect(link?.userId, id);
      expect(TestagramDeepLink.parse('https://blueski.top/profile/not-a-uuid'), isNull);
    });

    test('rejects untrusted hosts, schemes, redirects and malformed handles', () {
      for (final value in [
        'http://blueski.top/@user',
        'https://evil.example/@user',
        'https://testagram.site/@user',
        'https://www.testagram.site/@user',
        'https://blueski.top.evil.example/@user',
        'https://user@evil.example/@user',
        'javascript:alert(1)',
        '//evil.example/@user',
        'https://blueski.top/@bad%20name',
        'https://blueski.top/@a',
        'https://blueski.top/transfer?to=someone&amount=1',
        'https://blueski.top/@user#fragment',
      ]) {
        expect(TestagramDeepLink.parse(value), isNull, reason: value);
      }
    });

    test('resolves first-class X-style Testagram destinations', () {
      const routes = {
        '/home': 'home',
        '/following': 'following',
        '/for-you': 'for-you',
        '/latest': 'latest',
        '/media': 'media',
        '/discover': 'discover',
        '/compose/post': 'compose',
        '/explore': 'explore',
        '/communities': 'communities',
        '/topics': 'topics',
        '/questions': 'questions',
        '/events': 'events',
        '/videos': 'videos',
        '/watch': 'watch',
        '/live': 'live',
        '/spaces': 'spaces',
        '/audio-spaces': 'audio-spaces',
        '/follow-requests': 'follow-requests',
        '/history': 'history',
        '/federated': 'federated',
        '/search': 'search',
        '/notifications': 'notifications',
        '/messages': 'messages',
        '/inbox': 'inbox',
        '/i/bookmarks': 'bookmarks',
        '/i/lists': 'lists',
        '/lists': 'lists',
        '/settings': 'settings',
        '/settings/federation': 'federation',
        '/knowledge': 'knowledge',
        '/ask': 'ask',
        '/video': 'video',
        '/shorts': 'shorts',
        '/threads': 'threads',
        '/polls': 'polls',
        '/calls': 'calls',
        '/creator': 'creator',
        '/hashtags': 'hashtags',
      };
      for (final entry in routes.entries) {
        final link = TestagramDeepLink.parse(entry.key);
        expect(link?.kind, TestagramDeepLinkKind.destination, reason: entry.key);
        expect(link?.destination, entry.value, reason: entry.key);
      }
      expect(TestagramDeepLink.parse('testagram://messages')?.destination, 'messages');
      expect(TestagramDeepLink.parse('testagram://events')?.destination, 'events');
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/events')), 1);
      expect(TestagramDeepLink.parse('testagram://compose/post')?.destination, 'compose');
      expect(TestagramDeepLink.parse('/i/communities')?.destination, 'communities');
      expect(TestagramDeepLink.parse('testagram://spaces')?.destination, 'spaces');
      expect(TestagramDeepLink.parse('/i/spaces')?.destination, 'spaces');
      expect(TestagramDeepLink.parse('https://evil.example/messages'), isNull);
      expect(TestagramDeepLink.parse('/messages?redirect=https://evil.example'), isNull);
    });

    test('resolves post and profile connection routes with validated identifiers', () {
      const postId = '123e4567-e89b-42d3-a456-426614174000';
      final post = TestagramDeepLink.parse('/post/$postId');
      expect(post?.kind, TestagramDeepLinkKind.post);
      expect(post?.postId, postId);
      final status = TestagramDeepLink.parse('/@Trendz_01/status/$postId');
      expect(status?.kind, TestagramDeepLinkKind.post);
      expect(status?.postId, postId);
      final media = TestagramDeepLink.parse('/@Trendz_01/media');
      expect(media?.kind, TestagramDeepLinkKind.profileMedia);
      expect(media?.username, 'Trendz_01');
      final followers = TestagramDeepLink.parse('/@Trendz_01/followers');
      expect(followers?.kind, TestagramDeepLinkKind.profileConnections);
      expect(followers?.username, 'Trendz_01');
      expect(followers?.connectionKind, 'followers');
      final following = TestagramDeepLink.parse('/@Trendz_01/following');
      expect(following?.connectionKind, 'following');
      final list = TestagramDeepLink.parse('/i/lists/$postId');
      expect(list?.kind, TestagramDeepLinkKind.socialList);
      expect(list?.listId, postId);
      expect(TestagramDeepLink.parse('/i/lists/not-a-uuid'), isNull);
      expect(TestagramDeepLink.parse('/post/not-a-uuid'), isNull);
      expect(TestagramDeepLink.parse('/@Trendz_01/blocked'), isNull);
    });

    test('resolves public creator channel deep links with canonical UUIDs', () {
      const id = '123e4567-e89b-42d3-a456-426614174000';
      for (final value in [
        'https://blueski.top/channel/$id',
        'https://www.blueski.top/channels/$id',
        '/channel/$id',
        '/channels/$id',
        'testagram://channel/$id',
      ]) {
        final link = TestagramDeepLink.parse(value);
        expect(link?.kind, TestagramDeepLinkKind.videoChannel, reason: value);
        expect(link?.channelId, id, reason: value);
      }
      for (final value in [
        '/channel/not-a-uuid',
        'https://evil.example/channel/$id',
        '/channels/$id?redirect=https://evil.example',
      ]) {
        expect(TestagramDeepLink.parse(value), isNull, reason: value);
      }
    });

    test('resolves individual thread detail routes with validated identifiers', () {
      const id = '123e4567-e89b-42d3-a456-426614174000';
      final link = TestagramDeepLink.parse('https://blueski.top/threads/$id');
      expect(link?.kind, TestagramDeepLinkKind.thread);
      expect(link?.threadId, id);
      expect(TestagramDeepLink.parse('/threads/not-a-uuid'), isNull);
    });

    test('rejects oversized input', () {
      expect(TestagramDeepLink.parse('/${List.filled(2049, 'a').join()}'), isNull);
    });
  });

  group('Main-authenticated Flutter shell deep-link destinations', () {
    test('maps supported top-level destinations to visible shell tabs', () {
      const expected = <String, int>{
        'home': 0, 'following': 0, 'for-you': 0, 'latest': 0, 'history': 0,
        'explore': 1, 'discover': 1, 'communities': 1, 'lists': 1,
        'bookmarks': 1, 'knowledge': 1, 'ask': 1, 'polls': 1,
        'spaces': 1, 'audio-spaces': 1, 'federated': 1, 'federation': 1,
        'topics': 1, 'hashtags': 1, 'search': 2,
        'video': 3, 'videos': 3, 'watch': 3, 'live': 3, 'shorts': 3, 'media': 3,
        'notifications': 4, 'follow-requests': 4,
        'messages': 5, 'inbox': 5, 'calls': 5,
        'mentions': 4, 'video-history': 3, 'posts': 0, 'people': 1,
        'trending': 1, 'news': 1, 'sports': 1, 'about': 6, 'moderation': 6, 'marketplace': 1,
        'monetization': 6, 'feeds': 1, 'curation': 1, 'desk': 1,
        'profile': 6, 'settings': 6, 'creator': 6, 'compose': 7,
      };
      for (final entry in expected.entries) {
        expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/${entry.key}')),
            entry.value, reason: entry.key);
      }
    });

    test('maps validated entity links to their owning shell tab', () {
      const id = '123e4567-e89b-42d3-a456-426614174000';
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/@member_one')), 6);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/profile/$id')), 6);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/post/$id')), 0);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/threads/$id')), 1);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/channel/$id')), 3);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/tags/KenyaTech')), 1);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/wallet')), 6);
    });



    test('accepts every current Main web route as a native owning-tab destination', () {
      const routes = <String>[
        'home', 'mentions', 'post', 'videos', 'video-history', 'posts',
        'hashtags', 'search', 'explore', 'news', 'sports', 'notifications', 'messages',
        'profile', 'saved', 'people', 'trending', 'media', 'settings',
        'about', 'pages', 'communities', 'questions', 'moderation',
        'marketplace', 'monetization', 'feeds', 'curation', 'federation', 'desk',
      ];
      for (final route in routes) {
        final link = TestagramDeepLink.parse('https://blueski.top/#/$route');
        expect(mainBloggerTabForDeepLink(link), isNotNull, reason: route);
      }
    });
    test('accepts canonical Main hash deep links and opens the owning tab', () {
      const id = '123e4567-e89b-42d3-a456-426614174000';
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse(
        'https://blueski.top/#/post?key=https%3A%2F%2Fcreator.blogspot.com%2Fpost.html')), 0);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse(
        'https://www.blueski.top/#/profile?userId=$id')), 6);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse(
        'https://blueski.top/#/pages?slug=builders')), 1);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse(
        'https://blueski.top/#/questions?questionId=question-123')), 1);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse(
        'https://blueski.top/#/messages')), 5);
    });

    test('rejects hash routes from untrusted origins and malformed fragments', () {
      expect(TestagramDeepLink.parse('https://evil.example/#/messages'), isNull);
      expect(TestagramDeepLink.parse('https://blueski.top/#//evil.example'), isNull);
      expect(TestagramDeepLink.parse('https://blueski.top/?redirect=x#/messages'), isNull);
    });
    test('rejects malformed and untrusted links without changing the destination', () {
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('https://evil.example/messages')), isNull);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('/unknown-route')), isNull);
      expect(mainBloggerTabForDeepLink(null), isNull);
    });
  });

}
