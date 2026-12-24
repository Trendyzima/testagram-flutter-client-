import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/backend_api.dart';
import '../../core/main_api_client.dart';
import '../discovery/hashtag_screen.dart';
import '../feed/social_post_text.dart';
import '../profile/profile_screen.dart';
import '../video/blogger_video_feed_screen.dart';
import 'post_interactions_screen.dart';

/// Returns a viewer-bound CDN header only for the exact HTTPS URL authorized
/// by Backend. Never infer authorization from a post's visibility or URL path.
Map<String, String>? postDetailMediaHeadersForUrl(
  Map<String, dynamic>? post,
  String url,
) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  final raw = post?['media_auth_headers'];
  if (raw is! Map) return null;
  final authorization = raw[url]?.toString().trim() ?? '';
  if (!authorization.startsWith('Bearer v1.') ||
      authorization.length > 8192 ||
      authorization.contains('\r') ||
      authorization.contains('\n')) {
    return null;
  }
  return {'Authorization': authorization};
}

class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({super.key, required this.api, required this.postId});

  final BackendApi api;
  final String postId;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  Map<String, dynamic>? _post;
  Map<String, dynamic> _interaction = {};
  List<Map<String, dynamic>> _replies = [];
  final _replyController = TextEditingController();
  bool _loading = true;
  bool _loadingReplies = true;
  bool _sending = false;
  bool _acting = false;
  String? _error;
  String? _replyError;

  Map<String, dynamic>? _data(Map<String, dynamic> response) {
    final raw = response['data'];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  @override
  void initState() {
    super.initState();
    _loadPost();
    _loadReplies();
    _recordBrowsingHistory();
  }


  Future<void> _recordBrowsingHistory() async {
    try {
      await widget.api.recordPostView(widget.postId);
    } catch (_) {}
  }

  Future<void> _openPostVideo() async {
    final post = _post;
    final video = (post?['video'] ?? '').toString().trim();
    final uri = Uri.tryParse(video);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    if (post?['provider'] == 'blogger') {
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => BloggerVideoPlayerScreen(
          api: widget.api,
          postKey: video,
          title: (post?['title'] ?? 'Blogger video').toString(),
          author: (post?['author'] ?? 'Testagram creator').toString(),
          description: (post?['content'] ?? '').toString(),
          thumbnailUrl: (post?['image_url'] ?? '').toString().isEmpty
              ? null
              : post?['image_url'].toString(),
        ),
      ));
      return;
    }
    if (post?['provider'] == 'youtube') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  void dispose() {
    _replyController.dispose();
    super.dispose();
  }

  Future<void> _loadPost() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final post = _data(await widget.api.getPost(widget.postId));
      if (post == null || (post['id'] ?? '').toString().isEmpty) {
        throw const BackendApiException('The server returned an invalid post.');
      }
      Map<String, dynamic> interaction = {};
      try {
        interaction = _data(await widget.api.getPostInteractionSummary(widget.postId)) ?? {};
      } catch (_) {
        // Keep the canonical post readable when engagement cache or saved-state
        // services are temporarily unavailable; actions can retry independently.
      }
      if (!mounted) return;
      setState(() {
        _post = post;
        _interaction = interaction;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadReplies() async {
    setState(() {
      _loadingReplies = true;
      _replyError = null;
    });
    try {
      final data = _data(await widget.api.listPostReplies(widget.postId));
      final rows = data?['items'];
      if (data == null || rows is! List) {
        throw const BackendApiException('The server returned an invalid replies response.');
      }
      if (!mounted) return;
      setState(() {
        _replies = rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
      });
    } catch (error) {
      if (mounted) setState(() => _replyError = error.toString());
    } finally {
      if (mounted) setState(() => _loadingReplies = false);
    }
  }

  Future<void> _toggle(String action) async {
    if (_acting || _post == null) return;
    setState(() => _acting = true);
    try {
      final liked = _interaction['is_liked'] == true;
      final reposted = _interaction['is_reposted'] == true;
      final bookmarked = _interaction['is_bookmarked'] == true;
      switch (action) {
        case 'like':
          if (liked) {
            await widget.api.removePostReaction(widget.postId);
          } else {
            await widget.api.reactToPost(widget.postId);
          }
          break;
        case 'repost':
          if (reposted) {
            await widget.api.removePostRepost(widget.postId);
          } else {
            await widget.api.repostPost(widget.postId);
          }
          break;
        case 'bookmark':
          if (bookmarked) {
            await widget.api.removePostBookmark(widget.postId);
          } else {
            await widget.api.bookmarkPost(widget.postId);
          }
          break;
      }
      final updated = _data(await widget.api.getPostInteractionSummary(widget.postId));
      if (updated == null) {
        throw const BackendApiException('The action was sent, but its updated state could not be loaded.');
      }
      if (mounted) setState(() => _interaction = updated);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  void _openHashtag(String tag) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => HashtagScreen(api: widget.api, tag: tag),
    ));
  }

  Future<void> _openMention(String handle) async {
    try {
      final response = _data(await MainApiClient.resolveProfileUsernameOnce(widget.api, handle));
      final raw = response?['profile'] ?? response?['user'] ?? response;
      final userId = raw is Map
          ? (raw['id'] ?? raw['user_id'] ?? '').toString()
          : '';
      if (!mounted) return;
      if (userId.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('@$handle is unavailable or not discoverable.')),
        );
        return;
      }
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ProfileScreen(api: widget.api, userId: userId),
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open @$handle: $error')),
        );
      }
    }
  }

  void _openInteractions(String kind) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PostInteractionsScreen(
          api: widget.api,
          postId: widget.postId,
          kind: kind,
        ),
      ),
    );
  }

  Future<void> _sendReply() async {
    final content = _replyController.text.trim();
    if (content.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _replyError = null;
    });
    try {
      await widget.api.createPostReply(widget.postId, content);
      _replyController.clear();
      await _loadReplies();
      await _loadPost();
    } catch (error) {
      if (mounted) setState(() => _replyError = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _actionButton(IconData icon, String label, String action, bool active) {
    return TextButton.icon(
      onPressed: _acting ? null : () => _toggle(action),
      icon: Icon(icon, color: active ? Theme.of(context).colorScheme.primary : null),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final post = _post;
    final author = post?['profiles'] ?? post?['user_profiles'];
    final authorMap = author is Map ? author : const <String, dynamic>{};
    final name = (authorMap['display_name'] ?? authorMap['username'] ?? 'Testagram user').toString();
    final username = (authorMap['username'] ?? '').toString();
    final imageUrl = (post?['image_url'] ?? '').toString();
    final videoUrl = (post?['video'] ?? '').toString();
    final mediaUrl = imageUrl.isNotEmpty
        ? imageUrl
        : ((post?['media_urls'] is List && (post!['media_urls'] as List).isNotEmpty)
            ? (post['media_urls'] as List).first.toString()
            : '');

    return Scaffold(
      appBar: AppBar(title: const Text('Post')),
      body: _loading && post == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && post == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _loadPost, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : post == null
                  ? const Center(child: Text('Post unavailable.'))
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 24),
                      children: [
                        ListTile(
                          leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                          title: Text(name),
                          subtitle: username.isEmpty ? null : Text('@$username'),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                          child: SocialPostText(
                            text: (post['content'] ?? '').toString(),
                            style: Theme.of(context).textTheme.bodyLarge,
                            onHashtagTap: _openHashtag,
                            onMentionTap: _openMention,
                          ),
                        ),
                        if (mediaUrl.startsWith('http'))
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.network(
                                mediaUrl,
                                headers: postDetailMediaHeadersForUrl(post, mediaUrl),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        if (videoUrl.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                            child: OutlinedButton.icon(
                              onPressed: _openPostVideo,
                              icon: const Icon(Icons.play_circle_outline),
                              label: Text(post['provider'] == 'youtube'
                                  ? 'Open external video source'
                                  : 'Play Blogger video'),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Wrap(
                            alignment: WrapAlignment.spaceAround,
                            children: [
                              _actionButton(
                                _interaction['is_liked'] == true ? Icons.favorite : Icons.favorite_border,
                                (_interaction['likes'] ?? post['likes_count'] ?? 0).toString(),
                                'like',
                                _interaction['is_liked'] == true,
                              ),
                              _actionButton(
                                Icons.repeat,
                                (_interaction['reposts'] ?? post['reposts_count'] ?? 0).toString(),
                                'repost',
                                _interaction['is_reposted'] == true,
                              ),
                              _actionButton(
                                _interaction['is_bookmarked'] == true ? Icons.bookmark : Icons.bookmark_border,
                                'Save',
                                'bookmark',
                                _interaction['is_bookmarked'] == true,
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Wrap(
                            spacing: 8,
                            children: [
                              TextButton(onPressed: () => _openInteractions('likes'), child: const Text('View likes')),
                              TextButton(onPressed: () => _openInteractions('reposts'), child: const Text('View reposts')),
                              TextButton(onPressed: () => _openInteractions('quotes'), child: const Text('View quotes')),
                            ],
                          ),
                        ),
                        const Divider(height: 24),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text('Replies', style: Theme.of(context).textTheme.titleMedium),
                        ),
                        if (_replyError != null)
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              children: [
                                Text(_replyError!),
                                TextButton(onPressed: _loadReplies, child: const Text('Retry')),
                              ],
                            ),
                          ),
                        if (_loadingReplies)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        if (!_loadingReplies && _replies.isEmpty && _replyError == null)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('No replies yet. Start the conversation.'),
                          ),
                        for (final reply in _replies) ...[
                          ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                            title: SocialPostText(
                              text: (reply['content'] ?? '').toString(),
                              style: Theme.of(context).textTheme.bodyMedium,
                              onHashtagTap: _openHashtag,
                              onMentionTap: _openMention,
                            ),
                            subtitle: Text((reply['created_at'] ?? '').toString()),
                          ),
                          _CommentReplyBranch(
                            api: widget.api,
                            rootCommentId: (reply['id'] ?? '').toString(),
                            directCount: int.tryParse('${reply['direct_replies_count'] ?? 0}') ?? 0,
                            depth: 0,
                            onHashtagTap: _openHashtag,
                            onMentionTap: _openMention,
                          ),
                        ],
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _replyController,
                                  minLines: 1,
                                  maxLines: 4,
                                  maxLength: 2000,
                                  decoration: const InputDecoration(
                                    hintText: 'Write a reply',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.filled(
                                onPressed: _sending ? null : _sendReply,
                                tooltip: 'Send reply',
                                icon: _sending
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.send),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
    );
  }
}


/// Lazily loads one level at a time so deep conversations do not trigger
/// unbounded recursive network requests or widget construction.
class _CommentReplyBranch extends StatefulWidget {
  const _CommentReplyBranch({
    required this.api,
    required this.rootCommentId,
    required this.directCount,
    required this.depth,
    required this.onHashtagTap,
    required this.onMentionTap,
    this.parentReplyId,
  });

  final BackendApi api;
  final String rootCommentId;
  final String? parentReplyId;
  final int directCount;
  /// Number of reply ancestors between this composer and the root comment.
  final int depth;
  final ValueChanged<String> onHashtagTap;
  final ValueChanged<String> onMentionTap;

  @override
  State<_CommentReplyBranch> createState() => _CommentReplyBranchState();
}

class _CommentReplyBranchState extends State<_CommentReplyBranch> {
  final _controller = TextEditingController();
  final List<Map<String, dynamic>> _items = [];
  bool _expanded = false;
  bool _loading = false;
  bool _sending = false;
  bool _hasMore = false;
  String? _error;
  String? _afterCreatedAt;
  String? _afterId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Map<String, dynamic> _payload(Map<String, dynamic> response) {
    final raw = response['data'];
    return raw is Map ? Map<String, dynamic>.from(raw) : response;
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _afterCreatedAt = null;
        _afterId = null;
        _hasMore = false;
      }
    });
    try {
      final response = await widget.api.listCommentReplies(
        parentCommentId: widget.parentReplyId == null ? widget.rootCommentId : null,
        parentReplyId: widget.parentReplyId,
        limit: 30,
        afterCreatedAt: reset ? null : _afterCreatedAt,
        afterId: reset ? null : _afterId,
      );
      final data = _payload(response);
      final raw = data['replies'];
      final rows = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      final cursor = data['nextCursor'];
      if (!mounted) return;
      setState(() {
        final known = _items.map((item) => (item['id'] ?? '').toString()).toSet();
        _items.addAll(rows.where((item) => !known.contains((item['id'] ?? '').toString())));
        _hasMore = data['hasMore'] == true && cursor is Map;
        _afterCreatedAt = cursor is Map ? cursor['createdAt']?.toString() : null;
        _afterId = cursor is Map ? cursor['id']?.toString() : null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleExpanded() async {
    final opening = !_expanded;
    setState(() => _expanded = opening);
    if (opening && _items.isEmpty) await _load(reset: true);
  }

  Future<void> _send() async {
    final content = _controller.text.trim();
    if (content.isEmpty || _sending || widget.depth >= 8) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.api.createCommentReply(
        parentCommentId: widget.parentReplyId == null ? widget.rootCommentId : null,
        parentReplyId: widget.parentReplyId,
        content: content,
      );
      _controller.clear();
      await _load(reset: true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.directCount > 0
        ? 'Replies (${widget.directCount})'
        : 'Reply';
    return Padding(
      padding: EdgeInsets.only(left: (widget.depth * 14).clamp(0, 56).toDouble(), right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: _loading ? null : _toggleExpanded,
            icon: Icon(_expanded ? Icons.expand_less : Icons.reply_outlined, size: 18),
            label: Text(_expanded ? 'Hide replies' : label),
          ),
          if (_expanded) ...[
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                    TextButton(onPressed: () => _load(reset: true), child: const Text('Retry')),
                  ],
                ),
              ),
            if (_loading && _items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Center(child: CircularProgressIndicator()),
              ),
            for (final item in _items) ...[
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: const CircleAvatar(radius: 15, child: Icon(Icons.person_outline, size: 17)),
                title: SocialPostText(
                  text: (item['body'] ?? '').toString(),
                  style: Theme.of(context).textTheme.bodyMedium,
                  onHashtagTap: widget.onHashtagTap,
                  onMentionTap: widget.onMentionTap,
                ),
                subtitle: Text((item['created_at'] ?? '').toString()),
              ),
              _CommentReplyBranch(
                api: widget.api,
                rootCommentId: widget.rootCommentId,
                parentReplyId: (item['id'] ?? '').toString(),
                directCount: int.tryParse('${item['replies_count'] ?? 0}') ?? 0,
                depth: widget.depth + 1,
                onHashtagTap: widget.onHashtagTap,
                onMentionTap: widget.onMentionTap,
              ),
            ],
            if (_hasMore)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _loading ? null : () => _load(),
                  child: const Text('Load more replies'),
                ),
              ),
            if (widget.depth < 8)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        minLines: 1,
                        maxLines: 3,
                        maxLength: 2000,
                        decoration: const InputDecoration(
                          hintText: 'Write a nested reply',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      onPressed: _sending ? null : _send,
                      tooltip: 'Send nested reply',
                      icon: _sending
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.send),
                    ),
                  ],
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('Maximum reply depth reached.'),
              ),
          ],
        ],
      ),
    );
  }
}
