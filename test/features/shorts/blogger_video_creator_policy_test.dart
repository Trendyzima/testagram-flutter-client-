import 'package:flutter_test/flutter_test.dart';
import 'package:testagram_flutter/features/shorts/blogger_video_creator_policy.dart';

void main() {
  test('opens the selected member-owned Blogger posts dashboard', () {
    final uri = BloggerVideoCreatorPolicy.editorUri('1234567890123456789');
    expect(uri.scheme, 'https');
    expect(uri.host, 'draft.blogger.com');
    expect(uri.path, '/blog/posts/1234567890123456789');
  });

  test('rejects malformed or non-numeric Blogger blog IDs', () {
    expect(() => BloggerVideoCreatorPolicy.editorUri(''), throwsArgumentError);
    expect(() => BloggerVideoCreatorPolicy.editorUri('not-a-blog-id'), throwsArgumentError);
    expect(() => BloggerVideoCreatorPolicy.editorUri('123/456'), throwsArgumentError);
  });
}
