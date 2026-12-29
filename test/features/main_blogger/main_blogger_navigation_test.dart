import 'package:flutter_test/flutter_test.dart';
import 'package:testagram/core/testagram_deep_link.dart';
import 'package:testagram/features/main_blogger/main_blogger_navigation.dart';

void main() {
  group('mainBloggerTabForDeepLink', () {
    test('routes Quora-inspired Ask and knowledge destinations to the dedicated screen', () {
      for (final destination in ['ask', 'knowledge', 'questions']) {
        final link = TestagramDeepLink.parse('testagram://$destination');
        expect(mainBloggerTabForDeepLink(link), 7, reason: destination);
      }
    });

    test('routes list directory and list entity links to Lists and starter packs', () {
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://lists')), 8);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://curation')), 8);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('https://blueski.top/i/lists/123e4567-e89b-42d3-a456-426614174000')), 8);
    });

    test('keeps the existing primary social destinations stable', () {
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://home')), 0);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://explore')), 1);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://events')), 1);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('https://blueski.top/events')), 1);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://search')), 2);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://videos')), 3);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://notifications')), 4);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://messages')), 5);
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://profile')), 6);
    });

    test('keeps compose separate from the Ask workspace', () {
      expect(mainBloggerTabForDeepLink(TestagramDeepLink.parse('testagram://compose')), 9);
    });
  });
}
