abstract interface class BloggerVideoSocialApi {
  Future<Map<String, dynamic>> getPublicVideos({
    int maxResults = 30,
    int startIndex = 1,
  });
  Future<Map<String, dynamic>> resolvePublicBloggerVideo(String postKey);
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys);
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked});
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted});
  Future<Map<String, dynamic>> listPostComments(String postKey);
  Future<Map<String, dynamic>> createPostComment(
    String postKey,
    String body, {
    String? idempotencyKey,
  });
}

/// Optional Main API capability for merging ActivityPub video objects into
/// the same vertical Reels player as Blogger-native videos.
abstract interface class FederatedVideoSocialApi {
  Future<Map<String, dynamic>> getFederatedDiscovery({
    int limit = 60,
    int offset = 0,
  });

  Future<Map<String, dynamic>> setFederatedInteraction({
    required String objectId,
    required String type,
    required bool active,
  });

  Future<Map<String, dynamic>> setFederatedFollow({
    required String actorUrl,
    required bool following,
  });

  Future<Map<String, dynamic>> replyToFederatedPost({
    required String objectId,
    required String content,
  });
}
