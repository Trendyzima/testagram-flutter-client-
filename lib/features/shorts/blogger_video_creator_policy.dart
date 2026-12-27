class BloggerVideoCreatorPolicy {
  const BloggerVideoCreatorPolicy._();

  /// Opens the signed-in member's own Blogger posts dashboard.
  /// Video upload and publication stay inside Blogger's native editor.
  static Uri editorUri(String blogId) {
    final normalized = blogId.trim();
    if (!RegExp(r'^\d{5,30}$').hasMatch(normalized)) {
      throw ArgumentError.value(blogId, 'blogId', 'Invalid connected Blogger blog');
    }
    return Uri.https('draft.blogger.com', '/blog/posts/$normalized');
  }
}
