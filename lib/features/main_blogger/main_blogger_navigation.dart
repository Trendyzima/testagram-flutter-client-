import '../../core/testagram_deep_link.dart';

/// Maps validated external destinations to the closest first-class tab in the
/// Main-authenticated shell. Entity links open their owning tab; they never
/// bypass Main's authorization or synthesize a private resource identifier.
int? mainBloggerTabForDeepLink(TestagramDeepLink? link) {
  if (link == null) return null;
  switch (link.kind) {
    case TestagramDeepLinkKind.destination:
      return switch (link.destination) {
        'home' || 'following' || 'for-you' || 'for_you' || 'latest' || 'history' || 'saved' || 'post' || 'posts' || 'stories' => 0,
        'explore' || 'news' || 'sports' || 'discover' || 'communities' || 'lists' || 'bookmarks' || 'people' || 'trending' || 'marketplace' || 'feeds' || 'curation' || 'desk' ||
        'knowledge' || 'ask' || 'questions' => 7,
        'polls' || 'spaces' || 'audio-spaces' ||
        'federated' || 'federation' || 'topics' || 'hashtags' || 'pages' || 'questions' || 'thread' => 1,
        'search' => 2,
        'video' || 'videos' || 'watch' || 'live' || 'shorts' || 'media' || 'channel' || 'video-history' => 3,
        'notifications' || 'follow-requests' || 'mentions' => 4,
        'messages' || 'inbox' || 'calls' => 5,
        'profile' || 'settings' || 'creator' || 'about' || 'moderation' || 'monetization' => 6,
        'compose' => 8,
        _ => null,
      };
    case TestagramDeepLinkKind.profileUsername:
    case TestagramDeepLinkKind.profileId:
    case TestagramDeepLinkKind.profileConnections:
    case TestagramDeepLinkKind.profileMedia:
    case TestagramDeepLinkKind.wallet:
      return 6;
    case TestagramDeepLinkKind.post:
      return 0;
    case TestagramDeepLinkKind.thread:
    case TestagramDeepLinkKind.socialList:
    case TestagramDeepLinkKind.hashtag:
      return 1;
    case TestagramDeepLinkKind.videoChannel:
      return 3;
  }
}
