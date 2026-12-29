/// Shared typed contract for the existing native knowledge UI.
///
/// MainBloggerApi is used by the current authenticated shell. BackendApi keeps
/// compatibility with the older application shell until that shell is retired;
/// both adapters expose the same Q&A screen contract without sharing backend
/// ownership or changing which API client a shell constructs.
abstract interface class KnowledgeHubApi {
  Future<Map<String, dynamic>> getKnowledgeTopics({String? query, int limit = 30, String? after});
  Future<Map<String, dynamic>> getKnowledgeTopic(String slug);
  Future<Map<String, dynamic>> followKnowledgeTopic(String slug);
  Future<Map<String, dynamic>> unfollowKnowledgeTopic(String slug);
  Future<Map<String, dynamic>> getKnowledgeQuestions({
    int limit = 20,
    String status = 'all',
    bool mine = false,
    bool following = false,
    String? before,
    String? topicSlug,
    bool topicsFollowing = false,
  });
  Future<Map<String, dynamic>> createKnowledgeQuestion({
    required String title,
    String body = '',
    String visibility = 'public',
    String language = '',
    List<String> topicSlugs = const [],
    required String idempotencyKey,
  });
  Future<Map<String, dynamic>> getKnowledgeQuestion(String questionId);
  Future<Map<String, dynamic>> createKnowledgeAnswer({
    required String questionId,
    required String body,
    required String idempotencyKey,
  });
  Future<Map<String, dynamic>> acceptKnowledgeAnswer({
    required String questionId,
    required String answerId,
  });
  Future<Map<String, dynamic>> createKnowledgeAnswerCitation({
    required String answerId,
    required String url,
    String title = '',
    String sourceName = '',
    String excerpt = '',
  });
  Future<Map<String, dynamic>> deleteKnowledgeAnswerCitation({
    required String answerId,
    required String citationId,
  });
}
