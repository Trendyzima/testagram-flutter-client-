import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:testagram_api/testagram_api.dart';

import '../../core/backend_api.dart';
import '../../core/main_api_client.dart';
import '../../core/widgets/testagram_app_bar.dart';
import '../../core/widgets/testagram_state_view.dart';
import '../../core/media/media_upload_policy.dart';
import '../shorts/shorts_screen.dart';
import '../posts/post_detail_screen.dart';
import '../profile/profile_screen.dart';
import '../discovery/hashtag_screen.dart';
import '../discovery/explore_screen.dart';
import 'social_post_text.dart';
import '../federation/remote_post_detail_screen.dart';
import 'feed_media_url.dart';
import 'feed_request_policy.dart';
import 'prepublication_review_store.dart';
import '../stories/backend_stories_strip.dart' as backend_stories;

bool _isCanonicalFeedPostUuid(String value) {
  final parts = value.split('-');
  if (parts.length != 5 ||
      parts[0].length != 8 ||
      parts[1].length != 4 ||
      parts[2].length != 4 ||
      parts[3].length != 4 ||
      parts[4].length != 12 ||
      value.length != 36 ||
      !'12345678'.contains(value[14]) ||
      !'89abAB'.contains(value[19])) {
    return false;
  }
  bool isHex(String part) => part.codeUnits.every((code) =>
      (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 70) ||
      (code >= 97 && code <= 102));
  return parts.every(isHex);
}

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.api, required this.onSignOut, this.listId, this.feedTitle, this.composeOnOpen = false, this.initialFeedMode = 'for_you', this.reviewStore});
  final BackendApi api;
  final Future<void> Function() onSignOut;
  final String? listId;
  final String? feedTitle;
  final bool composeOnOpen;
  final String initialFeedMode;
  final PrepublicationReviewStore? reviewStore;
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  final _scroll = ScrollController();
  Future<PrepublicationReviewStore>? _reviewStoreFuture;
  List<PrepublicationReviewRecord> _reviews = [];
  bool _refreshingReviews = false;
  final List<Map<String, dynamic>> _posts = [];
  final Set<String> _busy = {};
  bool _loading = false, _hasMore = true, _publishing = false;
  String _feedMode = 'for_you';
  String? _selectedListId;
  List<Map<String, dynamic>> _pinnedLists = [];
  int _loadGeneration = 0;
  int _activeLoads = 0;
  String? _cursor, _error, _rankingMode;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _selectedListId = widget.listId;
    const supportedFeedModes = {'for_you', 'following', 'latest', 'media', 'discover'};
    _feedMode = supportedFeedModes.contains(widget.initialFeedMode)
        ? widget.initialFeedMode
        : 'for_you';
    _load(reset: true);
    unawaited(_loadReviewHistory());
    if (widget.listId == null) unawaited(_loadPinnedLists());
    if (widget.composeOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _composePost();
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.hasClients && !_loading && _hasMore && _scroll.position.extentAfter < 650) {
      _load();
    }
  }

  Map<String, dynamic> _data(Map<String, dynamic> payload) {
    final value = payload['data'];
    return value is Map ? Map<String, dynamic>.from(value) : payload;
  }

  Future<PrepublicationReviewStore> _ensureReviewStore() {
    final provided = widget.reviewStore;
    if (provided != null) return Future.value(provided);
    return _reviewStoreFuture ??= () async {
      try {
        final profile = _data(await widget.api.getMyProfile());
        final accountId = (profile['id'] ?? '').toString().toLowerCase();
        if (!_isCanonicalFeedPostUuid(accountId)) {
          throw const BackendApiException('The Backend did not return the canonical account identity.');
        }
        return SecurePrepublicationReviewStore(accountId: accountId);
      } catch (_) {
        _reviewStoreFuture = null;
        rethrow;
      }
    }();
  }

  Future<void> _loadReviewHistory() async {
    try {
      final store = await _ensureReviewStore();
      final records = await store.read();
      if (mounted) setState(() => _reviews = records);
    } catch (_) {
      // Review history is ancillary UI state. A transient profile/storage
      // failure must not enqueue a SnackBar ahead of a user's post actions.
      // The authoritative submission and review state remain on the Backend.
    }
  }

  Future<void> _refreshReviewHistory() async {
    if (_refreshingReviews) return;
    setState(() => _refreshingReviews = true);
    try {
      final store = await _ensureReviewStore();
      final refreshed = <PrepublicationReviewRecord>[];
      for (final record in _reviews) {
        if (record.status == 'rejected') {
          refreshed.add(record);
          continue;
        }
        final payload = _data(await widget.api.getPrepublicationReviewStatus(record.reviewId));
        final status = (payload['status'] ?? '').toString().toLowerCase();
        if (!const {'pending', 'approved', 'rejected', 'cancelled'}.contains(status)) {
          throw const FormatException('Backend returned an unknown moderation review status');
        }
        final rawPostId = (payload['post_id'] ?? '').toString();
        final visibility = (payload['visibility'] ?? record.visibility).toString().toLowerCase();
        refreshed.add(PrepublicationReviewRecord(
          reviewId: record.reviewId,
          status: status,
          submittedAt: record.submittedAt,
          postId: rawPostId.isEmpty ? null : rawPostId,
          visibility: visibility,
        ));
      }
      await store.replace(refreshed);
      if (mounted) setState(() => _reviews = refreshed);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not refresh moderation reviews: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingReviews = false);
    }
  }

  Future<bool> _recordReviewSubmission(Map<String, dynamic> response, {required String visibility}) async {
    final reviewId = (response['review_id'] ?? '').toString().toLowerCase();
    final record = PrepublicationReviewRecord.fromJson({
      'review_id': reviewId,
      'status': 'pending',
      'submitted_at': DateTime.now().toUtc().toIso8601String(),
      'visibility': visibility,
    });
    if (record == null) return false;
    try {
      final store = await _ensureReviewStore();
      await store.save(record);
    } catch (_) {
      // The server has already accepted the submission. Local history failure
      // must not turn a successful 202 into a misleading publication failure.
      return false;
    }
    if (mounted) {
      setState(() {
        _reviews = [
          record,
          ..._reviews.where((item) => item.reviewId != record.reviewId),
        ].take(SecurePrepublicationReviewStore.maxRecords).toList();
      });
    }
    return true;
  }

  Future<void> _attachMediaToApprovedReview(PrepublicationReviewRecord review) async {
    final postId = review.postId;
    if (postId == null || postId.isEmpty || _publishing) return;
    final draft = await showModalBottomSheet<_PostDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PostComposerSheet(
        api: widget.api,
        mediaOnly: true,
        initialVisibility: review.visibility,
      ),
    );
    if (!mounted || draft == null || draft.media.isEmpty) return;

    final uploadedKeys = <String>[];
    final attachedKeys = <String>{};
    setState(() => _publishing = true);
    try {
      for (final media in draft.media) {
        final asset = media.contentType.startsWith('video/')
            ? await widget.api.uploadPostVideo(
                name: media.name,
                contentType: media.contentType,
                bytes: media.bytes,
                visibility: review.visibility,
              )
            : await widget.api.uploadPostImage(
                name: media.name,
                contentType: media.contentType,
                bytes: media.bytes,
                visibility: review.visibility,
              );
        final key = (asset['key'] ?? '').toString();
        if (key.isEmpty) {
          throw const BackendApiException('The server did not confirm an uploaded media key.');
        }
        uploadedKeys.add(key);
        await widget.api.attachPostMedia(postId, key);
        attachedKeys.add(key);
      }
      if (!mounted) return;
      await _load(reset: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Attached ${attachedKeys.length} media item(s) to your approved post.'),
      ));
    } catch (error) {
      for (final key in uploadedKeys.where((key) => !attachedKeys.contains(key))) {
        try {
          await widget.api.deleteMedia(key);
        } catch (_) {
          // The Backend janitor retries orphaned-object deletion.
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Media was not fully attached: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  Future<void> _loadPinnedLists() async {
    try {
      final payload = _data(await widget.api.getSocialLists());
      final raw = payload['items'];
      final lists = raw is List
          ? raw
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .where((item) => item['pinned'] == true)
              .toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _pinnedLists = lists);
    } catch (_) {
      // Pinned feed shortcuts are optional; the main timeline remains usable
      // when the list endpoint is unavailable or older servers lack the route.
    }
  }

  void _selectList(String? listId) {
    if (_selectedListId == listId) return;
    setState(() => _selectedListId = listId);
    _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    if (!FeedRequestPolicy.shouldStart(
      loading: _loading,
      hasMore: _hasMore,
      reset: reset,
    )) {
      return;
    }
    final generation = reset
        ? FeedRequestPolicy.nextGeneration(_loadGeneration)
        : _loadGeneration;
    _loadGeneration = generation;
    final requestedFeed = _feedMode;
    final pageCursor = reset ? null : _cursor;
    setState(() {
      _activeLoads++;
      _loading = true;
      if (reset) {
        _cursor = null;
        _rankingMode = null;
        _hasMore = true;
      }
    });
    try {
      final payload = await widget.api.getHomeFeed(
        limit: 20,
        cursor: pageCursor,
        feed: requestedFeed,
        followingOnly: requestedFeed == 'following',
        listId: _selectedListId,
      );
      final data = _data(payload);
      final raw = data['posts'];
      final rows = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      final summaries = await Future.wait(rows.map((post) async {
        final id = (post['id'] ?? '').toString();
        final origin = (post['origin'] ?? '').toString().toLowerCase();
        final isRemote = origin != 'local';
        // Remote object URIs and AT URIs are not native UUID post IDs.
        // Never send them to native interaction-summary endpoints.
        if (id.isEmpty || isRemote) return <String, dynamic>{};
        try {
          return _data(await widget.api.getPostInteractionSummary(id));
        } catch (_) {
          return <String, dynamic>{};
        }
      }));
      for (var i = 0; i < rows.length; i++) {
        final summary = summaries[i];
        rows[i]['is_liked'] = summary['is_liked'] == true;
        rows[i]['is_reposted'] = summary['is_reposted'] == true;
        rows[i]['is_bookmarked'] = summary['is_bookmarked'] == true;
        rows[i]['likes_count'] = summary['likes'] ?? rows[i]['likes_count'];
        rows[i]['replies_count'] = summary['replies'] ?? rows[i]['replies_count'];
        rows[i]['reposts_count'] = summary['reposts'] ?? rows[i]['reposts_count'];
      }
      if (!mounted ||
          !FeedRequestPolicy.isCurrent(
            requestGeneration: generation,
            currentGeneration: _loadGeneration,
          ) ||
          requestedFeed != _feedMode) {
        return;
      }
      setState(() {
        if (reset) {
          _posts
            ..clear()
            ..addAll(rows);
        } else {
          final ids = _posts.map((p) => (p['id'] ?? '').toString()).toSet();
          _posts.addAll(
            rows.where((p) => !ids.contains((p['id'] ?? '').toString())),
          );
        }
        _error = null;
        _cursor = (data['next_cursor'] ?? '').toString();
        final rankingMode = (data['ranking_mode'] ?? '').toString();
        _rankingMode = rankingMode == 'algorithm' || rankingMode == 'chronological'
            ? rankingMode
            : null;
        _hasMore = data['has_more'] == true && (_cursor?.isNotEmpty ?? false);
      });
    } catch (e) {
      if (mounted &&
          FeedRequestPolicy.isCurrent(
            requestGeneration: generation,
            currentGeneration: _loadGeneration,
          )) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() {
          _activeLoads--;
          _loading = _activeLoads > 0;
        });
      }
    }
  }

  void _applyInteractionSummary(
    Map<String, dynamic> post,
    Map<String, dynamic> summary,
  ) {
    post['is_liked'] = summary['is_liked'] == true;
    post['is_reposted'] = summary['is_reposted'] == true;
    post['is_bookmarked'] = summary['is_bookmarked'] == true;
    post['likes_count'] = summary['likes'] ?? post['likes_count'];
    post['replies_count'] = summary['replies'] ?? post['replies_count'];
    post['reposts_count'] = summary['reposts'] ?? post['reposts_count'];
    post['quotes_count'] = summary['quotes'] ?? post['quotes_count'];
  }

  Future<void> _refreshInteractionSummary(
    Map<String, dynamic> post,
    String id,
  ) async {
    final summary = _data(await widget.api.getPostInteractionSummary(id));
    if (!mounted) return;
    setState(() => _applyInteractionSummary(post, summary));
  }

  Future<void> _action(Map<String, dynamic> post, String kind) async {
    final id = (post['id'] ?? '').toString();
    final origin = (post['origin'] ?? '').toString().toLowerCase();
    // Mutations are independently guarded: a pending bookmark does not block
    // a like, while duplicate taps on the same operation are rejected.
    // Federation candidates remain read-only until dedicated remote handlers ship.
    if (origin != 'local' || id.isEmpty ||
        !const {'like', 'repost', 'bookmark'}.contains(kind)) {
      return;
    }
    final operationKey = '$id:$kind';
    if (!_busy.add(operationKey)) {
      return;
    }
    if (mounted) setState(() {});
    try {
      if (kind == 'like') {
        if (post['is_liked'] == true) { await widget.api.removePostReaction(id); }
        else { await widget.api.reactToPost(id); }
      } else if (kind == 'repost') {
        if (post['is_reposted'] == true) { await widget.api.removePostRepost(id); }
        else { await widget.api.repostPost(id); }
      } else {
        if (post['is_bookmarked'] == true) { await widget.api.removePostBookmark(id); }
        else { await widget.api.bookmarkPost(id); }
      }
      try {
        await _refreshInteractionSummary(post, id);
      } catch (_) {
        // The mutation may have succeeded even if the summary read failed.
        // Keep the previous server-confirmed UI state; do not report the
        // completed mutation as failed solely because reconciliation is down.
      }
    } catch (error) {
      // A transport error can occur after the server committed the mutation.
      // Re-read authoritative state before presenting the operation error.
      try {
        await _refreshInteractionSummary(post, id);
      } catch (_) {
        // Preserve the last known server state when reconciliation is unavailable.
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not confirm $kind. Refresh the post state before trying again. ($error)')),
        );
      }
    } finally {
      _busy.remove(operationKey);
      if (mounted) setState(() {});
    }
  }

  void _openHashtag(String tag) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HashtagScreen(api: widget.api, tag: tag)));
  }

  Future<void> _openMention(String handle) async {
    try {
      final response = _data(await MainApiClient.resolveProfileUsernameOnce(widget.api, handle));
      final raw = response['profile'] ?? response['user'] ?? response;
      final userId = raw is Map ? (raw['id'] ?? raw['user_id'] ?? '').toString() : '';
      if (!mounted) return;
      if (userId.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('@$handle is unavailable or not discoverable.')));
        return;
      }
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProfileScreen(api: widget.api, userId: userId)));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open @$handle: $error')));
    }
  }

  Future<Map<String, dynamic>?> _chooseQuoteBlog(
    List<Map<String, dynamic>> blogs,
  ) {
    if (blogs.length == 1) return Future.value(blogs.single);
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 4, 4, 12),
              child: Text('Choose your Blogger blog', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            for (final blog in blogs)
              ListTile(
                leading: const Icon(Icons.article_outlined),
                title: Text((blog['name'] ?? 'My Blogger blog').toString()),
                subtitle: Text((blog['url'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.of(sheetContext).pop(blog),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _quotePost(Map<String, dynamic> post) async {
    final id = (post['id'] ?? '').toString();
    final origin = (post['origin'] ?? '').toString().toLowerCase();
    if (origin != 'local' || id.isEmpty || _busy.contains('$id:quote')) return;
    final quote = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _QuotePostComposer(post: post),
    );
    if (!mounted || quote == null || quote.trim().isEmpty) return;

    final operationKey = '$id:quote';
    if (!_busy.add(operationKey)) return;
    setState(() {});
    try {
      final blogs = await widget.api.getConnectedBloggerBlogs();
      if (!mounted) return;
      if (blogs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connect your own Blogger blog before publishing a quote. Your original post has not been changed.')),
        );
        return;
      }
      final selectedBlog = await _chooseQuoteBlog(blogs);
      if (!mounted || selectedBlog == null) return;
      final author = post['author'];
      final originalTitle = (post['title'] ?? post['content'] ?? 'Testagram post').toString().trim();
      final originalAuthor = author is Map
          ? (author['display_name'] ?? author['username'] ?? 'Testagram member').toString()
          : 'Testagram member';
      final originalPostKey = (post['canonical_url'] ?? post['url'] ?? id).toString();
      final blogId = (selectedBlog['blog_id'] ?? selectedBlog['blogId'] ?? '').toString();
      final result = await widget.api.publishBloggerQuote(
        blogId: blogId,
        originalPostKey: originalPostKey,
        originalTitle: originalTitle,
        originalAuthor: originalAuthor,
        content: quote.trim(),
        idempotencyKey: _newIdempotencyKey(),
      );
      final status = (result['publishStatus'] ?? '').toString();
      // Publication and counter reconciliation are separate outcomes. A
      // failed summary read must never turn an accepted Blogger publish into
      // a misleading "publish failed" message.
      try {
        await _refreshInteractionSummary(post, id);
      } catch (_) {
        // Counts can be reconciled on the next feed refresh.
      }
      if (!mounted) return;
      final blogName = (selectedBlog['name'] ?? 'your Blogger blog').toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(status == 'unknown'
            ? 'Blogger is checking the quote publication. Do not submit it again yet.'
            : 'Your quote was published to $blogName.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not publish quote: $error')),
        );
      }
    } finally {
      _busy.remove(operationKey);
      if (mounted) setState(() {});
    }
  }

  Future<void> _replies(Map<String, dynamic> post) async {
    final id = (post['id'] ?? '').toString();
    final origin = (post['origin'] ?? '').toString().toLowerCase();
    if (origin != 'local' || id.isEmpty) return;
    final controller = TextEditingController();
    var loading = true, sending = false, outcomeUnconfirmed = false;
    String? error;
    String? pendingReplyKey;
    String? pendingReplyBody;
    List<Map<String, dynamic>> replies = [];
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(builder: (context, setSheet) {
        Future<void> load() async {
          setSheet(() { loading = true; error = null; });
          try {
            final data = _data(await widget.api.listPostReplies(id));
            final list = data['items'];
            replies = list is List ? list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];
          } catch (e) { error = e.toString(); }
          setSheet(() => loading = false);
        }
        Future<void> send() async {
          final value = controller.text.trim();
          if (value.isEmpty || sending || outcomeUnconfirmed) return;
          pendingReplyKey ??= _newIdempotencyKey();
          pendingReplyBody ??= value;
          if (pendingReplyBody != value) {
            pendingReplyKey = _newIdempotencyKey();
            pendingReplyBody = value;
          }
          setSheet(() => sending = true);
          try {
            await widget.api.createPostReply(
              id,
              value,
              idempotencyKey: pendingReplyKey,
            );
            pendingReplyKey = null;
            pendingReplyBody = null;
            controller.clear();
            await load();
          } catch (e) {
            final definitiveRejection = e is TestagramApiException &&
                e.statusCode >= 400 &&
                e.statusCode < 500 &&
                e.statusCode != 429;
            if (definitiveRejection) {
              pendingReplyKey = null;
              pendingReplyBody = null;
              outcomeUnconfirmed = false;
              setSheet(() => error = 'The reply was rejected: $e');
            } else {
              // The same key is retained so retrying this logical submission
              // replays the original comment if the first response was lost.
              outcomeUnconfirmed = true;
              await load();
              setSheet(() => error =
                  'The reply outcome could not be confirmed. Check the replies above; retrying will reuse the same safe submission key. ($e)');
            }
          }
          setSheet(() => sending = false);
        }
        if (loading && replies.isEmpty && error == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => load());
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(18, 18, 18, MediaQuery.viewInsetsOf(context).bottom + 16),
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .72,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Replies', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Expanded(child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null && replies.isEmpty
                  ? Center(child: Text(error!))
                  : replies.isEmpty
                    ? const Center(child: Text('No replies yet. Start the conversation.'))
                    : ListView.builder(
                        itemCount: replies.length,
                        itemBuilder: (_, i) {
                          final row = replies[i];
                          final profile = row['user_profiles'];
                          final name = profile is Map ? (profile['display_name'] ?? profile['username'] ?? 'Testagram user') : 'Testagram user';
                          return ListTile(title: Text(name.toString()), subtitle: Text((row['content'] ?? '').toString()));
                        })),
              if (error != null) Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
              if (outcomeUnconfirmed) Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextButton(
                  onPressed: () => setSheet(() => outcomeUnconfirmed = false),
                  child: const Text('Retry same submission safely'),
                ),
              ),
              Row(children: [
                Expanded(child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 4,
                  onChanged: (value) {
                    if (pendingReplyKey != null && value.trim() != pendingReplyBody) {
                      setSheet(() {
                        pendingReplyKey = null;
                        pendingReplyBody = null;
                        outcomeUnconfirmed = false;
                        error = null;
                      });
                    }
                  },
                  decoration: const InputDecoration(hintText: 'Write a reply'),
                )),
                IconButton.filled(onPressed: sending || outcomeUnconfirmed ? null : send, icon: sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send)),
              ]),
            ]),
          ),
        );
      }),
    );
    controller.dispose();

    // A successful reply changes the server-owned reply count. Re-read the
    // interaction summary when the composer closes so the feed card does not
    // keep showing a stale count until the next full feed refresh.
    if (!mounted) return;
    try {
      final summary = _data(await widget.api.getPostInteractionSummary(id));
      if (!mounted) return;
      setState(() {
        post['is_liked'] = summary['is_liked'] == true;
        post['is_reposted'] = summary['is_reposted'] == true;
        post['is_bookmarked'] = summary['is_bookmarked'] == true;
        post['likes_count'] = summary['likes'] ?? post['likes_count'];
        post['replies_count'] = summary['replies'] ?? post['replies_count'];
        post['reposts_count'] = summary['reposts'] ?? post['reposts_count'];
        post['quotes_count'] = summary['quotes'] ?? post['quotes_count'];
      });
    } catch (_) {
      // The reply may already have been persisted. Do not report it as failed
      // merely because the follow-up counter refresh was temporarily unavailable.
    }
  }

  String _newIdempotencyKey() {
    final random = Random.secure();
    return 'post-${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(1 << 32)}';
  }

  Future<void> _composePost() async {
    final draft = await showModalBottomSheet<_PostDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PostComposerSheet(api: widget.api),
    );
    if (!mounted || draft == null || _publishing) return;

    final uploadedKeys = <String>[];
    final attachedKeys = <String>{};
    var postId = '';
    setState(() => _publishing = true);
    try {
      final submission = await widget.api.createPostSubmission(
        content: draft.content,
        visibility: draft.visibility,
        idempotencyKey: _newIdempotencyKey(),
      );
      if (submission.awaitingReview) {
        final review = _data(submission.body);
        final historySaved = await _recordReviewSubmission(review, visibility: draft.visibility);
        final reviewId = (review['review_id'] ?? '').toString();
        final mediaNotice = draft.media.isEmpty
            ? ''
            : ' Your media was not uploaded; reselect it after the text is approved.';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(reviewId.isEmpty
                ? 'Your post was submitted for moderation review.$mediaNotice'
                : historySaved
                    ? 'Your post is awaiting moderation review.$mediaNotice'
                    : 'Your post was submitted for review, but this device could not save its review history.$mediaNotice'),
          ));
        }
        return;
      }
      final created = _data(submission.body);
      postId = (created['id'] ?? '').toString();
      if (postId.isEmpty) {
        throw const BackendApiException('The server did not confirm the new post ID.');
      }

      // The upload intent and Backend attachment both bind media visibility
      // to the post audience. Restricted media stays in private storage and
      // is delivered only with a viewer-bound authorization from the Backend.
      for (final media in draft.media) {
        final asset = media.contentType.startsWith('video/')
            ? await widget.api.uploadPostVideo(
                name: media.name,
                contentType: media.contentType,
                bytes: media.bytes,
                visibility: draft.visibility,
              )
            : await widget.api.uploadPostImage(
                name: media.name,
                contentType: media.contentType,
                bytes: media.bytes,
                visibility: draft.visibility,
              );
        final key = (asset['key'] ?? '').toString();
        if (key.isEmpty) {
          throw const BackendApiException('The server did not confirm an uploaded media key.');
        }
        uploadedKeys.add(key);
        await widget.api.attachPostMedia(postId, key);
        attachedKeys.add(key);
      }

      if (!mounted) return;
      await _load(reset: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(draft.media.isEmpty
              ? 'Your post was published.'
              : draft.media.any((media) => media.contentType.startsWith('video/'))
                  ? 'Your post and video were published to your selected audience.'
                  : 'Your post and ${attachedKeys.length} photo(s) were published to your selected audience.')),
        );
      }
    } catch (error) {
      for (final key in uploadedKeys.where((key) => !attachedKeys.contains(key))) {
        try {
          await widget.api.deleteMedia(key);
        } catch (_) {
          // The Backend's media janitor remains responsible for expired/orphaned assets.
        }
      }
      if (mounted) {
        final message = postId.isEmpty
            ? 'Post was not confirmed: $error'
            : 'Post published, but some photos could not be attached. The text post is safe: $error';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
        if (postId.isNotEmpty) await _load(reset: true);
      }
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: TestagramAppBar(
      title: widget.feedTitle?.trim().isNotEmpty == true
          ? widget.feedTitle!.trim()
          : 'Home',
      actions: [
        IconButton(
          onPressed: _loading ? null : () => _load(reset: true),
          icon: const Icon(Icons.refresh_rounded),
          tooltip: 'Refresh timeline',
        ),
        IconButton(
          onPressed: widget.onSignOut,
          icon: const Icon(Icons.logout_rounded),
          tooltip: 'Sign out',
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton(onPressed: _publishing ? null : _composePost, tooltip: 'Compose post', child: _publishing ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.edit)),
    body: Column(children: [
      SizedBox(
        height: 54,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final lane in const [
                ('for_you', 'For you'),
                ('following', 'Following'),
                ('latest', 'Latest'),
                ('media', 'Media'),
                ('discover', 'Discover'),
              ])
                SizedBox(
                  width: 92,
                  child: _FeedTab(
                    label: lane.$2,
                    selected: _feedMode == lane.$1,
                    onTap: () => _selectFeed(lane.$1),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (_pinnedLists.isNotEmpty)
        SizedBox(
          height: 48,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All posts'),
                  selected: _selectedListId == null,
                  onSelected: (_) => _selectList(null),
                ),
                const SizedBox(width: 8),
                for (final list in _pinnedLists) ...[
                  ChoiceChip(
                    avatar: const Icon(Icons.push_pin_rounded, size: 15),
                    label: Text((list['name'] ?? 'List').toString()),
                    selected: _selectedListId == (list['id'] ?? '').toString(),
                    onSelected: (_) => _selectList((list['id'] ?? '').toString()),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
      _FeedOrderingStatus(
        feedMode: _feedMode,
        rankingMode: _rankingMode,
        loading: _loading,
      ),
      backend_stories.StoriesStrip(api: widget.api),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: InkWell(
          onTap: _publishing ? null : _composePost,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                  child: Icon(Icons.person_rounded, color: Theme.of(context).colorScheme.primary),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text("What's happening?", style: TextStyle(fontSize: 15)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    'Post',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (_reviews.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Your post reviews', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      TextButton.icon(
                        onPressed: _refreshingReviews ? null : _refreshReviewHistory,
                        icon: _refreshingReviews
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.refresh, size: 18),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                  for (final review in _reviews.take(3))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        review.status == 'approved'
                            ? Icons.check_circle_outline
                            : review.status == 'rejected'
                                ? Icons.info_outline
                                : review.status == 'cancelled'
                                    ? Icons.cancel_outlined
                                    : Icons.hourglass_top_rounded,
                      ),
                      title: Text(
                        review.status == 'approved'
                            ? 'Approved and published'
                            : review.status == 'rejected'
                                ? 'Not approved for publication'
                                : review.status == 'cancelled'
                                    ? 'Review cancelled'
                                    : 'Awaiting moderation review',
                      ),
                      subtitle: Text('Submitted ${review.submittedAt.toLocal()}'),
                      trailing: review.status == 'approved' && review.postId != null
                          ? TextButton.icon(
                              onPressed: _publishing ? null : () => _attachMediaToApprovedReview(review),
                              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                              label: const Text('Add media'),
                            )
                          : null,
                    ),
                ],
              ),
            ),
          ),
        ),
      Expanded(child: LayoutBuilder(
        builder: (context, constraints) {
          final timeline = RefreshIndicator(
        onRefresh: () async {
          await _load(reset: true);
          await _refreshReviewHistory();
        },
        child: _loading && _posts.isEmpty
          ? ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const [
              TestagramStateView(
                icon: Icons.dynamic_feed_outlined,
                title: 'Loading your feed',
                message: 'Fetching the latest conversations.',
                loading: true,
              ),
            ],
          )
          : _error != null && _posts.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  TestagramStateView(
                    icon: Icons.cloud_off_outlined,
                    title: 'Your feed could not load',
                    message: _error!,
                    actionLabel: 'Retry',
                    onAction: () => _load(reset: true),
                  ),
                ],
              )
            : _posts.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    TestagramStateView(
                      icon: Icons.dynamic_feed_outlined,
                      title: 'Your feed is quiet',
                      message: 'Follow people and topics to bring conversations into your home feed.',
                    ),
                  ],
                )
              : ListView.separated(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: _posts.length + (_loading || _hasMore ? 1 : 0),
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    if (index == _posts.length) {
                      return Padding(
                      padding: const EdgeInsets.all(20),
                      child: Center(child: _loading ? const CircularProgressIndicator() : TextButton(onPressed: _load, child: const Text('Load more'))),
                      );
                    }
                    final post = _posts[index];
                    final id = (post['id'] ?? '').toString();
                    final origin = (post['origin'] ?? '').toString().toLowerCase();
                    // Unified feed IDs are opaque and may be remote object URIs.
                    // Only local posts may enter UUID-backed PostDetail/Shorts routes.
                    final isRemote = origin != 'local';
                    final rawContentTypes = post['media_content_types'];
                    final isVideoPost = post['is_video'] == true ||
                        (rawContentTypes is List && rawContentTypes.any(
                          (type) => type.toString().toLowerCase().startsWith('video/'),
                        ));
                    return _PostCard(
                      post: post,
                      onHashtagTap: _openHashtag,
                      onMentionTap: _openMention,
                      busy: _busy.contains('$id:like') ||
                          _busy.contains('$id:repost') ||
                          _busy.contains('$id:bookmark') ||
                          _busy.contains('$id:quote'),
                      onOpen: id.isEmpty || (!isRemote && !_isCanonicalFeedPostUuid(id))
                          ? null
                          : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => isRemote
                                      ? RemotePostDetailScreen(
                                          api: widget.api,
                                          post: Map<String, dynamic>.from(post),
                                        )
                                      : PostDetailScreen(api: widget.api, postId: id),
                                ),
                              ),
                      onOpenVideo: id.isEmpty || !isVideoPost || (!isRemote && !_isCanonicalFeedPostUuid(id))
                          ? null
                          : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => isRemote || !_isCanonicalFeedPostUuid(id)
                                      ? RemotePostDetailScreen(
                                          api: widget.api,
                                          post: Map<String, dynamic>.from(post),
                                        )
                                      : ShortsScreen(
                                          api: widget.api,
                                          initialPost: Map<String, dynamic>.from(post),
                                        ),
                                ),
                              ),
                      onLike: () => _action(post, 'like'),
                      onRepost: () => _action(post, 'repost'),
                      onQuote: () => _quotePost(post),
                      onBookmark: () => _action(post, 'bookmark'),
                      onReplies: () => _replies(post),
                    );
                  },
                ),
          );
          if (constraints.maxWidth < 1040) return timeline;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: timeline,
                  ),
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: 292,
                child: _ConversationSidebar(api: widget.api),
              ),
            ],
          );
        },
      )),
    ]),
  );

  void _selectFeed(String feedMode) {
    const allowed = {'for_you', 'following', 'latest', 'media', 'discover'};
    if (!allowed.contains(feedMode) || _feedMode == feedMode) return;
    setState(() => _feedMode = feedMode);
    _load(reset: true);
  }
}

class _FeedOrderingStatus extends StatelessWidget {
  const _FeedOrderingStatus({
    required this.feedMode,
    required this.rankingMode,
    required this.loading,
  });

  final String feedMode;
  final String? rankingMode;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final String label;
    final IconData icon;
    final String detail;
    if (feedMode == 'latest') {
      label = 'Latest';
      detail = 'Posts in chronological order';
      icon = Icons.schedule_rounded;
    } else if (rankingMode == 'algorithm') {
      label = 'Ranked for you';
      detail = 'Ordering supplied by Testagram recommendations';
      icon = Icons.auto_awesome_rounded;
    } else if (rankingMode == 'chronological') {
      label = 'Chronological';
      detail = feedMode == 'following'
          ? 'Recent posts from accounts you follow'
          : 'Recommendations unavailable; showing recent posts';
      icon = Icons.schedule_rounded;
    } else {
      label = loading ? 'Updating timeline' : 'Ordering unavailable';
      detail = 'The Backend has not reported the ordering mode';
      icon = loading ? Icons.sync_rounded : Icons.info_outline_rounded;
    }

    return Semantics(
      label: '$label. $detail',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
        child: Row(
          children: [
            Icon(icon, size: 15, color: Theme.of(context).colorScheme.secondary),
            const SizedBox(width: 7),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).hintColor,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedTab extends StatelessWidget {
  const _FeedTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 54,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? primary : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Theme.of(context).colorScheme.onSurface : Theme.of(context).hintColor,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ConversationSidebar extends StatefulWidget {
  const _ConversationSidebar({required this.api});

  final BackendApi api;

  @override
  State<_ConversationSidebar> createState() => _ConversationSidebarState();
}

class _ConversationSidebarState extends State<_ConversationSidebar> {
  List<Map<String, dynamic>> _hashtags = [];
  List<Map<String, dynamic>> _words = [];
  bool _loading = true;
  String? _error;
  String _hashtagRanking = 'Testagram topic ranking';
  String _wordRanking = 'Testagram trend ranking';

  Map<String, dynamic> _data(Map<String, dynamic> response) {
    final raw = response['data'];
    return raw is Map ? Map<String, dynamic>.from(raw) : response;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final responses = await Future.wait([
        widget.api.getTrendingHashtags(limit: 6),
        widget.api.getTrendingWords(limit: 6),
      ]);
      final hashtags = _data(responses[0]);
      final words = _data(responses[1]);
      final hashtagItems = hashtags['items'];
      final wordItems = words['items'];
      if (!mounted) return;
      setState(() {
        _hashtags = hashtagItems is List
            ? hashtagItems.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
            : [];
        _words = wordItems is List
            ? wordItems.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
            : [];
        _hashtagRanking = (hashtags['ranking'] ?? 'recent public activity').toString();
        _wordRanking = (words['ranking'] ?? 'recent public activity').toString();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openHashtag(String value) {
    final tag = value.trim().replaceFirst(RegExp(r'^#'), '');
    if (tag.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => HashtagScreen(api: widget.api, tag: tag),
    ));
  }

  void _openWord(String value) {
    final word = value.trim();
    if (word.length < 2) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ExploreScreen(api: widget.api, initialQuery: word),
    ));
  }

  Widget _trendTile({
    required String title,
    required String subtitle,
    required bool rising,
    required VoidCallback onTap,
  }) {
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Icon(rising ? Icons.trending_up_rounded : Icons.chevron_right_rounded,
          color: rising ? Theme.of(context).colorScheme.primary : Theme.of(context).hintColor,
          size: 19),
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16, right: 16),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: theme.dividerColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(child: Text("What's happening", style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
              IconButton(
                tooltip: 'Refresh trends',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh_rounded, size: 19),
              ),
            ]),
            Text('Live discovery from public Testagram conversations',
              style: theme.textTheme.bodySmall),
            if (_loading && _hashtags.isEmpty && _words.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Center(child: CircularProgressIndicator()))
            else if (_error != null && _hashtags.isEmpty && _words.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Trends are temporarily unavailable.', style: theme.textTheme.bodyMedium),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ]),
              )
            else ...[
              const SizedBox(height: 12),
              Text('TRENDING HASHTAGS', style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: .6)),
              const SizedBox(height: 4),
              Text(_hashtagRanking.replaceAll('_', ' '), style: theme.textTheme.bodySmall),
              if (_hashtags.isEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('Hashtag trends will appear as public conversations grow.', style: theme.textTheme.bodySmall))
              else
                for (final item in _hashtags) ...[
                  _trendTile(
                    title: '#${(item['tag'] ?? '').toString()}',
                    subtitle: '${(item['posts_count'] ?? 0)} posts in the last 7 days',
                    rising: item['reasons'] is List && (item['reasons'] as List).contains('accelerating'),
                    onTap: () => _openHashtag((item['tag'] ?? '').toString()),
                  ),
                ],
              const Divider(height: 18),
              Text('TRENDING WORDS', style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: .6)),
              const SizedBox(height: 4),
              Text(_wordRanking.replaceAll('_', ' '), style: theme.textTheme.bodySmall),
              if (_words.isEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('Emerging discussion words will appear here.', style: theme.textTheme.bodySmall))
              else
                for (final item in _words) ...[
                  _trendTile(
                    title: (item['word'] ?? '').toString(),
                    subtitle: '${(item['posts_count'] ?? 0)} posts · ${((item['reasons'] is List && (item['reasons'] as List).contains('accelerating')) ? 'Rising' : 'Trending')}',
                    rising: item['reasons'] is List && (item['reasons'] as List).contains('accelerating'),
                    onTap: () => _openWord((item['word'] ?? '').toString()),
                  ),
                ],
            ],
            if (_error != null && (_hashtags.isNotEmpty || _words.isNotEmpty))
              Padding(padding: const EdgeInsets.only(top: 8), child: Text('Showing last loaded trends. Refresh when online.', style: theme.textTheme.bodySmall)),
          ],
        ),
      ),
    );
  }
}

class _PostDraft {
  const _PostDraft({
    required this.content,
    required this.visibility,
    required this.media,
  });

  final String content;
  final String visibility;
  final List<_PostMediaDraft> media;
}

class _PostComposerSheet extends StatefulWidget {
  const _PostComposerSheet({
    required this.api,
    this.mediaOnly = false,
    this.initialVisibility = 'public',
  });
  final BackendApi api;
  final bool mediaOnly;
  final String initialVisibility;

  @override
  State<_PostComposerSheet> createState() => _PostComposerSheetState();
}

class _PostComposerSheetState extends State<_PostComposerSheet> {
  final _controller = TextEditingController();
  final _media = <_PostMediaDraft>[];
  String _visibility = 'public';
  List<Map<String, dynamic>> _mentionSuggestions = [];
  int _mentionGeneration = 0;
  String _activeMention = '';

  @override
  void initState() {
    super.initState();
    _visibility = widget.initialVisibility;
  }

  Future<void> _updateMentionSuggestions(String value) async {
    final match = RegExp(r'(?:^|\s)@([A-Za-z0-9_.]{2,30})$').firstMatch(value);
    final query = match?.group(1) ?? '';
    final generation = ++_mentionGeneration;
    if (query.isEmpty) {
      if (mounted) setState(() { _activeMention = ''; _mentionSuggestions = []; });
      return;
    }
    setState(() => _activeMention = query);
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted || generation != _mentionGeneration || _activeMention != query) return;
    try {
      final response = await widget.api.search(query: query, kind: 'people', limit: 6);
      final raw = response['data'];
      final data = raw is Map ? raw : response;
      final users = data['users'];
      final rows = users is List
          ? users.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (!mounted || generation != _mentionGeneration || _activeMention != query) return;
      setState(() => _mentionSuggestions = rows);
    } catch (_) {
      if (mounted && generation == _mentionGeneration) setState(() => _mentionSuggestions = []);
    }
  }

  void _insertMention(String username) {
    final text = _controller.text;
    final match = RegExp(r'(?:^|\s)@([A-Za-z0-9_.]{2,30})$').firstMatch(text);
    if (match == null) return;
    final start = match.start + (match.group(0)!.startsWith(' ') ? 1 : 0);
    final updated = text.replaceRange(start, text.length, '@$username ');
    _controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: updated.length),
    );
    setState(() { _activeMention = ''; _mentionSuggestions = []; });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_media.any((media) => media.contentType.startsWith('video/'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A post can contain either one video or up to four photos.')),
      );
      return;
    }
    if (_media.length >= 4) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 2048,
        maxHeight: 2048,
      );
      if (!mounted || picked == null) return;
      final extension = picked.name.toLowerCase().split('.').last;
      const types = {
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'png': 'image/png',
        'webp': 'image/webp',
        'gif': 'image/gif',
        'avif': 'image/avif',
      };
      final contentType = types[extension];
      if (contentType == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose a JPEG, PNG, WebP, GIF or AVIF image.')),
        );
        return;
      }
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty || bytes.length > MediaUploadPolicy.imageMaxBytes) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Each image must be 20 MiB or smaller.')),
        );
        return;
      }
      setState(() => _media.add(_PostMediaDraft(
        name: picked.name,
        contentType: contentType,
        bytes: bytes,
      )));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not select image: $error')),
        );
      }
    }
  }

  Future<void> _pickVideo() async {
    if (_media.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A post can contain either one video or up to four photos.')),
      );
      return;
    }
    try {
      final picked = await ImagePicker().pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 3),
      );
      if (!mounted || picked == null) return;
      final extension = MediaUploadPolicy.normalizeExtension(picked.name, isVideo: true);
      final contentType = MediaUploadPolicy.contentType(extension);
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      MediaUploadPolicy.validateSize(bytes.length, isVideo: true);
      setState(() => _media.add(_PostMediaDraft(
        name: picked.name,
        contentType: contentType,
        bytes: bytes,
      )));
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not select video: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _controller.text.runes.length;
    final hasVideo = _media.any((media) => media.contentType.startsWith('video/'));
    final canPublish = _media.length <= 4 &&
        (!hasVideo || _media.length == 1) &&
        (widget.mediaOnly ? _media.isNotEmpty : count > 0 && count <= 5000);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        18, 8, 18, MediaQuery.viewInsetsOf(context).bottom + 18,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text(widget.mediaOnly ? 'Add media to approved post' : 'Create a post', style: Theme.of(context).textTheme.titleLarge)),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            ]),
            const SizedBox(height: 12),
            if (!widget.mediaOnly) TextField(
              controller: _controller,
              autofocus: true,
              minLines: 4,
              maxLines: 9,
              maxLength: 5000,
              onChanged: (value) {
                setState(() {});
                _updateMentionSuggestions(value);
              },
              decoration: const InputDecoration(
                hintText: 'What is happening? Use #hashtags and @mentions.',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            if (!widget.mediaOnly && _mentionSuggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Mention people', style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 5),
              Wrap(
                spacing: 7,
                runSpacing: 5,
                children: _mentionSuggestions.map((person) {
                  final username = (person['username'] ?? '').toString();
                  final display = (person['display_name'] ?? username).toString();
                  return ActionChip(
                    avatar: const Icon(Icons.alternate_email_rounded, size: 16),
                    label: Text('$display · @$username'),
                    onPressed: username.isEmpty ? null : () => _insertMention(username),
                  );
                }).toList(),
              ),
            ],
            if (_media.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var index = 0; index < _media.length; index++)
                    SizedBox(
                      width: 104,
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: _media[index].contentType.startsWith('video/')
                                ? Container(
                                    width: 104,
                                    height: 104,
                                    color: Colors.black87,
                                    alignment: Alignment.center,
                                    child: const Icon(Icons.play_circle_fill, color: Colors.white, size: 38),
                                  )
                                : Image.memory(
                                    _media[index].bytes,
                                    width: 104,
                                    height: 104,
                                    fit: BoxFit.cover,
                                  ),
                          ),
                          Positioned(
                            top: 2,
                            right: 2,
                            child: IconButton.filledTonal(
                              tooltip: _media[index].contentType.startsWith('video/') ? 'Remove video' : 'Remove image',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setState(() => _media.removeAt(index)),
                              icon: const Icon(Icons.close, size: 16),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _media.length >= 4 || hasVideo ? null : _pickImage,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text('Add photo (${_media.where((media) => media.contentType.startsWith('image/')).length}/4)'),
                ),
                TextButton.icon(
                  onPressed: _media.isNotEmpty ? null : _pickVideo,
                  icon: const Icon(Icons.video_library_outlined),
                  label: Text('Add video (${hasVideo ? 1 : 0}/1)'),
                ),
              ],
            ),
            if (_media.isNotEmpty && _visibility != 'public' && !widget.mediaOnly) ...[
              const SizedBox(height: 8),
              const Text(
                'These files will be stored privately and delivered only to viewers allowed by this post.',
              ),
            ],
            if (widget.mediaOnly) ...[
              const SizedBox(height: 8),
              Text('Audience: ${_visibility == 'public' ? 'Everyone' : _visibility == 'followers' ? 'Followers' : 'Only me'}'),
            ] else ...[
              const SizedBox(height: 8),
              Text('Who can see this post?', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'public', label: Text('Everyone'), icon: Icon(Icons.public)),
                  ButtonSegment(value: 'followers', label: Text('Followers'), icon: Icon(Icons.people_outline)),
                  ButtonSegment(value: 'private', label: Text('Only me'), icon: Icon(Icons.lock_outline)),
                ],
                selected: {_visibility},
                onSelectionChanged: (value) => setState(() => _visibility = value.first),
              ),
            ],
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: Text(widget.mediaOnly ? '${_media.length} selected' : '$count / 5000', style: Theme.of(context).textTheme.bodySmall)),
              FilledButton.icon(
                onPressed: canPublish ? () => Navigator.pop(context, _PostDraft(
                  content: _controller.text.trim(),
                  visibility: _visibility,
                  media: List<_PostMediaDraft>.from(_media),
                )) : null,
                icon: const Icon(Icons.send),
                label: Text(widget.mediaOnly ? 'Attach media' : 'Publish'),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
              'Public posts can be delivered to federated servers when federation is enabled for your account.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _PostMediaDraft {
  const _PostMediaDraft({
    required this.name,
    required this.contentType,
    required this.bytes,
  });

  final String name;
  final String contentType;
  final Uint8List bytes;
}

class _QuotePostComposer extends StatefulWidget {
  const _QuotePostComposer({required this.post});

  final Map<String, dynamic> post;

  @override
  State<_QuotePostComposer> createState() => _QuotePostComposerState();
}

class _QuotePostComposerState extends State<_QuotePostComposer> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Keyboard insets can exceed the test viewport (and occasionally
    // transient webview viewport bounds). Cap them and allow compact layouts
    // to scroll instead of overflowing the modal sheet.
    final keyboardInset =
        media.viewInsets.bottom.clamp(0.0, media.size.height * 0.6);
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 8, 18, keyboardInset + 18),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.8),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Quote post', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Text(
                (widget.post['content'] ?? '').toString(),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                autofocus: true,
                minLines: 3,
                maxLines: 7,
                maxLength: 5000,
                decoration: const InputDecoration(
                  hintText: 'Add your perspective…',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _controller.text.trim().isEmpty
                      ? null
                      : () => Navigator.of(context).pop(_controller.text.trim()),
                  icon: const Icon(Icons.repeat_rounded),
                  label: const Text('Publish quote'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({
    required this.post,
    required this.onHashtagTap,
    required this.onMentionTap,
    required this.busy,
    required this.onLike,
    required this.onRepost,
    required this.onQuote,
    required this.onBookmark,
    required this.onReplies,
    this.onOpen,
    this.onOpenVideo,
  });

  final Map<String, dynamic> post;
  final ValueChanged<String> onHashtagTap, onMentionTap;
  final bool busy;
  final VoidCallback onLike, onRepost, onQuote, onBookmark, onReplies;
  final VoidCallback? onOpen, onOpenVideo;

  String _timeLabel(String value) {
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return '';
    final difference = DateTime.now().difference(date);
    if (difference.isNegative || difference.inMinutes < 1) return 'now';
    if (difference.inMinutes < 60) return '${difference.inMinutes}m';
    if (difference.inHours < 24) return '${difference.inHours}h';
    if (difference.inDays < 7) return '${difference.inDays}d';
    return '${date.day}/${date.month}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    final author = post['author'];
    final origin = (post['origin'] ?? '').toString().toLowerCase();
    final isRemote = origin != 'local';
    final sourceLabel = switch (origin) {
      'activitypub' => 'Fediverse',
      'atproto' || 'bluesky' => 'Bluesky',
      'local' => null,
      _ => 'Federated',
    };
    // The current Backend social mutation handlers only operate on local
    // UUID-backed posts. Remote capability flags are not actionable until
    // matching Backend + Federation mutation routes and client contracts exist.
    final canLike = !isRemote;
    final canReply = !isRemote;
    final canRepost = !isRemote;
    final canQuote = !isRemote;
    final name = author is Map
        ? (author['display_name'] ?? author['username'] ?? 'Testagram user').toString()
        : 'Testagram user';
    final username = author is Map ? (author['username'] ?? '').toString() : '';
    final avatarUrl = author is Map ? (FeedMediaUrl.normalize(author['avatar_url']) ?? '') : '';
    final body = (post['content'] ?? '').toString();
    final rawRankingReasons = post['ranking_reasons'];
    final rankingLabels = rawRankingReasons is List
        ? rawRankingReasons.map((value) => switch (value.toString()) {
            'from-followed-account' => 'From someone you follow',
            'recent' => 'Recent',
            'matches-interests' => 'Matches your interests',
            'quality-signal' => 'High-quality discussion',
            'constructive-conversation' => 'Constructive conversation',
            _ => '',
          }).where((value) => value.isNotEmpty).toSet().take(2).toList()
        : <String>[];
    final created = _timeLabel((post['created_at'] ?? '').toString());
    final rawMedia = post['media_urls'];
    final mediaUrls = rawMedia is List
        ? rawMedia.map(FeedMediaUrl.normalize).whereType<String>().take(4).toList()
        : <String>[];
    final rawContentTypes = post['media_content_types'];
    final contentTypes = rawContentTypes is List
        ? rawContentTypes.map((value) => value.toString().toLowerCase()).toList()
        : <String>[];
    final isVideoPost = post['is_video'] == true || contentTypes.any((type) => type.startsWith('video/'));
    final rawMediaAuthHeaders = post['media_auth_headers'];
    final mediaAuthHeaders = <String, String>{};
    if (rawMediaAuthHeaders is Map) {
      for (final entry in rawMediaAuthHeaders.entries) {
        final url = FeedMediaUrl.normalize(entry.key);
        final authorization = entry.value.toString();
        if (url != null && url.startsWith('https://') && authorization.startsWith('Bearer v1.')) {
          mediaAuthHeaders[url] = authorization;
        }
      }
    }
    Map<String, String>? headersForMedia(String url) {
      final authorization = mediaAuthHeaders[url];
      return authorization == null ? null : {'Authorization': authorization};
    }
    if (mediaUrls.isEmpty) {
      final legacyUrl = FeedMediaUrl.normalize(post['media_url']);
      if (legacyUrl != null && !mediaUrls.contains(legacyUrl)) mediaUrls.add(legacyUrl);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.13),
              backgroundImage: avatarUrl.startsWith('http') ? NetworkImage(avatarUrl) : null,
              child: avatarUrl.startsWith('http')
                  ? null
                  : Text(
                      name.isEmpty ? 'T' : name[0].toUpperCase(),
                      style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w800),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: -0.2), overflow: TextOverflow.ellipsis)),
                      if (author is Map && (author['is_verified'] == true || author['verified'] == true))
                        Padding(
                          padding: const EdgeInsets.only(left: 3),
                          child: Tooltip(
                            message: 'Verified account',
                            child: Icon(Icons.verified_rounded, size: 15, color: Theme.of(context).colorScheme.primary),
                          ),
                        ),
                      if (username.isNotEmpty) ...[
                        const SizedBox(width: 5),
                        Flexible(child: Text('@$username', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).hintColor), overflow: TextOverflow.ellipsis)),
                      ],
                      if (created.isNotEmpty) Text(' · $created', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).hintColor)),
                      if (sourceLabel != null) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: switch (origin) {
                            'activitypub' => 'Remote content delivered through ActivityPub / Fediverse',
                            'atproto' || 'bluesky' => 'Remote content delivered through AT Protocol / Bluesky',
                            _ => 'Remote content delivered through a federated network',
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.public_rounded, size: 13, color: Theme.of(context).colorScheme.secondary),
                              const SizedBox(width: 3),
                              Text(
                                'via $sourceLabel',
                                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                  color: Theme.of(context).colorScheme.secondary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const Spacer(),
                      PopupMenuButton<String>(
                        tooltip: 'Post actions',
                        icon: Icon(Icons.more_horiz_rounded, size: 19, color: Theme.of(context).hintColor),
                        onSelected: (action) {
                          if (action == 'quote') onQuote();
                          if (action == 'open') onOpen?.call();
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'quote',
                            enabled: canQuote,
                            child: const ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.format_quote_rounded),
                              title: Text('Quote post'),
                            ),
                          ),
                          PopupMenuItem(
                            value: 'open',
                            enabled: onOpen != null,
                            child: const ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.open_in_new_rounded),
                              title: Text('Open post'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (rankingLabels.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded, size: 13,
                          color: Theme.of(context).colorScheme.secondary),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Why this appears: ${rankingLabels.join(' · ')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Theme.of(context).colorScheme.secondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (body.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    InkWell(
                      onTap: onOpen,
                      child: SocialPostText(
                        text: body,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.42),
                        onHashtagTap: onHashtagTap,
                        onMentionTap: onMentionTap,
                      ),
                    ),
                  ],
                  if (isVideoPost && mediaUrls.isNotEmpty) ...[
                    const SizedBox(height: 11),
                    InkWell(
                      onTap: onOpenVideo ?? onOpen,
                      borderRadius: BorderRadius.circular(18),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Container(
                            color: Colors.black,
                            child: const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 58),
                                SizedBox(height: 7),
                                Text('Watch in Shorts', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ] else if (mediaUrls.isNotEmpty) ...[
                    const SizedBox(height: 11),
                    if (mediaUrls.length == 1)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.network(mediaUrls.first, width: double.infinity, height: 250, fit: BoxFit.cover, headers: headersForMedia(mediaUrls.first), errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                      )
                    else
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final tileWidth = (constraints.maxWidth - 6) / 2;
                          return Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: mediaUrls.map((url) => SizedBox(
                              width: tileWidth,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.network(
                                  url,
                                  height: 146,
                                  fit: BoxFit.cover,
                                  headers: headersForMedia(url),
                                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                                ),
                              ),
                            )).toList(),
                          );
                        },
                      ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (canReply)
                        _Action(icon: Icons.mode_comment_outlined, label: (post['replies_count'] ?? 0).toString(), semanticLabel: 'Open replies', onTap: onReplies),
                      if (canRepost)
                        _Action(icon: post['is_reposted'] == true ? Icons.repeat_on_rounded : Icons.repeat_rounded, label: (post['reposts_count'] ?? 0).toString(), semanticLabel: post['is_reposted'] == true ? 'Remove repost' : 'Repost', active: post['is_reposted'] == true, onTap: busy ? null : onRepost),
                      if (canLike)
                        _Action(icon: post['is_liked'] == true ? Icons.favorite_rounded : Icons.favorite_border_rounded, label: (post['likes_count'] ?? 0).toString(), semanticLabel: post['is_liked'] == true ? 'Unlike post' : 'Like post', active: post['is_liked'] == true, onTap: busy ? null : onLike),
                      if (!isRemote)
                        _Action(icon: post['is_bookmarked'] == true ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, label: '', semanticLabel: post['is_bookmarked'] == true ? 'Remove bookmark' : 'Bookmark post', active: post['is_bookmarked'] == true, onTap: busy ? null : onBookmark),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
    );
  }
}
class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.active = false,
  });
  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onTap != null,
        label: label.isEmpty ? semanticLabel : '$semanticLabel, $label',
        onTap: onTap,
        child: ExcludeSemantics(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 18,
                    color: active
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).hintColor,
                  ),
                  if (label.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: active
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).hintColor,
                            fontWeight:
                                active ? FontWeight.w800 : FontWeight.w500,
                          ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
}
