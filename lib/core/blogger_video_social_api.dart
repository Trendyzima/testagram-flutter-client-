abstract interface class BloggerVideoSocialApi {
  Future<Map<String, dynamic>> getFeedEngagement(List<String> postKeys);
  Future<Map<String, dynamic>> setPostLiked(String postKey, {required bool liked});
  Future<Map<String, dynamic>> setPostReposted(String postKey, {required bool reposted});
  Future<Map<String, dynamic>> listPostComments(String postKey);
  Future<Map<String, dynamic>> createPostComment(String postKey, String body);
}
