import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/blogger_video_social_api.dart';
import 'blogger_native_player.dart';

bool _isSafeFederatedVideoUri(Uri uri) {
  if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
      uri.hasPort || uri.hasFragment) return false;
  final host = uri.host.toLowerCase().replaceAll(RegExp(r'^\\[|\\]
  const BloggerVideoPost({
    required this.postKey,
    required this.title,
    required this.author,
    this.description = '',
    this.thumbnailUrl,
    this.origin = 'blogger',
    this.videoUrl,
    this.objectId,
    this.actorUrl,
    this.canonicalUrl,
    this.publishedAt,
    this.mediaType,
    this.liked = false,
    this.boosted = false,
    this.following = false,
    this.likes = 0,
    this.replies = 0,
    this.reposts = 0,
  });

  final String postKey;
  final String title;
  final String author;
  final String description;
  final String? thumbnailUrl;
  final String origin;
  final String? videoUrl;
  final String? objectId;
  final String? actorUrl;
  final String? canonicalUrl;
  final String? publishedAt;
  final String? mediaType;
  final bool liked;
  final bool boosted;
  final bool following;
  final int likes;
  final int replies;
  final int reposts;

  bool get isFederated => origin == 'activitypub';

  static String _text(dynamic value) =>
      value is Map ? (value[r'$t'] ?? '').toString() : (value?.toString() ?? '');

  factory BloggerVideoPost.fromAtom(Map<String, dynamic> row) {
    var key = _text(row['id']);
    final links = row['link'];
    if (links is List) {
      for (final item in links.whereType<Map>()) {
        if (item['rel'] == 'alternate' && item['href'] is String) {
          key = item['href'].toString();
          break;
        }
      }
    }
    final authors = row['author'];
    final author = authors is List && authors.isNotEmpty && authors.first is Map
        ? _text((authors.first as Map)['name']) : 'Testagram creator';
    final thumb = row[r'media$thumbnail'];
    final content = _text(row['summary'] ?? row['content'])
        .replaceAll(RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'&nbsp;|&#160;', caseSensitive: false), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return BloggerVideoPost(
      postKey: key,
      title: _text(row['title']).trim().isEmpty ? 'Blogger video' : _text(row['title']).trim(),
      author: author.trim().isEmpty ? 'Testagram creator' : author.trim(),
      description: content,
      thumbnailUrl: thumb is Map ? thumb['url']?.toString() : null,
      publishedAt: _text(row['published'] ?? row['updated']),
    );
  }

  static BloggerVideoPost? fromFederated(Map<String, dynamic> row) {
    final rawAttachments = row['attachments'];
    if (rawAttachments is! List) return null;
    Map<String, dynamic>? video;
    for (final value in rawAttachments) {
      if (value is! Map) continue;
      final candidate = Map<String, dynamic>.from(value);
      final type = (candidate['type'] ?? '').toString().toLowerCase();
      final mediaType = (candidate['mediaType'] ?? '').toString().toLowerCase();
      final uri = Uri.tryParse((candidate['url'] ?? '').toString());
      final nativeBloggerPlayer = uri != null &&
          BloggerVideoFeedClient.isBloggerNativePlayerUrl(uri);
      if (type == 'video' || mediaType.startsWith('video/') || nativeBloggerPlayer) {
        if (uri != null && _isSafeFederatedVideoUri(uri)) {
          video = candidate;
          break;
        }
      }
    }
    if (video == null) return null;
    final objectId = (row['objectId'] ?? row['id'] ?? '').toString().trim();
    final canonicalUrl = (row['url'] ?? '').toString().trim();
    final postKey = objectId.isNotEmpty ? objectId : canonicalUrl;
    if (postKey.isEmpty) return null;
    final actorUrl = (row['actorUrl'] ?? '').toString().trim();
    final title = (row['title'] ?? '').toString().trim();
    final author = (row['author'] ?? row['handle'] ?? 'Fediverse creator').toString().trim();
    int count(dynamic value) => value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '') ?? 0;
    return BloggerVideoPost(
      postKey: postKey,
      title: title.isEmpty ? 'Federated video' : title,
      author: author.isEmpty ? 'Fediverse creator' : author,
      description: title,
      origin: 'activitypub',
      videoUrl: video['url'].toString(),
      objectId: objectId.isEmpty ? postKey : objectId,
      actorUrl: actorUrl,
      canonicalUrl: canonicalUrl.isEmpty ? postKey : canonicalUrl,
      publishedAt: row['published']?.toString(),
      mediaType: video['mediaType']?.toString(),
      liked: row['liked'] == true,
      boosted: row['boosted'] == true,
      following: row['personalized'] == true,
      likes: count(row['likes']),
      replies: count(row['replies']),
      reposts: count(row['reposts']),
    );
  }
}

enum BloggerPlaybackMode { native, remoteNative, bloggerNative }

class BloggerPlayback {
  const BloggerPlayback(this.url, this.mode);
  final Uri url;
  final BloggerPlaybackMode mode;
}

class BloggerVideoPage {
  const BloggerVideoPage({
    required this.posts,
    required this.rawEntryCount,
    required this.nextStartIndex,
    required this.hasMore,
    this.nextFederatedOffset = 0,
    this.hasMoreFederated = false,
    this.sourceWarning,
  });

  final List<BloggerVideoPost> posts;
  final int rawEntryCount;
  final int nextStartIndex;
  final bool hasMore;
  final int nextFederatedOffset;
  final bool hasMoreFederated;
  final String? sourceWarning;
}

class BloggerVideoFeedClient {
  BloggerVideoFeedClient(this.api);
  final BloggerVideoSocialApi api;

  Future<List<BloggerVideoPost>> loadVideos({int startIndex = 1}) async =>
      (await loadVideoPage(startIndex: startIndex)).posts;

  FederatedVideoSocialApi? get federationApi =>
      api is FederatedVideoSocialApi ? api as FederatedVideoSocialApi : null;

  Future<BloggerVideoPage> loadVideoPage({
    int startIndex = 1,
    int federatedOffset = 0,
  }) async {
    if (startIndex < 1) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must be positive');
    }
    if (federatedOffset < 0) {
      throw ArgumentError.value(federatedOffset, 'federatedOffset', 'Must not be negative');
    }

    Object? bloggerError;
    Map<String, dynamic>? decoded;
    try {
      decoded = await api.getPublicVideos(maxResults: 30, startIndex: startIndex);
      if (decoded['feed'] is! Map) {
        throw const FormatException('Invalid Main Blogger video feed');
      }
    } catch (error) {
      bloggerError = error;
    }

    var rawCount = 0;
    var nextStartIndex = startIndex;
    var hasMoreBlogger = false;
    var bloggerPosts = <BloggerVideoPost>[];
    if (decoded != null && decoded['feed'] is Map) {
      final feed = decoded['feed'] as Map;
      final entries = feed['entry'];
      rawCount = entries is List ? entries.length : 0;
      final totalValue = feed[r'openSearch$totalResults'];
      final totalText = totalValue is Map
          ? (totalValue[r'$t'] ?? '').toString()
          : totalValue?.toString() ?? '';
      final total = int.tryParse(totalText);
      nextStartIndex = startIndex + rawCount;
      hasMoreBlogger = rawCount > 0 &&
          (total != null ? nextStartIndex <= total : rawCount >= 30);
      bloggerPosts = entries is List
          ? entries.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
              .where((row) => (row['provider'] ?? 'blogger') == 'blogger')
              .map(BloggerVideoPost.fromAtom)
              .where((post) {
                final uri = Uri.tryParse(post.postKey);
                return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
                    uri.userInfo.isEmpty && !uri.hasPort && !uri.hasFragment;
              }).toList(growable: false)
          : <BloggerVideoPost>[];
    }

    var nextFederatedOffset = federatedOffset;
    var hasMoreFederated = false;
    var federatedPosts = <BloggerVideoPost>[];
    Object? federatedError;
    final discoveryApi = federationApi;
    if (discoveryApi != null) {
      try {
        final response = await discoveryApi.getFederatedDiscovery(
          limit: 60,
          offset: federatedOffset,
        );
        final rawData = response['data'];
        final discovery = rawData is Map
            ? Map<String, dynamic>.from(rawData)
            : response;
        final rawPosts = discovery['posts'];
        final rows = rawPosts is List
            ? rawPosts.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
            : const <Map<String, dynamic>>[];
        federatedPosts = rows
            .map(BloggerVideoPost.fromFederated)
            .whereType<BloggerVideoPost>()
            .toList(growable: false);
        hasMoreFederated = discovery['hasMore'] == true;
        final next = discovery['nextOffset'];
        nextFederatedOffset = next is num
            ? next.toInt()
            : federatedOffset + (rawPosts is List ? rawPosts.length : 0);
      } catch (error) {
        federatedError = error;
      }
    }

    if (bloggerError != null && (discoveryApi == null || federatedError != null)) {
      throw StateError('Blogger and Fediverse video sources are unavailable: $bloggerError; $federatedError');
    }

    final unique = <String, BloggerVideoPost>{};
    for (final post in [...bloggerPosts, ...federatedPosts]) {
      unique.putIfAbsent(post.postKey, () => post);
    }
    final posts = unique.values.toList(growable: false)
      ..sort((a, b) {
        final aTime = DateTime.tryParse(a.publishedAt ?? '')?.millisecondsSinceEpoch ?? 0;
        final bTime = DateTime.tryParse(b.publishedAt ?? '')?.millisecondsSinceEpoch ?? 0;
        return bTime.compareTo(aTime);
      });

    String? sourceWarning;
    if (bloggerError != null) {
      sourceWarning = 'Blogger videos are temporarily unavailable; showing followed Fediverse videos.';
    } else if (federatedError != null) {
      sourceWarning = 'Fediverse discovery is temporarily unavailable; showing Blogger videos.';
    }

    return BloggerVideoPage(
      posts: posts,
      rawEntryCount: rawCount,
      nextStartIndex: nextStartIndex,
      hasMore: hasMoreBlogger || hasMoreFederated,
      nextFederatedOffset: nextFederatedOffset,
      hasMoreFederated: hasMoreFederated,
      sourceWarning: sourceWarning,
    );
  }

  Future<BloggerPlayback> resolve(String postKey) async {
    final body = await api.resolvePublicBloggerVideo(postKey);
    if (body['provider'] != 'blogger' ||
        body['resolved'] != true || body['videoUrl'] is! String) {
      throw const FormatException('Main did not return a verified Blogger player');
    }
    final player = Uri.tryParse(body['videoUrl'].toString());
    if (player == null || player.scheme != 'https' ||
        player.userInfo.isNotEmpty || player.hasPort || player.hasFragment) {
      throw const FormatException('Invalid Blogger playback URL');
    }
    final mode = body['playerMode'];
    if (mode == 'native' && body['rangeVerified'] == true &&
        (body['mimeType']?.toString().startsWith('video/') ?? false) &&
        isDirectBloggerUrl(player)) {
      return BloggerPlayback(player, BloggerPlaybackMode.native);
    }
    if (mode == 'blogger_native' && isBloggerNativePlayerUrl(player)) {
      return BloggerPlayback(player, BloggerPlaybackMode.bloggerNative);
    }
    throw const FormatException('Unsupported or untrusted Blogger playback mode');
  }

  BloggerPlayback resolveFederated(BloggerVideoPost post) {
    if (!post.isFederated || post.videoUrl == null) {
      throw const FormatException('Remote video reference is unavailable');
    }
    final uri = Uri.tryParse(post.videoUrl!);
    if (uri == null || !_isSafeFederatedVideoUri(uri)) {
      throw const FormatException('Invalid remote video URL');
    }
    if (isBloggerNativePlayerUrl(uri)) {
      return BloggerPlayback(uri, BloggerPlaybackMode.bloggerNative);
    }
    return BloggerPlayback(uri, BloggerPlaybackMode.remoteNative);
  }

  static bool isDirectBloggerUrl(Uri uri) {
    final host = uri.host.toLowerCase();
    final trusted = host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'bp.blogspot.com' || host.endsWith('.bp.blogspot.com');
    final path = uri.path.toLowerCase();
    return uri.scheme == 'https' && trusted &&
        (path.endsWith('.mp4') || path.endsWith('.webm') ||
         path.endsWith('.m4v') || path.endsWith('.ogg') || path.endsWith('.ogv') || path.contains('/video/'));
  }

  static bool isBloggerNativePlayerUrl(Uri uri) =>
      uri.scheme == 'https' && uri.host.toLowerCase() == 'www.blogger.com' &&
      uri.path == '/video.g' && (uri.queryParameters['token'] ?? '').isNotEmpty;

  void close() {}
}
/// Focused full-screen Blogger player for a video opened from a member profile.
class BloggerVideoPlayerScreen extends StatefulWidget {
  const BloggerVideoPlayerScreen({
    super.key,
    required this.api,
    required this.postKey,
    required this.title,
    required this.author,
    this.description = '',
    this.thumbnailUrl,
  });

  final BloggerVideoSocialApi api;
  final String postKey;
  final String title;
  final String author;
  final String description;
  final String? thumbnailUrl;

  @override
  State<BloggerVideoPlayerScreen> createState() => _BloggerVideoPlayerScreenState();
}

class _BloggerVideoPlayerScreenState extends State<BloggerVideoPlayerScreen> {
  late final BloggerVideoFeedClient _client;

  @override
  void initState() {
    super.initState();
    _client = BloggerVideoFeedClient(widget.api);
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final post = BloggerVideoPost(
      postKey: widget.postKey,
      title: widget.title,
      author: widget.author,
      description: widget.description,
      thumbnailUrl: widget.thumbnailUrl,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: _BloggerVideoCard(
        post: post,
        client: _client,
        api: widget.api,
        engagement: const {},
        active: true,
      ),
    );
  }
}

class BloggerVideoFeedScreen extends StatefulWidget {
  const BloggerVideoFeedScreen({super.key, required this.api, this.isActive = true});
  final BloggerVideoSocialApi api;
  final bool isActive;

  @override
  State<BloggerVideoFeedScreen> createState() => _BloggerVideoFeedScreenState();
}

class _BloggerVideoFeedScreenState extends State<BloggerVideoFeedScreen> {
  late final PageController _pages;
  late final BloggerVideoFeedClient _client;
  List<BloggerVideoPost> _posts = const [];
  int _active = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _nextStartIndex = 1;
  int _nextFederatedOffset = 0;
  String? _error;
  final Map<String, Map<String, dynamic>> _engagementByPostKey = {};

  @override
  void initState() {
    super.initState();
    _pages = PageController();
    _client = BloggerVideoFeedClient(widget.api);
    if (widget.isActive) _load();
  }

  @override
  void dispose() {
    _pages.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _loadingMore = false; _hasMore = true; _nextStartIndex = 1; _nextFederatedOffset = 0; _error = null; _engagementByPostKey.clear(); });
    try {
      final page = await _client.loadVideoPage(startIndex: 1, federatedOffset: 0);
      if (!mounted) return;
      setState(() {
        _posts = page.posts;
        _active = 0;
        _nextStartIndex = page.nextStartIndex;
        _nextFederatedOffset = page.nextFederatedOffset;
        _hasMore = page.hasMore;
        _error = page.sourceWarning;
        _loading = false;
      });
      _loadEngagementFor(page.posts);
      if (_pages.hasClients) _pages.jumpToPage(0);
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _client.loadVideoPage(
        startIndex: _nextStartIndex,
        federatedOffset: _nextFederatedOffset,
      );
      if (!mounted) return;
      final known = _posts.map((post) => post.postKey).toSet();
      final newPosts = page.posts.where((post) => known.add(post.postKey)).toList(growable: false);
      setState(() {
        _posts.addAll(newPosts);
        _nextStartIndex = page.nextStartIndex;
        _nextFederatedOffset = page.nextFederatedOffset;
        _hasMore = page.hasMore;
        _error = page.sourceWarning;
        _loadingMore = false;
      });
      if (newPosts.isNotEmpty) _loadEngagementFor(newPosts);
    } catch (error) {
      if (mounted) {
        setState(() { _loadingMore = false; _error = error.toString(); });
      }
    }
  }

  int _engagementCount(dynamic value) => value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '') ?? 0;

  Future<void> _loadEngagementFor(List<BloggerVideoPost> posts) async {
    final snapshots = <String, Map<String, dynamic>>{};
    final bloggerPosts = posts.where((post) => !post.isFederated).toList(growable: false);
    for (final post in posts.where((post) => post.isFederated)) {
      snapshots[post.postKey] = {
        'liked': post.liked,
        'likeCount': post.likes,
        'commentCount': post.replies,
        'reposted': post.boosted,
        'repostCount': post.reposts,
      };
    }
    if (snapshots.isNotEmpty && mounted) {
      setState(() => _engagementByPostKey.addAll(snapshots));
    }
    final keys = bloggerPosts.map((post) => post.postKey).toSet().toList(growable: false);
    if (keys.isEmpty) return;
    try {
      // Blogger engagement stays batched; ActivityPub state is supplied by
      // the signed federation discovery response and never sent to Blogger APIs.
      final payload = await widget.api.getFeedEngagement(keys);
      final raw = payload['data'];
      final data = raw is Map ? Map<String, dynamic>.from(raw) : payload;
      final reactions = data['reactions'];
      final comments = data['comments'];
      final reposts = data['reposts'];
      final bloggerSnapshots = <String, Map<String, dynamic>>{};
      for (final key in keys) {
        final reaction = reactions is Map ? reactions[key] : null;
        final commentCount = comments is Map ? comments[key] : null;
        final repost = reposts is Map ? reposts[key] : null;
        bloggerSnapshots[key] = {
          'liked': reaction is Map && reaction['liked'] == true,
          'likeCount': reaction is Map ? _engagementCount(reaction['count']) : 0,
          'commentCount': _engagementCount(commentCount),
          'reposted': repost is Map && repost['reposted'] == true,
          'repostCount': repost is Map ? _engagementCount(repost['count']) : 0,
        };
      }
      if (!mounted) return;
      setState(() => _engagementByPostKey.addAll(bloggerSnapshots));
    } catch (_) {
      // Video playback must not wait for optional engagement hydration.
    }
  }

  @override
  void didUpdateWidget(covariant BloggerVideoFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      if (_posts.isEmpty) {
        _load();
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: _loading
      ? const Center(child: CircularProgressIndicator(color: Colors.white))
      : _error != null && _posts.isEmpty
        ? _empty(_error!, retry: true)
        : _posts.isEmpty
          ? _empty('No Blogger or followed Fediverse videos are ready yet.', retry: true)
          : Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pages,
                  scrollDirection: Axis.vertical,
                  pageSnapping: true,
                  itemCount: _posts.length + (_hasMore ? 1 : 0),
                  onPageChanged: (index) {
                    setState(() => _active = index);
                    if (index >= _posts.length || index >= _posts.length - 3) _loadMore();
                  },
                  itemBuilder: (_, index) => index >= _posts.length
                    ? const Center(child: CircularProgressIndicator(color: Colors.white))
                    : _BloggerVideoCard(
                    key: ValueKey(_posts[index].postKey),
                    post: _posts[index],
                    client: _client,
                    api: widget.api,
                    engagement: _engagementByPostKey[_posts[index].postKey] ?? const {},
                    active: widget.isActive && index == _active,
                  ),
                ),
                if (_error != null && _posts.isNotEmpty)
                  Positioned(
                    top: 58,
                    left: 16,
                    right: 16,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xCC17191F),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 8,
                  left: 16,
                  right: 12,
                  child: SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        const Text('REELS', style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                          shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                        )),
                        const Spacer(),
                        const Text('For you', style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                        )),
                        IconButton(
                          tooltip: 'Refresh videos',
                          onPressed: _loading ? null : _load,
                          color: Colors.white,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
  );

  Widget _empty(String message, {bool retry = false}) => Center(
    child: Padding(padding: const EdgeInsets.all(24), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.video_library_outlined, color: Colors.white54, size: 48),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70)),
        if (retry) ...[
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh),
            label: const Text('Try again')),
        ],
      ],
    )),
  );
}

class _BloggerVideoCard extends StatefulWidget {
  const _BloggerVideoCard({super.key, required this.post,
    required this.client, required this.api, required this.engagement, required this.active});
  final BloggerVideoPost post;
  final BloggerVideoFeedClient client;
  final BloggerVideoSocialApi api;
  final Map<String, dynamic> engagement;
  final bool active;

  @override
  State<_BloggerVideoCard> createState() => _BloggerVideoCardState();
}

class _BloggerVideoCardState extends State<_BloggerVideoCard>
    with WidgetsBindingObserver {
  BloggerPlayback? _playback;
  VideoPlayerController? _player;
  WebViewController? _web;
  bool _loading = true;
  bool _failed = false;
  bool _muted = true;
  bool _appResumed = true;
  String? _error;
  bool _resolving = false;
  bool _liked = false;
  bool _reposted = false;
  bool _busyLike = false;
  bool _busyRepost = false;
  bool _following = false;
  bool _followPending = false;
  bool _busyFollow = false;
  bool _engagementChangedLocally = false;
  int _likeCount = 0;
  int _commentCount = 0;
  int _repostCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _liked = widget.engagement['liked'] == true || widget.post.liked;
    _likeCount = _count(widget.engagement['likeCount'] ?? widget.post.likes);
    _commentCount = _count(widget.engagement['commentCount'] ?? widget.post.replies);
    _reposted = widget.engagement['reposted'] == true || widget.post.boosted;
    _repostCount = _count(widget.engagement['repostCount'] ?? widget.post.reposts);
    _following = widget.post.following;
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant _BloggerVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engagement.isNotEmpty && widget.engagement.isEmpty) {
      // A feed refresh invalidates the previous optimistic snapshot guard.
      _engagementChangedLocally = false;
    }
    if (!_engagementChangedLocally && !mapEquals(oldWidget.engagement, widget.engagement)) {
      setState(() {
        _liked = widget.engagement['liked'] == true;
        _likeCount = _count(widget.engagement['likeCount']);
        _commentCount = _count(widget.engagement['commentCount']);
        _reposted = widget.engagement['reposted'] == true;
        _repostCount = _count(widget.engagement['repostCount']);
      });
    }
    if (oldWidget.active != widget.active) {
      if (widget.active && _appResumed) {
        final player = _player;
        if (player?.value.isInitialized == true) {
          unawaited(player!.play());
        } else {
          // A page can become active again while source resolution or native
          // initialization is still finishing. _start coalesces the request.
          unawaited(_start());
        }
      } else if (!widget.active) {
        final player = _player;
        if (player?.value.isInitialized == true) unawaited(player!.pause());
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
          _web?.loadRequest(Uri.parse('about:blank'));
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (!_appResumed) {
      final player = _player;
      if (player?.value.isInitialized == true) unawaited(player!.pause());
      if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
        _web?.loadRequest(Uri.parse('about:blank'));
      }
    } else if (widget.active) {
      final player = _player;
      if (player?.value.isInitialized == true) {
        unawaited(player!.play());
      } else {
        unawaited(_start());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player?.removeListener(_refresh);
    _player?.dispose();
    super.dispose();
  }

  void _refresh() { if (mounted) setState(() {}); }

  Map<String, dynamic> _data(Map<String, dynamic> payload) {
    final value = payload['data'];
    return value is Map ? Map<String, dynamic>.from(value) : payload;
  }

  int _count(dynamic value) => value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '') ?? 0;

  Future<void> _toggleLike() async {
    if (_busyLike) return;
    final next = !_liked;
    _engagementChangedLocally = true;
    setState(() { _busyLike = true; _liked = next; _likeCount += next ? 1 : -1; if (_likeCount < 0) _likeCount = 0; });
    try {
      final result = widget.post.isFederated
          ? _data(await widget.client.federationApi!.setFederatedInteraction(
              objectId: widget.post.objectId ?? widget.post.postKey,
              type: 'Like',
              active: next,
            ))
          : _data(await widget.api.setPostLiked(widget.post.postKey, liked: next));
      if (!mounted) return;
      if (result.containsKey('count')) setState(() => _likeCount = _count(result['count']));
    } catch (error) {
      if (!mounted) return;
      setState(() { _liked = !next; _likeCount += next ? -1 : 1; });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not update like: $error')),
      );
    } finally {
      if (mounted) setState(() => _busyLike = false);
    }
  }

  Future<void> _toggleRepost() async {
    if (_busyRepost) return;
    final next = !_reposted;
    _engagementChangedLocally = true;
    setState(() { _busyRepost = true; _reposted = next; _repostCount += next ? 1 : -1; if (_repostCount < 0) _repostCount = 0; });
    try {
      final result = widget.post.isFederated
          ? _data(await widget.client.federationApi!.setFederatedInteraction(
              objectId: widget.post.objectId ?? widget.post.postKey,
              type: 'Announce',
              active: next,
            ))
          : _data(await widget.api.setPostReposted(widget.post.postKey, reposted: next));
      if (!mounted) return;
      if (result.containsKey('count')) setState(() => _repostCount = _count(result['count']));
    } catch (error) {
      if (!mounted) return;
      setState(() { _reposted = !next; _repostCount += next ? -1 : 1; });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not update repost: $error')),
      );
    } finally {
      if (mounted) setState(() => _busyRepost = false);
    }
  }

  Future<void> _toggleFollow() async {
    final federation = widget.client.federationApi;
    final actorUrl = widget.post.actorUrl ?? '';
    if (!widget.post.isFederated || federation == null || actorUrl.isEmpty || _busyFollow) return;
    final follow = !(_following || _followPending);
    setState(() => _busyFollow = true);
    try {
      final result = _data(await federation.setFederatedFollow(
        actorUrl: actorUrl,
        following: follow,
      ));
      if (!mounted) return;
      setState(() {
        _following = result['following'] == true;
        _followPending = follow && result['pending'] == true;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Could not update remote follow: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyFollow = false);
    }
  }

  Future<void> _showFederatedReplyComposer() async {
    final federation = widget.client.federationApi;
    final objectId = widget.post.objectId ?? widget.post.postKey;
    if (federation == null || objectId.isEmpty) return;
    final controller = TextEditingController();
    final messenger = ScaffoldMessenger.maybeOf(context);
    var sending = false;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF17191F),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, refreshSheet) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Reply to remote conversation · $_commentCount',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  const Text('Your reply will be signed and delivered to the originating ActivityPub instance.',
                    style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    onChanged: (_) => refreshSheet(() {}),
                    maxLength: 5000,
                    minLines: 2,
                    maxLines: 5,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'Write a public reply…',
                      hintStyle: TextStyle(color: Colors.white54),
                      counterStyle: TextStyle(color: Colors.white38),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: sending || controller.text.trim().isEmpty ? null : () async {
                        refreshSheet(() => sending = true);
                        try {
                          await federation.replyToFederatedPost(
                            objectId: objectId,
                            content: controller.text,
                          );
                          if (!mounted) return;
                          setState(() => _commentCount += 1);
                          if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                          if (messenger?.mounted == true) {
                            messenger!.showSnackBar(
                              const SnackBar(content: Text('Reply queued for signed federation delivery.')),
                            );
                          }
                        } catch (error) {
                          refreshSheet(() => sending = false);
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
                              SnackBar(content: Text('Reply could not be sent: $error')),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.send_rounded),
                      label: Text(sending ? 'Sending…' : 'Send reply'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _showComments() async {
    if (widget.post.isFederated) {
      await _showFederatedReplyComposer();
      return;
    }
    final controller = TextEditingController();
    var sending = false;
    try {
      final payload = _data(await widget.api.listPostComments(widget.post.postKey));
      final raw = payload['comments'];
      final comments = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF17191F),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, refreshSheet) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.62,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Comments · $_commentCount',
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    Expanded(child: comments.isEmpty
                      ? const Center(child: Text('Be the first to comment.', style: TextStyle(color: Colors.white70)))
                      : ListView.separated(
                          itemCount: comments.length,
                          separatorBuilder: (_, __) => const Divider(color: Colors.white12),
                          itemBuilder: (_, index) {
                            final row = comments[index];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text((row['display_name'] ?? 'Testagram member').toString(),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                              subtitle: Text((row['body'] ?? '').toString(),
                                style: const TextStyle(color: Colors.white70)),
                            );
                          },
                        )),
                    Row(children: [
                      Expanded(child: TextField(
                        controller: controller,
                        onChanged: (_) => refreshSheet(() {}),
                        maxLength: 2000,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          hintText: 'Add a comment…',
                          hintStyle: TextStyle(color: Colors.white54),
                          counterStyle: TextStyle(color: Colors.white38),
                        ),
                      )),
                      IconButton(
                        tooltip: 'Send comment',
                        onPressed: sending || controller.text.trim().isEmpty ? null : () async {
                          refreshSheet(() => sending = true);
                          try {
                            await widget.api.createPostComment(widget.post.postKey, controller.text);
                            if (!mounted) return;
                            setState(() => _commentCount += 1);
                            if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                          } catch (error) {
                            refreshSheet(() => sending = false);
                            if (sheetContext.mounted) {
                              ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
                                SnackBar(content: Text('Comment could not be sent: $error')),
                              );
                            }
                          }
                        },
                        icon: const Icon(Icons.send_rounded, color: Colors.white),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Comments are unavailable: $error')),
        );
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _start() async {
    if (_resolving || !widget.active || !_appResumed) return;
    _resolving = true;
    setState(() { _loading = true; _failed = false; _error = null; });
    try {
      final BloggerPlayback playback;
      if (widget.post.isFederated) {
        playback = widget.client.resolveFederated(widget.post);
      } else {
        playback = await widget.client.resolve(widget.post.postKey);
      }
      if (!mounted || !widget.active) return;
      _playback = playback;
      if (playback.mode == BloggerPlaybackMode.native ||
          playback.mode == BloggerPlaybackMode.remoteNative) {
        final player = VideoPlayerController.networkUrl(playback.url);
        _player = player;
        await player.initialize();
        await player.setLooping(true);
        await player.setVolume(_muted ? 0 : 1);
        player.addListener(_refresh);
        if (!mounted || !widget.active) {
          if (identical(_player, player)) _player = null;
          await player.dispose();
          return;
        }
        // Initialization may complete after Android/iOS has already sent the
        // app to the background. Never start playback from that late completion.
        if (_appResumed) {
          await player.play();
        } else {
          await player.pause();
        }
      } else if (kIsWeb) {
        // The Blogger token player is rendered inline by BloggerNativePlayer.
      } else {
        final existingWeb = _web;
        if (existingWeb != null) {
          await existingWeb.loadRequest(playback.url);
        } else {
          final web = WebViewController();
          await web.setJavaScriptMode(JavaScriptMode.unrestricted);
          await web.setBackgroundColor(Colors.black);
          // Android WebView otherwise requires a user gesture before the
          // cross-origin Blogger native player may begin media playback.
          // This is scoped to the active, visible video card; inactive cards
          // unload the player in didUpdateWidget and app lifecycle handling.
          if (web.platform is AndroidWebViewController) {
            await (web.platform as AndroidWebViewController)
                .setMediaPlaybackRequiresUserGesture(false);
          }
          await web.setNavigationDelegate(NavigationDelegate(
            onNavigationRequest: (request) {
              if (request.url == 'about:blank') return NavigationDecision.navigate;
              final uri = Uri.tryParse(request.url);
              if (uri == null || uri.scheme != 'https') { return NavigationDecision.prevent; }
              final host = uri.host.toLowerCase();
              if (host.contains('youtube.com') || host.contains('youtu.be') ||
                  host.contains('ytimg.com')) { return NavigationDecision.prevent; }
              final allowed = host == 'www.blogger.com' ||
                  host == 'blogger.googleusercontent.com' ||
                  host.endsWith('.blogger.googleusercontent.com') ||
                  host == 'bp.blogspot.com' || host.endsWith('.bp.blogspot.com') ||
                  host.endsWith('.googleusercontent.com') || host.endsWith('.gstatic.com') ||
                  host.endsWith('.googleapis.com');
              return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
            },
            onPageFinished: (_) { if (mounted) setState(() => _loading = false); },
            onWebResourceError: (error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() { _failed = true; _error = error.description; _loading = false; });
              }
            },
          ));
          _web = web;
          await web.loadRequest(playback.url);
        }
      }
      if (mounted) setState(() => _loading = false);
    } catch (error) {
      if (mounted) setState(() { _failed = true; _error = error.toString(); _loading = false; });
    } finally {
      _resolving = false;
      final nativePlaybackNeedsStart =
          _playback?.mode == BloggerPlaybackMode.native ||
          _playback?.mode == BloggerPlaybackMode.remoteNative;
      final playerReady = _player?.value.isInitialized == true;
      if (mounted && widget.active && !_failed &&
          (_playback == null || (nativePlaybackNeedsStart && !playerReady))) {
        // If the active page changed while an in-flight resolver was completing,
        // retry once the resolving guard is released instead of leaving a poster.
        scheduleMicrotask(() {
          if (mounted && widget.active && !_resolving && !_failed &&
              (_playback == null ||
               ((_playback?.mode == BloggerPlaybackMode.native ||
                 _playback?.mode == BloggerPlaybackMode.remoteNative) &&
                _player?.value.isInitialized != true))) {
            unawaited(_start());
          }
        });
      }
    }
  }

  Future<void> _openPost() async {
    final uri = Uri.tryParse(widget.post.canonicalUrl ?? widget.post.postKey);
    if (uri != null && uri.scheme == 'https') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _togglePlay() async {
    final player = _player;
    if (player == null) return;
    if (player.value.isPlaying) { await player.pause(); } else { await player.play(); }
  }

  Future<void> _toggleMute() async {
    final player = _player;
    if (player == null) return;
    _muted = !_muted;
    await player.setVolume(_muted ? 0 : 1);
    if (mounted) setState(() {});
  }

  Future<void> _copyPostLink() async {
    await Clipboard.setData(ClipboardData(text: widget.post.canonicalUrl ?? widget.post.postKey));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Video link copied')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final ready = player?.value.isInitialized == true;
    final description = widget.post.description.trim();
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF08090D)),
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative &&
            widget.active && kIsWeb)
          BloggerNativePlayer(url: _playback!.url),
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative &&
            _web != null && widget.active && !kIsWeb)
          WebViewWidget(controller: _web!),
        if (ready)
          Positioned.fill(
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: player!.value.size.width,
                height: player.value.size.height,
                child: VideoPlayer(player),
              ),
            ),
          ),
        if (!ready && _playback == null && widget.post.thumbnailUrl != null)
          Positioned.fill(
            child: Image.network(
              widget.post.thumbnailUrl!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        if (_loading)
          const Center(child: CircularProgressIndicator(color: Colors.white)),
        if (_failed)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, color: Colors.white70, size: 42),
                  Text(_error ?? 'Video unavailable',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white)),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _start,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: _openPost,
                    child: Text(widget.post.isFederated ? 'Open original post' : 'Open Blogger post'),
                  ),
                ],
              ),
            ),
          ),
        if (ready)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _togglePlay,
              child: Center(
                child: AnimatedOpacity(
                  opacity: player!.value.isPlaying ? 0 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: const CircleAvatar(
                    radius: 32,
                    backgroundColor: Color(0x99000000),
                    child: Icon(Icons.play_arrow_rounded,
                      color: Colors.white, size: 46),
                  ),
                ),
              ),
            ),
          ),
        const Positioned(
          top: 0, left: 0, right: 0, height: 150,
          child: IgnorePointer(child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x99000000), Colors.transparent],
            )),
          )),
        ),
        const Positioned(
          bottom: 0, left: 0, right: 0, height: 230,
          child: IgnorePointer(child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xCC000000), Colors.transparent],
            )),
          )),
        ),
        Positioned(
          right: 12, bottom: 112,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 23,
                backgroundColor: Colors.white,
                child: Text(
                  widget.post.author.trim().isEmpty
                      ? 'T' : widget.post.author.trim().substring(0, 1).toUpperCase(),
                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900),
                ),
              ),
              if (widget.post.isFederated && (widget.post.actorUrl ?? '').isNotEmpty) ...[
                _BloggerVideoRailAction(
                  icon: _following ? Icons.person_remove_alt_1_rounded : Icons.person_add_alt_1_rounded,
                  label: _followPending ? 'Requested' : _following ? 'Following' : 'Follow',
                  color: _following ? Colors.lightGreenAccent : Colors.white,
                  onTap: _busyFollow ? () {} : _toggleFollow,
                ),
                const SizedBox(height: 18),
              ],
              _BloggerVideoRailAction(
                icon: _liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                label: _likeCount == 0 ? 'Like' : '$_likeCount',
                color: _liked ? Colors.redAccent : Colors.white,
                onTap: _busyLike ? () {} : _toggleLike),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(
                icon: Icons.mode_comment_outlined,
                label: _commentCount == 0 ? 'Comment' : '$_commentCount',
                onTap: _showComments),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(
                icon: _reposted ? Icons.repeat_on_rounded : Icons.repeat_rounded,
                label: _repostCount == 0 ? 'Repost' : '$_repostCount',
                color: _reposted ? Colors.lightGreenAccent : Colors.white,
                onTap: _busyRepost ? () {} : _toggleRepost),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(icon: Icons.share_rounded,
                label: 'Share', onTap: _copyPostLink),
              if (_player != null) ...[
                const SizedBox(height: 18),
                _BloggerVideoRailAction(
                  icon: _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  label: _muted ? 'Muted' : 'Sound',
                  onTap: _toggleMute,
                ),
              ],
              const SizedBox(height: 18),
              _BloggerVideoRailAction(icon: Icons.open_in_new_rounded,
                label: 'Blogger', onTap: _openPost),
            ],
          ),
        ),
        Positioned(
          left: 18, right: 86, bottom: 38,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.post.isFederated ? 'FEDIVERSE · ACTIVITYPUB' : 'BLOGGER',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                ),
              ),
              const SizedBox(height: 5),
              Row(children: [
                const Icon(Icons.person_rounded, color: Colors.white70, size: 17),
                const SizedBox(width: 6),
                Expanded(child: Text(widget.post.author,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w900, fontSize: 15,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)]))),
              ]),
              const SizedBox(height: 7),
              Text(widget.post.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16,
                  fontWeight: FontWeight.w800,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 8)])),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(description, maxLines: 3, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)])),
              ],
              const SizedBox(height: 7),
              const Row(children: [
                Icon(Icons.cloud_done_outlined, color: Colors.white70, size: 14),
                SizedBox(width: 5),
                Text('Original media on Blogger',
                  style: TextStyle(color: Colors.white70, fontSize: 11)),
              ]),
            ],
          ),
        ),
        if (ready)
          Positioned(left: 0, right: 0, bottom: 0,
            child: VideoProgressIndicator(
              player!, allowScrubbing: true,
              padding: const EdgeInsets.symmetric(vertical: 5),
              colors: const VideoProgressColors(
                playedColor: Colors.white,
                bufferedColor: Colors.white54,
                backgroundColor: Colors.white24,
              ),
            )),
      ],
    );
  }
}

class _BloggerVideoRailAction extends StatelessWidget {
  const _BloggerVideoRailAction({
    required this.icon, required this.label, required this.onTap,
    this.color = Colors.white,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Material(
        color: const Color(0x55000000),
        shape: const CircleBorder(),
        child: IconButton(
          onPressed: onTap, color: color, iconSize: 25,
          tooltip: label, icon: Icon(icon),
        ),
      ),
      const SizedBox(height: 3),
      Text(label, style: const TextStyle(color: Colors.white,
        fontSize: 10, fontWeight: FontWeight.w700,
        shadows: [Shadow(color: Colors.black87, blurRadius: 6)])),
    ],
  );
}

), '');
  if (!host.contains('.') || host.endsWith('.') || host.contains(':')) return false;
  if (RegExp(r'^\\d{1,3}(\\.\\d{1,3}){3}
  const BloggerVideoPost({
    required this.postKey,
    required this.title,
    required this.author,
    this.description = '',
    this.thumbnailUrl,
    this.origin = 'blogger',
    this.videoUrl,
    this.objectId,
    this.actorUrl,
    this.canonicalUrl,
    this.publishedAt,
    this.mediaType,
    this.liked = false,
    this.boosted = false,
    this.following = false,
    this.likes = 0,
    this.replies = 0,
    this.reposts = 0,
  });

  final String postKey;
  final String title;
  final String author;
  final String description;
  final String? thumbnailUrl;
  final String origin;
  final String? videoUrl;
  final String? objectId;
  final String? actorUrl;
  final String? canonicalUrl;
  final String? publishedAt;
  final String? mediaType;
  final bool liked;
  final bool boosted;
  final bool following;
  final int likes;
  final int replies;
  final int reposts;

  bool get isFederated => origin == 'activitypub';

  static String _text(dynamic value) =>
      value is Map ? (value[r'$t'] ?? '').toString() : (value?.toString() ?? '');

  factory BloggerVideoPost.fromAtom(Map<String, dynamic> row) {
    var key = _text(row['id']);
    final links = row['link'];
    if (links is List) {
      for (final item in links.whereType<Map>()) {
        if (item['rel'] == 'alternate' && item['href'] is String) {
          key = item['href'].toString();
          break;
        }
      }
    }
    final authors = row['author'];
    final author = authors is List && authors.isNotEmpty && authors.first is Map
        ? _text((authors.first as Map)['name']) : 'Testagram creator';
    final thumb = row[r'media$thumbnail'];
    final content = _text(row['summary'] ?? row['content'])
        .replaceAll(RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'&nbsp;|&#160;', caseSensitive: false), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return BloggerVideoPost(
      postKey: key,
      title: _text(row['title']).trim().isEmpty ? 'Blogger video' : _text(row['title']).trim(),
      author: author.trim().isEmpty ? 'Testagram creator' : author.trim(),
      description: content,
      thumbnailUrl: thumb is Map ? thumb['url']?.toString() : null,
      publishedAt: _text(row['published'] ?? row['updated']),
    );
  }

  static BloggerVideoPost? fromFederated(Map<String, dynamic> row) {
    final rawAttachments = row['attachments'];
    if (rawAttachments is! List) return null;
    Map<String, dynamic>? video;
    for (final value in rawAttachments) {
      if (value is! Map) continue;
      final candidate = Map<String, dynamic>.from(value);
      final type = (candidate['type'] ?? '').toString().toLowerCase();
      final mediaType = (candidate['mediaType'] ?? '').toString().toLowerCase();
      if (type == 'video' || mediaType.startsWith('video/')) {
        final uri = Uri.tryParse((candidate['url'] ?? '').toString());
        if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
            uri.userInfo.isEmpty && !uri.hasPort && !uri.hasFragment) {
          video = candidate;
          break;
        }
      }
    }
    if (video == null) return null;
    final objectId = (row['objectId'] ?? row['id'] ?? '').toString().trim();
    final canonicalUrl = (row['url'] ?? '').toString().trim();
    final postKey = objectId.isNotEmpty ? objectId : canonicalUrl;
    if (postKey.isEmpty) return null;
    final actorUrl = (row['actorUrl'] ?? '').toString().trim();
    final title = (row['title'] ?? '').toString().trim();
    final author = (row['author'] ?? row['handle'] ?? 'Fediverse creator').toString().trim();
    int count(dynamic value) => value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '') ?? 0;
    return BloggerVideoPost(
      postKey: postKey,
      title: title.isEmpty ? 'Federated video' : title,
      author: author.isEmpty ? 'Fediverse creator' : author,
      description: title,
      origin: 'activitypub',
      videoUrl: video['url'].toString(),
      objectId: objectId.isEmpty ? postKey : objectId,
      actorUrl: actorUrl,
      canonicalUrl: canonicalUrl.isEmpty ? postKey : canonicalUrl,
      publishedAt: row['published']?.toString(),
      mediaType: video['mediaType']?.toString(),
      liked: row['liked'] == true,
      boosted: row['boosted'] == true,
      following: row['personalized'] == true,
      likes: count(row['likes']),
      replies: count(row['replies']),
      reposts: count(row['reposts']),
    );
  }
}

enum BloggerPlaybackMode { native, remoteNative, bloggerNative }

class BloggerPlayback {
  const BloggerPlayback(this.url, this.mode);
  final Uri url;
  final BloggerPlaybackMode mode;
}

class BloggerVideoPage {
  const BloggerVideoPage({
    required this.posts,
    required this.rawEntryCount,
    required this.nextStartIndex,
    required this.hasMore,
    this.nextFederatedOffset = 0,
    this.hasMoreFederated = false,
    this.sourceWarning,
  });

  final List<BloggerVideoPost> posts;
  final int rawEntryCount;
  final int nextStartIndex;
  final bool hasMore;
  final int nextFederatedOffset;
  final bool hasMoreFederated;
  final String? sourceWarning;
}

class BloggerVideoFeedClient {
  BloggerVideoFeedClient(this.api);
  final BloggerVideoSocialApi api;

  Future<List<BloggerVideoPost>> loadVideos({int startIndex = 1}) async =>
      (await loadVideoPage(startIndex: startIndex)).posts;

  FederatedVideoSocialApi? get federationApi =>
      api is FederatedVideoSocialApi ? api as FederatedVideoSocialApi : null;

  Future<BloggerVideoPage> loadVideoPage({
    int startIndex = 1,
    int federatedOffset = 0,
  }) async {
    if (startIndex < 1) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must be positive');
    }
    if (federatedOffset < 0) {
      throw ArgumentError.value(federatedOffset, 'federatedOffset', 'Must not be negative');
    }

    Object? bloggerError;
    Map<String, dynamic>? decoded;
    try {
      decoded = await api.getPublicVideos(maxResults: 30, startIndex: startIndex);
      if (decoded['feed'] is! Map) {
        throw const FormatException('Invalid Main Blogger video feed');
      }
    } catch (error) {
      bloggerError = error;
    }

    var rawCount = 0;
    var nextStartIndex = startIndex;
    var hasMoreBlogger = false;
    var bloggerPosts = <BloggerVideoPost>[];
    if (decoded != null && decoded['feed'] is Map) {
      final feed = decoded['feed'] as Map;
      final entries = feed['entry'];
      rawCount = entries is List ? entries.length : 0;
      final totalValue = feed[r'openSearch$totalResults'];
      final totalText = totalValue is Map
          ? (totalValue[r'$t'] ?? '').toString()
          : totalValue?.toString() ?? '';
      final total = int.tryParse(totalText);
      nextStartIndex = startIndex + rawCount;
      hasMoreBlogger = rawCount > 0 &&
          (total != null ? nextStartIndex <= total : rawCount >= 30);
      bloggerPosts = entries is List
          ? entries.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
              .where((row) => (row['provider'] ?? 'blogger') == 'blogger')
              .map(BloggerVideoPost.fromAtom)
              .where((post) {
                final uri = Uri.tryParse(post.postKey);
                return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
                    uri.userInfo.isEmpty && !uri.hasPort && !uri.hasFragment;
              }).toList(growable: false)
          : <BloggerVideoPost>[];
    }

    var nextFederatedOffset = federatedOffset;
    var hasMoreFederated = false;
    var federatedPosts = <BloggerVideoPost>[];
    Object? federatedError;
    final discoveryApi = federationApi;
    if (discoveryApi != null) {
      try {
        final response = await discoveryApi.getFederatedDiscovery(
          limit: 60,
          offset: federatedOffset,
        );
        final rawData = response['data'];
        final discovery = rawData is Map
            ? Map<String, dynamic>.from(rawData)
            : response;
        final rawPosts = discovery['posts'];
        final rows = rawPosts is List
            ? rawPosts.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
            : const <Map<String, dynamic>>[];
        federatedPosts = rows
            .map(BloggerVideoPost.fromFederated)
            .whereType<BloggerVideoPost>()
            .toList(growable: false);
        hasMoreFederated = discovery['hasMore'] == true;
        final next = discovery['nextOffset'];
        nextFederatedOffset = next is num
            ? next.toInt()
            : federatedOffset + (rawPosts is List ? rawPosts.length : 0);
      } catch (error) {
        federatedError = error;
      }
    }

    if (bloggerError != null && (discoveryApi == null || federatedError != null)) {
      throw StateError('Blogger and Fediverse video sources are unavailable: $bloggerError; $federatedError');
    }

    final unique = <String, BloggerVideoPost>{};
    for (final post in [...bloggerPosts, ...federatedPosts]) {
      unique.putIfAbsent(post.postKey, () => post);
    }
    final posts = unique.values.toList(growable: false)
      ..sort((a, b) {
        final aTime = DateTime.tryParse(a.publishedAt ?? '')?.millisecondsSinceEpoch ?? 0;
        final bTime = DateTime.tryParse(b.publishedAt ?? '')?.millisecondsSinceEpoch ?? 0;
        return bTime.compareTo(aTime);
      });

    String? sourceWarning;
    if (bloggerError != null) {
      sourceWarning = 'Blogger videos are temporarily unavailable; showing followed Fediverse videos.';
    } else if (federatedError != null) {
      sourceWarning = 'Fediverse discovery is temporarily unavailable; showing Blogger videos.';
    }

    return BloggerVideoPage(
      posts: posts,
      rawEntryCount: rawCount,
      nextStartIndex: nextStartIndex,
      hasMore: hasMoreBlogger || hasMoreFederated,
      nextFederatedOffset: nextFederatedOffset,
      hasMoreFederated: hasMoreFederated,
      sourceWarning: sourceWarning,
    );
  }

  Future<BloggerPlayback> resolve(String postKey) async {
    final body = await api.resolvePublicBloggerVideo(postKey);
    if (body['provider'] != 'blogger' ||
        body['resolved'] != true || body['videoUrl'] is! String) {
      throw const FormatException('Main did not return a verified Blogger player');
    }
    final player = Uri.tryParse(body['videoUrl'].toString());
    if (player == null || player.scheme != 'https' ||
        player.userInfo.isNotEmpty || player.hasPort || player.hasFragment) {
      throw const FormatException('Invalid Blogger playback URL');
    }
    final mode = body['playerMode'];
    if (mode == 'native' && body['rangeVerified'] == true &&
        (body['mimeType']?.toString().startsWith('video/') ?? false) &&
        isDirectBloggerUrl(player)) {
      return BloggerPlayback(player, BloggerPlaybackMode.native);
    }
    if (mode == 'blogger_native' && isBloggerNativePlayerUrl(player)) {
      return BloggerPlayback(player, BloggerPlaybackMode.bloggerNative);
    }
    throw const FormatException('Unsupported or untrusted Blogger playback mode');
  }

  BloggerPlayback resolveFederated(BloggerVideoPost post) {
    if (!post.isFederated || post.videoUrl == null) {
      throw const FormatException('Remote video reference is unavailable');
    }
    final uri = Uri.tryParse(post.videoUrl!);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasPort || uri.hasFragment) {
      throw const FormatException('Invalid remote video URL');
    }
    return BloggerPlayback(uri, BloggerPlaybackMode.remoteNative);
  }

  static bool isDirectBloggerUrl(Uri uri) {
    final host = uri.host.toLowerCase();
    final trusted = host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'bp.blogspot.com' || host.endsWith('.bp.blogspot.com');
    final path = uri.path.toLowerCase();
    return uri.scheme == 'https' && trusted &&
        (path.endsWith('.mp4') || path.endsWith('.webm') ||
         path.endsWith('.m4v') || path.endsWith('.ogg') || path.endsWith('.ogv') || path.contains('/video/'));
  }

  static bool isBloggerNativePlayerUrl(Uri uri) =>
      uri.scheme == 'https' && uri.host.toLowerCase() == 'www.blogger.com' &&
      uri.path == '/video.g' && (uri.queryParameters['token'] ?? '').isNotEmpty;

  void close() {}
}
/// Focused full-screen Blogger player for a video opened from a member profile.
class BloggerVideoPlayerScreen extends StatefulWidget {
  const BloggerVideoPlayerScreen({
    super.key,
    required this.api,
    required this.postKey,
    required this.title,
    required this.author,
    this.description = '',
    this.thumbnailUrl,
  });

  final BloggerVideoSocialApi api;
  final String postKey;
  final String title;
  final String author;
  final String description;
  final String? thumbnailUrl;

  @override
  State<BloggerVideoPlayerScreen> createState() => _BloggerVideoPlayerScreenState();
}

class _BloggerVideoPlayerScreenState extends State<BloggerVideoPlayerScreen> {
  late final BloggerVideoFeedClient _client;

  @override
  void initState() {
    super.initState();
    _client = BloggerVideoFeedClient(widget.api);
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final post = BloggerVideoPost(
      postKey: widget.postKey,
      title: widget.title,
      author: widget.author,
      description: widget.description,
      thumbnailUrl: widget.thumbnailUrl,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: _BloggerVideoCard(
        post: post,
        client: _client,
        api: widget.api,
        engagement: const {},
        active: true,
      ),
    );
  }
}

class BloggerVideoFeedScreen extends StatefulWidget {
  const BloggerVideoFeedScreen({super.key, required this.api, this.isActive = true});
  final BloggerVideoSocialApi api;
  final bool isActive;

  @override
  State<BloggerVideoFeedScreen> createState() => _BloggerVideoFeedScreenState();
}

class _BloggerVideoFeedScreenState extends State<BloggerVideoFeedScreen> {
  late final PageController _pages;
  late final BloggerVideoFeedClient _client;
  List<BloggerVideoPost> _posts = const [];
  int _active = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _nextStartIndex = 1;
  int _nextFederatedOffset = 0;
  String? _error;
  final Map<String, Map<String, dynamic>> _engagementByPostKey = {};

  @override
  void initState() {
    super.initState();
    _pages = PageController();
    _client = BloggerVideoFeedClient(widget.api);
    if (widget.isActive) _load();
  }

  @override
  void dispose() {
    _pages.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _loadingMore = false; _hasMore = true; _nextStartIndex = 1; _nextFederatedOffset = 0; _error = null; _engagementByPostKey.clear(); });
    try {
      final page = await _client.loadVideoPage(startIndex: 1, federatedOffset: 0);
      if (!mounted) return;
      setState(() {
        _posts = page.posts;
        _active = 0;
        _nextStartIndex = page.nextStartIndex;
        _nextFederatedOffset = page.nextFederatedOffset;
        _hasMore = page.hasMore;
        _error = page.sourceWarning;
        _loading = false;
      });
      _loadEngagementFor(page.posts);
      if (_pages.hasClients) _pages.jumpToPage(0);
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _client.loadVideoPage(
        startIndex: _nextStartIndex,
        federatedOffset: _nextFederatedOffset,
      );
      if (!mounted) return;
      final known = _posts.map((post) => post.postKey).toSet();
      final newPosts = page.posts.where((post) => known.add(post.postKey)).toList(growable: false);
      setState(() {
        _posts.addAll(newPosts);
        _nextStartIndex = page.nextStartIndex;
        _nextFederatedOffset = page.nextFederatedOffset;
        _hasMore = page.hasMore;
        _error = page.sourceWarning;
        _loadingMore = false;
      });
      if (newPosts.isNotEmpty) _loadEngagementFor(newPosts);
    } catch (error) {
      if (mounted) {
        setState(() { _loadingMore = false; _error = error.toString(); });
      }
    }
  }

  int _engagementCount(dynamic value) => value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '') ?? 0;

  Future<void> _loadEngagementFor(List<BloggerVideoPost> posts) async {
    final snapshots = <String, Map<String, dynamic>>{};
    final bloggerPosts = posts.where((post) => !post.isFederated).toList(growable: false);
    for (final post in posts.where((post) => post.isFederated)) {
      snapshots[post.postKey] = {
        'liked': post.liked,
        'likeCount': post.likes,
        'commentCount': post.replies,
        'reposted': post.boosted,
        'repostCount': post.reposts,
      };
    }
    if (snapshots.isNotEmpty && mounted) {
      setState(() => _engagementByPostKey.addAll(snapshots));
    }
    final keys = bloggerPosts.map((post) => post.postKey).toSet().toList(growable: false);
    if (keys.isEmpty) return;
    try {
      // Blogger engagement stays batched; ActivityPub state is supplied by
      // the signed federation discovery response and never sent to Blogger APIs.
      final payload = await widget.api.getFeedEngagement(keys);
      final raw = payload['data'];
      final data = raw is Map ? Map<String, dynamic>.from(raw) : payload;
      final reactions = data['reactions'];
      final comments = data['comments'];
      final reposts = data['reposts'];
      final bloggerSnapshots = <String, Map<String, dynamic>>{};
      for (final key in keys) {
        final reaction = reactions is Map ? reactions[key] : null;
        final commentCount = comments is Map ? comments[key] : null;
        final repost = reposts is Map ? reposts[key] : null;
        bloggerSnapshots[key] = {
          'liked': reaction is Map && reaction['liked'] == true,
          'likeCount': reaction is Map ? _engagementCount(reaction['count']) : 0,
          'commentCount': _engagementCount(commentCount),
          'reposted': repost is Map && repost['reposted'] == true,
          'repostCount': repost is Map ? _engagementCount(repost['count']) : 0,
        };
      }
      if (!mounted) return;
      setState(() => _engagementByPostKey.addAll(bloggerSnapshots));
    } catch (_) {
      // Video playback must not wait for optional engagement hydration.
    }
  }

  @override
  void didUpdateWidget(covariant BloggerVideoFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      if (_posts.isEmpty) {
        _load();
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: _loading
      ? const Center(child: CircularProgressIndicator(color: Colors.white))
      : _error != null && _posts.isEmpty
        ? _empty(_error!, retry: true)
        : _posts.isEmpty
          ? _empty('No Blogger or followed Fediverse videos are ready yet.', retry: true)
          : Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pages,
                  scrollDirection: Axis.vertical,
                  pageSnapping: true,
                  itemCount: _posts.length + (_hasMore ? 1 : 0),
                  onPageChanged: (index) {
                    setState(() => _active = index);
                    if (index >= _posts.length || index >= _posts.length - 3) _loadMore();
                  },
                  itemBuilder: (_, index) => index >= _posts.length
                    ? const Center(child: CircularProgressIndicator(color: Colors.white))
                    : _BloggerVideoCard(
                    key: ValueKey(_posts[index].postKey),
                    post: _posts[index],
                    client: _client,
                    api: widget.api,
                    engagement: _engagementByPostKey[_posts[index].postKey] ?? const {},
                    active: widget.isActive && index == _active,
                  ),
                ),
                if (_error != null && _posts.isNotEmpty)
                  Positioned(
                    top: 58,
                    left: 16,
                    right: 16,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xCC17191F),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 8,
                  left: 16,
                  right: 12,
                  child: SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        const Text('REELS', style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                          shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                        )),
                        const Spacer(),
                        const Text('For you', style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                        )),
                        IconButton(
                          tooltip: 'Refresh videos',
                          onPressed: _loading ? null : _load,
                          color: Colors.white,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
  );

  Widget _empty(String message, {bool retry = false}) => Center(
    child: Padding(padding: const EdgeInsets.all(24), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.video_library_outlined, color: Colors.white54, size: 48),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70)),
        if (retry) ...[
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh),
            label: const Text('Try again')),
        ],
      ],
    )),
  );
}

class _BloggerVideoCard extends StatefulWidget {
  const _BloggerVideoCard({super.key, required this.post,
    required this.client, required this.api, required this.engagement, required this.active});
  final BloggerVideoPost post;
  final BloggerVideoFeedClient client;
  final BloggerVideoSocialApi api;
  final Map<String, dynamic> engagement;
  final bool active;

  @override
  State<_BloggerVideoCard> createState() => _BloggerVideoCardState();
}

class _BloggerVideoCardState extends State<_BloggerVideoCard>
    with WidgetsBindingObserver {
  BloggerPlayback? _playback;
  VideoPlayerController? _player;
  WebViewController? _web;
  bool _loading = true;
  bool _failed = false;
  bool _muted = true;
  bool _appResumed = true;
  String? _error;
  bool _resolving = false;
  bool _liked = false;
  bool _reposted = false;
  bool _busyLike = false;
  bool _busyRepost = false;
  bool _following = false;
  bool _followPending = false;
  bool _busyFollow = false;
  bool _engagementChangedLocally = false;
  int _likeCount = 0;
  int _commentCount = 0;
  int _repostCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _liked = widget.engagement['liked'] == true || widget.post.liked;
    _likeCount = _count(widget.engagement['likeCount'] ?? widget.post.likes);
    _commentCount = _count(widget.engagement['commentCount'] ?? widget.post.replies);
    _reposted = widget.engagement['reposted'] == true || widget.post.boosted;
    _repostCount = _count(widget.engagement['repostCount'] ?? widget.post.reposts);
    _following = widget.post.following;
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant _BloggerVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engagement.isNotEmpty && widget.engagement.isEmpty) {
      // A feed refresh invalidates the previous optimistic snapshot guard.
      _engagementChangedLocally = false;
    }
    if (!_engagementChangedLocally && !mapEquals(oldWidget.engagement, widget.engagement)) {
      setState(() {
        _liked = widget.engagement['liked'] == true;
        _likeCount = _count(widget.engagement['likeCount']);
        _commentCount = _count(widget.engagement['commentCount']);
        _reposted = widget.engagement['reposted'] == true;
        _repostCount = _count(widget.engagement['repostCount']);
      });
    }
    if (oldWidget.active != widget.active) {
      if (widget.active && _appResumed) {
        final player = _player;
        if (player?.value.isInitialized == true) {
          unawaited(player!.play());
        } else {
          // A page can become active again while source resolution or native
          // initialization is still finishing. _start coalesces the request.
          unawaited(_start());
        }
      } else if (!widget.active) {
        final player = _player;
        if (player?.value.isInitialized == true) unawaited(player!.pause());
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
          _web?.loadRequest(Uri.parse('about:blank'));
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (!_appResumed) {
      final player = _player;
      if (player?.value.isInitialized == true) unawaited(player!.pause());
      if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
        _web?.loadRequest(Uri.parse('about:blank'));
      }
    } else if (widget.active) {
      final player = _player;
      if (player?.value.isInitialized == true) {
        unawaited(player!.play());
      } else {
        unawaited(_start());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player?.removeListener(_refresh);
    _player?.dispose();
    super.dispose();
  }

  void _refresh() { if (mounted) setState(() {}); }

  Map<String, dynamic> _data(Map<String, dynamic> payload) {
    final value = payload['data'];
    return value is Map ? Map<String, dynamic>.from(value) : payload;
  }

  int _count(dynamic value) => value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '') ?? 0;

  Future<void> _toggleLike() async {
    if (_busyLike) return;
    final next = !_liked;
    _engagementChangedLocally = true;
    setState(() { _busyLike = true; _liked = next; _likeCount += next ? 1 : -1; if (_likeCount < 0) _likeCount = 0; });
    try {
      final result = widget.post.isFederated
          ? _data(await widget.client.federationApi!.setFederatedInteraction(
              objectId: widget.post.objectId ?? widget.post.postKey,
              type: 'Like',
              active: next,
            ))
          : _data(await widget.api.setPostLiked(widget.post.postKey, liked: next));
      if (!mounted) return;
      if (result.containsKey('count')) setState(() => _likeCount = _count(result['count']));
    } catch (error) {
      if (!mounted) return;
      setState(() { _liked = !next; _likeCount += next ? -1 : 1; });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not update like: $error')),
      );
    } finally {
      if (mounted) setState(() => _busyLike = false);
    }
  }

  Future<void> _toggleRepost() async {
    if (_busyRepost) return;
    final next = !_reposted;
    _engagementChangedLocally = true;
    setState(() { _busyRepost = true; _reposted = next; _repostCount += next ? 1 : -1; if (_repostCount < 0) _repostCount = 0; });
    try {
      final result = widget.post.isFederated
          ? _data(await widget.client.federationApi!.setFederatedInteraction(
              objectId: widget.post.objectId ?? widget.post.postKey,
              type: 'Announce',
              active: next,
            ))
          : _data(await widget.api.setPostReposted(widget.post.postKey, reposted: next));
      if (!mounted) return;
      if (result.containsKey('count')) setState(() => _repostCount = _count(result['count']));
    } catch (error) {
      if (!mounted) return;
      setState(() { _reposted = !next; _repostCount += next ? -1 : 1; });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not update repost: $error')),
      );
    } finally {
      if (mounted) setState(() => _busyRepost = false);
    }
  }

  Future<void> _toggleFollow() async {
    final federation = widget.client.federationApi;
    final actorUrl = widget.post.actorUrl ?? '';
    if (!widget.post.isFederated || federation == null || actorUrl.isEmpty || _busyFollow) return;
    final follow = !(_following || _followPending);
    setState(() => _busyFollow = true);
    try {
      final result = _data(await federation.setFederatedFollow(
        actorUrl: actorUrl,
        following: follow,
      ));
      if (!mounted) return;
      setState(() {
        _following = result['following'] == true;
        _followPending = follow && result['pending'] == true;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Could not update remote follow: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyFollow = false);
    }
  }

  Future<void> _showFederatedReplyComposer() async {
    final federation = widget.client.federationApi;
    final objectId = widget.post.objectId ?? widget.post.postKey;
    if (federation == null || objectId.isEmpty) return;
    final controller = TextEditingController();
    final messenger = ScaffoldMessenger.maybeOf(context);
    var sending = false;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF17191F),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, refreshSheet) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Reply to remote conversation · $_commentCount',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  const Text('Your reply will be signed and delivered to the originating ActivityPub instance.',
                    style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    onChanged: (_) => refreshSheet(() {}),
                    maxLength: 5000,
                    minLines: 2,
                    maxLines: 5,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'Write a public reply…',
                      hintStyle: TextStyle(color: Colors.white54),
                      counterStyle: TextStyle(color: Colors.white38),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: sending || controller.text.trim().isEmpty ? null : () async {
                        refreshSheet(() => sending = true);
                        try {
                          await federation.replyToFederatedPost(
                            objectId: objectId,
                            content: controller.text,
                          );
                          if (!mounted) return;
                          setState(() => _commentCount += 1);
                          if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                          if (messenger?.mounted == true) {
                            messenger!.showSnackBar(
                              const SnackBar(content: Text('Reply queued for signed federation delivery.')),
                            );
                          }
                        } catch (error) {
                          refreshSheet(() => sending = false);
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
                              SnackBar(content: Text('Reply could not be sent: $error')),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.send_rounded),
                      label: Text(sending ? 'Sending…' : 'Send reply'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _showComments() async {
    if (widget.post.isFederated) {
      await _showFederatedReplyComposer();
      return;
    }
    final controller = TextEditingController();
    var sending = false;
    try {
      final payload = _data(await widget.api.listPostComments(widget.post.postKey));
      final raw = payload['comments'];
      final comments = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF17191F),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, refreshSheet) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.62,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Comments · $_commentCount',
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    Expanded(child: comments.isEmpty
                      ? const Center(child: Text('Be the first to comment.', style: TextStyle(color: Colors.white70)))
                      : ListView.separated(
                          itemCount: comments.length,
                          separatorBuilder: (_, __) => const Divider(color: Colors.white12),
                          itemBuilder: (_, index) {
                            final row = comments[index];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text((row['display_name'] ?? 'Testagram member').toString(),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                              subtitle: Text((row['body'] ?? '').toString(),
                                style: const TextStyle(color: Colors.white70)),
                            );
                          },
                        )),
                    Row(children: [
                      Expanded(child: TextField(
                        controller: controller,
                        onChanged: (_) => refreshSheet(() {}),
                        maxLength: 2000,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          hintText: 'Add a comment…',
                          hintStyle: TextStyle(color: Colors.white54),
                          counterStyle: TextStyle(color: Colors.white38),
                        ),
                      )),
                      IconButton(
                        tooltip: 'Send comment',
                        onPressed: sending || controller.text.trim().isEmpty ? null : () async {
                          refreshSheet(() => sending = true);
                          try {
                            await widget.api.createPostComment(widget.post.postKey, controller.text);
                            if (!mounted) return;
                            setState(() => _commentCount += 1);
                            if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                          } catch (error) {
                            refreshSheet(() => sending = false);
                            if (sheetContext.mounted) {
                              ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
                                SnackBar(content: Text('Comment could not be sent: $error')),
                              );
                            }
                          }
                        },
                        icon: const Icon(Icons.send_rounded, color: Colors.white),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Comments are unavailable: $error')),
        );
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _start() async {
    if (_resolving || !widget.active || !_appResumed) return;
    _resolving = true;
    setState(() { _loading = true; _failed = false; _error = null; });
    try {
      final BloggerPlayback playback;
      if (widget.post.isFederated) {
        playback = widget.client.resolveFederated(widget.post);
      } else {
        playback = await widget.client.resolve(widget.post.postKey);
      }
      if (!mounted || !widget.active) return;
      _playback = playback;
      if (playback.mode == BloggerPlaybackMode.native ||
          playback.mode == BloggerPlaybackMode.remoteNative) {
        final player = VideoPlayerController.networkUrl(playback.url);
        _player = player;
        await player.initialize();
        await player.setLooping(true);
        await player.setVolume(_muted ? 0 : 1);
        player.addListener(_refresh);
        if (!mounted || !widget.active) {
          if (identical(_player, player)) _player = null;
          await player.dispose();
          return;
        }
        // Initialization may complete after Android/iOS has already sent the
        // app to the background. Never start playback from that late completion.
        if (_appResumed) {
          await player.play();
        } else {
          await player.pause();
        }
      } else if (kIsWeb) {
        // The Blogger token player is rendered inline by BloggerNativePlayer.
      } else {
        final existingWeb = _web;
        if (existingWeb != null) {
          await existingWeb.loadRequest(playback.url);
        } else {
          final web = WebViewController();
          await web.setJavaScriptMode(JavaScriptMode.unrestricted);
          await web.setBackgroundColor(Colors.black);
          // Android WebView otherwise requires a user gesture before the
          // cross-origin Blogger native player may begin media playback.
          // This is scoped to the active, visible video card; inactive cards
          // unload the player in didUpdateWidget and app lifecycle handling.
          if (web.platform is AndroidWebViewController) {
            await (web.platform as AndroidWebViewController)
                .setMediaPlaybackRequiresUserGesture(false);
          }
          await web.setNavigationDelegate(NavigationDelegate(
            onNavigationRequest: (request) {
              if (request.url == 'about:blank') return NavigationDecision.navigate;
              final uri = Uri.tryParse(request.url);
              if (uri == null || uri.scheme != 'https') { return NavigationDecision.prevent; }
              final host = uri.host.toLowerCase();
              if (host.contains('youtube.com') || host.contains('youtu.be') ||
                  host.contains('ytimg.com')) { return NavigationDecision.prevent; }
              final allowed = host == 'www.blogger.com' ||
                  host == 'blogger.googleusercontent.com' ||
                  host.endsWith('.blogger.googleusercontent.com') ||
                  host == 'bp.blogspot.com' || host.endsWith('.bp.blogspot.com') ||
                  host.endsWith('.googleusercontent.com') || host.endsWith('.gstatic.com') ||
                  host.endsWith('.googleapis.com');
              return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
            },
            onPageFinished: (_) { if (mounted) setState(() => _loading = false); },
            onWebResourceError: (error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() { _failed = true; _error = error.description; _loading = false; });
              }
            },
          ));
          _web = web;
          await web.loadRequest(playback.url);
        }
      }
      if (mounted) setState(() => _loading = false);
    } catch (error) {
      if (mounted) setState(() { _failed = true; _error = error.toString(); _loading = false; });
    } finally {
      _resolving = false;
      final nativePlaybackNeedsStart =
          _playback?.mode == BloggerPlaybackMode.native ||
          _playback?.mode == BloggerPlaybackMode.remoteNative;
      final playerReady = _player?.value.isInitialized == true;
      if (mounted && widget.active && !_failed &&
          (_playback == null || (nativePlaybackNeedsStart && !playerReady))) {
        // If the active page changed while an in-flight resolver was completing,
        // retry once the resolving guard is released instead of leaving a poster.
        scheduleMicrotask(() {
          if (mounted && widget.active && !_resolving && !_failed &&
              (_playback == null ||
               ((_playback?.mode == BloggerPlaybackMode.native ||
                 _playback?.mode == BloggerPlaybackMode.remoteNative) &&
                _player?.value.isInitialized != true))) {
            unawaited(_start());
          }
        });
      }
    }
  }

  Future<void> _openPost() async {
    final uri = Uri.tryParse(widget.post.canonicalUrl ?? widget.post.postKey);
    if (uri != null && uri.scheme == 'https') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _togglePlay() async {
    final player = _player;
    if (player == null) return;
    if (player.value.isPlaying) { await player.pause(); } else { await player.play(); }
  }

  Future<void> _toggleMute() async {
    final player = _player;
    if (player == null) return;
    _muted = !_muted;
    await player.setVolume(_muted ? 0 : 1);
    if (mounted) setState(() {});
  }

  Future<void> _copyPostLink() async {
    await Clipboard.setData(ClipboardData(text: widget.post.canonicalUrl ?? widget.post.postKey));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Video link copied')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final ready = player?.value.isInitialized == true;
    final description = widget.post.description.trim();
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF08090D)),
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative &&
            widget.active && kIsWeb)
          BloggerNativePlayer(url: _playback!.url),
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative &&
            _web != null && widget.active && !kIsWeb)
          WebViewWidget(controller: _web!),
        if (ready)
          Positioned.fill(
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: player!.value.size.width,
                height: player.value.size.height,
                child: VideoPlayer(player),
              ),
            ),
          ),
        if (!ready && _playback == null && widget.post.thumbnailUrl != null)
          Positioned.fill(
            child: Image.network(
              widget.post.thumbnailUrl!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        if (_loading)
          const Center(child: CircularProgressIndicator(color: Colors.white)),
        if (_failed)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, color: Colors.white70, size: 42),
                  Text(_error ?? 'Video unavailable',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white)),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _start,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: _openPost,
                    child: Text(widget.post.isFederated ? 'Open original post' : 'Open Blogger post'),
                  ),
                ],
              ),
            ),
          ),
        if (ready)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _togglePlay,
              child: Center(
                child: AnimatedOpacity(
                  opacity: player!.value.isPlaying ? 0 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: const CircleAvatar(
                    radius: 32,
                    backgroundColor: Color(0x99000000),
                    child: Icon(Icons.play_arrow_rounded,
                      color: Colors.white, size: 46),
                  ),
                ),
              ),
            ),
          ),
        const Positioned(
          top: 0, left: 0, right: 0, height: 150,
          child: IgnorePointer(child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x99000000), Colors.transparent],
            )),
          )),
        ),
        const Positioned(
          bottom: 0, left: 0, right: 0, height: 230,
          child: IgnorePointer(child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xCC000000), Colors.transparent],
            )),
          )),
        ),
        Positioned(
          right: 12, bottom: 112,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 23,
                backgroundColor: Colors.white,
                child: Text(
                  widget.post.author.trim().isEmpty
                      ? 'T' : widget.post.author.trim().substring(0, 1).toUpperCase(),
                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900),
                ),
              ),
              if (widget.post.isFederated && (widget.post.actorUrl ?? '').isNotEmpty) ...[
                _BloggerVideoRailAction(
                  icon: _following ? Icons.person_remove_alt_1_rounded : Icons.person_add_alt_1_rounded,
                  label: _followPending ? 'Requested' : _following ? 'Following' : 'Follow',
                  color: _following ? Colors.lightGreenAccent : Colors.white,
                  onTap: _busyFollow ? () {} : _toggleFollow,
                ),
                const SizedBox(height: 18),
              ],
              _BloggerVideoRailAction(
                icon: _liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                label: _likeCount == 0 ? 'Like' : '$_likeCount',
                color: _liked ? Colors.redAccent : Colors.white,
                onTap: _busyLike ? () {} : _toggleLike),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(
                icon: Icons.mode_comment_outlined,
                label: _commentCount == 0 ? 'Comment' : '$_commentCount',
                onTap: _showComments),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(
                icon: _reposted ? Icons.repeat_on_rounded : Icons.repeat_rounded,
                label: _repostCount == 0 ? 'Repost' : '$_repostCount',
                color: _reposted ? Colors.lightGreenAccent : Colors.white,
                onTap: _busyRepost ? () {} : _toggleRepost),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(icon: Icons.share_rounded,
                label: 'Share', onTap: _copyPostLink),
              if (_player != null) ...[
                const SizedBox(height: 18),
                _BloggerVideoRailAction(
                  icon: _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  label: _muted ? 'Muted' : 'Sound',
                  onTap: _toggleMute,
                ),
              ],
              const SizedBox(height: 18),
              _BloggerVideoRailAction(icon: Icons.open_in_new_rounded,
                label: 'Blogger', onTap: _openPost),
            ],
          ),
        ),
        Positioned(
          left: 18, right: 86, bottom: 38,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.post.isFederated ? 'FEDIVERSE · ACTIVITYPUB' : 'BLOGGER',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                ),
              ),
              const SizedBox(height: 5),
              Row(children: [
                const Icon(Icons.person_rounded, color: Colors.white70, size: 17),
                const SizedBox(width: 6),
                Expanded(child: Text(widget.post.author,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w900, fontSize: 15,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)]))),
              ]),
              const SizedBox(height: 7),
              Text(widget.post.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16,
                  fontWeight: FontWeight.w800,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 8)])),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(description, maxLines: 3, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)])),
              ],
              const SizedBox(height: 7),
              const Row(children: [
                Icon(Icons.cloud_done_outlined, color: Colors.white70, size: 14),
                SizedBox(width: 5),
                Text('Original media on Blogger',
                  style: TextStyle(color: Colors.white70, fontSize: 11)),
              ]),
            ],
          ),
        ),
        if (ready)
          Positioned(left: 0, right: 0, bottom: 0,
            child: VideoProgressIndicator(
              player!, allowScrubbing: true,
              padding: const EdgeInsets.symmetric(vertical: 5),
              colors: const VideoProgressColors(
                playedColor: Colors.white,
                bufferedColor: Colors.white54,
                backgroundColor: Colors.white24,
              ),
            )),
      ],
    );
  }
}

class _BloggerVideoRailAction extends StatelessWidget {
  const _BloggerVideoRailAction({
    required this.icon, required this.label, required this.onTap,
    this.color = Colors.white,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Material(
        color: const Color(0x55000000),
        shape: const CircleBorder(),
        child: IconButton(
          onPressed: onTap, color: color, iconSize: 25,
          tooltip: label, icon: Icon(icon),
        ),
      ),
      const SizedBox(height: 3),
      Text(label, style: const TextStyle(color: Colors.white,
        fontSize: 10, fontWeight: FontWeight.w700,
        shadows: [Shadow(color: Colors.black87, blurRadius: 6)])),
    ],
  );
}

).hasMatch(host)) return false;
  const blockedSuffixes = [
    '.localhost', '.local', '.internal', '.test', '.invalid', '.example',
    '.onion', '.lan', '.home', '.corp', '.arpa', '.nip.io', '.sslip.io',
    '.xip.io', '.localtest.me', '.lvh.me', '.traefik.me', '.vcap.me',
  ];
  return host != 'localhost' && !blockedSuffixes.any(host.endsWith);
}

class BloggerVideoPost {
  const BloggerVideoPost({
    required this.postKey,
    required this.title,
    required this.author,
    this.description = '',
    this.thumbnailUrl,
    this.origin = 'blogger',
    this.videoUrl,
    this.objectId,
    this.actorUrl,
    this.canonicalUrl,
    this.publishedAt,
    this.mediaType,
    this.liked = false,
    this.boosted = false,
    this.following = false,
    this.likes = 0,
    this.replies = 0,
    this.reposts = 0,
  });

  final String postKey;
  final String title;
  final String author;
  final String description;
  final String? thumbnailUrl;
  final String origin;
  final String? videoUrl;
  final String? objectId;
  final String? actorUrl;
  final String? canonicalUrl;
  final String? publishedAt;
  final String? mediaType;
  final bool liked;
  final bool boosted;
  final bool following;
  final int likes;
  final int replies;
  final int reposts;

  bool get isFederated => origin == 'activitypub';

  static String _text(dynamic value) =>
      value is Map ? (value[r'$t'] ?? '').toString() : (value?.toString() ?? '');

  factory BloggerVideoPost.fromAtom(Map<String, dynamic> row) {
    var key = _text(row['id']);
    final links = row['link'];
    if (links is List) {
      for (final item in links.whereType<Map>()) {
        if (item['rel'] == 'alternate' && item['href'] is String) {
          key = item['href'].toString();
          break;
        }
      }
    }
    final authors = row['author'];
    final author = authors is List && authors.isNotEmpty && authors.first is Map
        ? _text((authors.first as Map)['name']) : 'Testagram creator';
    final thumb = row[r'media$thumbnail'];
    final content = _text(row['summary'] ?? row['content'])
        .replaceAll(RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'&nbsp;|&#160;', caseSensitive: false), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return BloggerVideoPost(
      postKey: key,
      title: _text(row['title']).trim().isEmpty ? 'Blogger video' : _text(row['title']).trim(),
      author: author.trim().isEmpty ? 'Testagram creator' : author.trim(),
      description: content,
      thumbnailUrl: thumb is Map ? thumb['url']?.toString() : null,
      publishedAt: _text(row['published'] ?? row['updated']),
    );
  }

  static BloggerVideoPost? fromFederated(Map<String, dynamic> row) {
    final rawAttachments = row['attachments'];
    if (rawAttachments is! List) return null;
    Map<String, dynamic>? video;
    for (final value in rawAttachments) {
      if (value is! Map) continue;
      final candidate = Map<String, dynamic>.from(value);
      final type = (candidate['type'] ?? '').toString().toLowerCase();
      final mediaType = (candidate['mediaType'] ?? '').toString().toLowerCase();
      if (type == 'video' || mediaType.startsWith('video/')) {
        final uri = Uri.tryParse((candidate['url'] ?? '').toString());
        if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
            uri.userInfo.isEmpty && !uri.hasPort && !uri.hasFragment) {
          video = candidate;
          break;
        }
      }
    }
    if (video == null) return null;
    final objectId = (row['objectId'] ?? row['id'] ?? '').toString().trim();
    final canonicalUrl = (row['url'] ?? '').toString().trim();
    final postKey = objectId.isNotEmpty ? objectId : canonicalUrl;
    if (postKey.isEmpty) return null;
    final actorUrl = (row['actorUrl'] ?? '').toString().trim();
    final title = (row['title'] ?? '').toString().trim();
    final author = (row['author'] ?? row['handle'] ?? 'Fediverse creator').toString().trim();
    int count(dynamic value) => value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '') ?? 0;
    return BloggerVideoPost(
      postKey: postKey,
      title: title.isEmpty ? 'Federated video' : title,
      author: author.isEmpty ? 'Fediverse creator' : author,
      description: title,
      origin: 'activitypub',
      videoUrl: video['url'].toString(),
      objectId: objectId.isEmpty ? postKey : objectId,
      actorUrl: actorUrl,
      canonicalUrl: canonicalUrl.isEmpty ? postKey : canonicalUrl,
      publishedAt: row['published']?.toString(),
      mediaType: video['mediaType']?.toString(),
      liked: row['liked'] == true,
      boosted: row['boosted'] == true,
      following: row['personalized'] == true,
      likes: count(row['likes']),
      replies: count(row['replies']),
      reposts: count(row['reposts']),
    );
  }
}

enum BloggerPlaybackMode { native, remoteNative, bloggerNative }

class BloggerPlayback {
  const BloggerPlayback(this.url, this.mode);
  final Uri url;
  final BloggerPlaybackMode mode;
}

class BloggerVideoPage {
  const BloggerVideoPage({
    required this.posts,
    required this.rawEntryCount,
    required this.nextStartIndex,
    required this.hasMore,
    this.nextFederatedOffset = 0,
    this.hasMoreFederated = false,
    this.sourceWarning,
  });

  final List<BloggerVideoPost> posts;
  final int rawEntryCount;
  final int nextStartIndex;
  final bool hasMore;
  final int nextFederatedOffset;
  final bool hasMoreFederated;
  final String? sourceWarning;
}

class BloggerVideoFeedClient {
  BloggerVideoFeedClient(this.api);
  final BloggerVideoSocialApi api;

  Future<List<BloggerVideoPost>> loadVideos({int startIndex = 1}) async =>
      (await loadVideoPage(startIndex: startIndex)).posts;

  FederatedVideoSocialApi? get federationApi =>
      api is FederatedVideoSocialApi ? api as FederatedVideoSocialApi : null;

  Future<BloggerVideoPage> loadVideoPage({
    int startIndex = 1,
    int federatedOffset = 0,
  }) async {
    if (startIndex < 1) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must be positive');
    }
    if (federatedOffset < 0) {
      throw ArgumentError.value(federatedOffset, 'federatedOffset', 'Must not be negative');
    }

    Object? bloggerError;
    Map<String, dynamic>? decoded;
    try {
      decoded = await api.getPublicVideos(maxResults: 30, startIndex: startIndex);
      if (decoded['feed'] is! Map) {
        throw const FormatException('Invalid Main Blogger video feed');
      }
    } catch (error) {
      bloggerError = error;
    }

    var rawCount = 0;
    var nextStartIndex = startIndex;
    var hasMoreBlogger = false;
    var bloggerPosts = <BloggerVideoPost>[];
    if (decoded != null && decoded['feed'] is Map) {
      final feed = decoded['feed'] as Map;
      final entries = feed['entry'];
      rawCount = entries is List ? entries.length : 0;
      final totalValue = feed[r'openSearch$totalResults'];
      final totalText = totalValue is Map
          ? (totalValue[r'$t'] ?? '').toString()
          : totalValue?.toString() ?? '';
      final total = int.tryParse(totalText);
      nextStartIndex = startIndex + rawCount;
      hasMoreBlogger = rawCount > 0 &&
          (total != null ? nextStartIndex <= total : rawCount >= 30);
      bloggerPosts = entries is List
          ? entries.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
              .where((row) => (row['provider'] ?? 'blogger') == 'blogger')
              .map(BloggerVideoPost.fromAtom)
              .where((post) {
                final uri = Uri.tryParse(post.postKey);
                return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
                    uri.userInfo.isEmpty && !uri.hasPort && !uri.hasFragment;
              }).toList(growable: false)
          : <BloggerVideoPost>[];
    }

    var nextFederatedOffset = federatedOffset;
    var hasMoreFederated = false;
    var federatedPosts = <BloggerVideoPost>[];
    Object? federatedError;
    final discoveryApi = federationApi;
    if (discoveryApi != null) {
      try {
        final response = await discoveryApi.getFederatedDiscovery(
          limit: 60,
          offset: federatedOffset,
        );
        final rawData = response['data'];
        final discovery = rawData is Map
            ? Map<String, dynamic>.from(rawData)
            : response;
        final rawPosts = discovery['posts'];
        final rows = rawPosts is List
            ? rawPosts.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
            : const <Map<String, dynamic>>[];
        federatedPosts = rows
            .map(BloggerVideoPost.fromFederated)
            .whereType<BloggerVideoPost>()
            .toList(growable: false);
        hasMoreFederated = discovery['hasMore'] == true;
        final next = discovery['nextOffset'];
        nextFederatedOffset = next is num
            ? next.toInt()
            : federatedOffset + (rawPosts is List ? rawPosts.length : 0);
      } catch (error) {
        federatedError = error;
      }
    }

    if (bloggerError != null && (discoveryApi == null || federatedError != null)) {
      throw StateError('Blogger and Fediverse video sources are unavailable: $bloggerError; $federatedError');
    }

    final unique = <String, BloggerVideoPost>{};
    for (final post in [...bloggerPosts, ...federatedPosts]) {
      unique.putIfAbsent(post.postKey, () => post);
    }
    final posts = unique.values.toList(growable: false)
      ..sort((a, b) {
        final aTime = DateTime.tryParse(a.publishedAt ?? '')?.millisecondsSinceEpoch ?? 0;
        final bTime = DateTime.tryParse(b.publishedAt ?? '')?.millisecondsSinceEpoch ?? 0;
        return bTime.compareTo(aTime);
      });

    String? sourceWarning;
    if (bloggerError != null) {
      sourceWarning = 'Blogger videos are temporarily unavailable; showing followed Fediverse videos.';
    } else if (federatedError != null) {
      sourceWarning = 'Fediverse discovery is temporarily unavailable; showing Blogger videos.';
    }

    return BloggerVideoPage(
      posts: posts,
      rawEntryCount: rawCount,
      nextStartIndex: nextStartIndex,
      hasMore: hasMoreBlogger || hasMoreFederated,
      nextFederatedOffset: nextFederatedOffset,
      hasMoreFederated: hasMoreFederated,
      sourceWarning: sourceWarning,
    );
  }

  Future<BloggerPlayback> resolve(String postKey) async {
    final body = await api.resolvePublicBloggerVideo(postKey);
    if (body['provider'] != 'blogger' ||
        body['resolved'] != true || body['videoUrl'] is! String) {
      throw const FormatException('Main did not return a verified Blogger player');
    }
    final player = Uri.tryParse(body['videoUrl'].toString());
    if (player == null || player.scheme != 'https' ||
        player.userInfo.isNotEmpty || player.hasPort || player.hasFragment) {
      throw const FormatException('Invalid Blogger playback URL');
    }
    final mode = body['playerMode'];
    if (mode == 'native' && body['rangeVerified'] == true &&
        (body['mimeType']?.toString().startsWith('video/') ?? false) &&
        isDirectBloggerUrl(player)) {
      return BloggerPlayback(player, BloggerPlaybackMode.native);
    }
    if (mode == 'blogger_native' && isBloggerNativePlayerUrl(player)) {
      return BloggerPlayback(player, BloggerPlaybackMode.bloggerNative);
    }
    throw const FormatException('Unsupported or untrusted Blogger playback mode');
  }

  BloggerPlayback resolveFederated(BloggerVideoPost post) {
    if (!post.isFederated || post.videoUrl == null) {
      throw const FormatException('Remote video reference is unavailable');
    }
    final uri = Uri.tryParse(post.videoUrl!);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.hasPort || uri.hasFragment) {
      throw const FormatException('Invalid remote video URL');
    }
    return BloggerPlayback(uri, BloggerPlaybackMode.remoteNative);
  }

  static bool isDirectBloggerUrl(Uri uri) {
    final host = uri.host.toLowerCase();
    final trusted = host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'bp.blogspot.com' || host.endsWith('.bp.blogspot.com');
    final path = uri.path.toLowerCase();
    return uri.scheme == 'https' && trusted &&
        (path.endsWith('.mp4') || path.endsWith('.webm') ||
         path.endsWith('.m4v') || path.endsWith('.ogg') || path.endsWith('.ogv') || path.contains('/video/'));
  }

  static bool isBloggerNativePlayerUrl(Uri uri) =>
      uri.scheme == 'https' && uri.host.toLowerCase() == 'www.blogger.com' &&
      uri.path == '/video.g' && (uri.queryParameters['token'] ?? '').isNotEmpty;

  void close() {}
}
/// Focused full-screen Blogger player for a video opened from a member profile.
class BloggerVideoPlayerScreen extends StatefulWidget {
  const BloggerVideoPlayerScreen({
    super.key,
    required this.api,
    required this.postKey,
    required this.title,
    required this.author,
    this.description = '',
    this.thumbnailUrl,
  });

  final BloggerVideoSocialApi api;
  final String postKey;
  final String title;
  final String author;
  final String description;
  final String? thumbnailUrl;

  @override
  State<BloggerVideoPlayerScreen> createState() => _BloggerVideoPlayerScreenState();
}

class _BloggerVideoPlayerScreenState extends State<BloggerVideoPlayerScreen> {
  late final BloggerVideoFeedClient _client;

  @override
  void initState() {
    super.initState();
    _client = BloggerVideoFeedClient(widget.api);
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final post = BloggerVideoPost(
      postKey: widget.postKey,
      title: widget.title,
      author: widget.author,
      description: widget.description,
      thumbnailUrl: widget.thumbnailUrl,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: _BloggerVideoCard(
        post: post,
        client: _client,
        api: widget.api,
        engagement: const {},
        active: true,
      ),
    );
  }
}

class BloggerVideoFeedScreen extends StatefulWidget {
  const BloggerVideoFeedScreen({super.key, required this.api, this.isActive = true});
  final BloggerVideoSocialApi api;
  final bool isActive;

  @override
  State<BloggerVideoFeedScreen> createState() => _BloggerVideoFeedScreenState();
}

class _BloggerVideoFeedScreenState extends State<BloggerVideoFeedScreen> {
  late final PageController _pages;
  late final BloggerVideoFeedClient _client;
  List<BloggerVideoPost> _posts = const [];
  int _active = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _nextStartIndex = 1;
  int _nextFederatedOffset = 0;
  String? _error;
  final Map<String, Map<String, dynamic>> _engagementByPostKey = {};

  @override
  void initState() {
    super.initState();
    _pages = PageController();
    _client = BloggerVideoFeedClient(widget.api);
    if (widget.isActive) _load();
  }

  @override
  void dispose() {
    _pages.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _loadingMore = false; _hasMore = true; _nextStartIndex = 1; _nextFederatedOffset = 0; _error = null; _engagementByPostKey.clear(); });
    try {
      final page = await _client.loadVideoPage(startIndex: 1, federatedOffset: 0);
      if (!mounted) return;
      setState(() {
        _posts = page.posts;
        _active = 0;
        _nextStartIndex = page.nextStartIndex;
        _nextFederatedOffset = page.nextFederatedOffset;
        _hasMore = page.hasMore;
        _error = page.sourceWarning;
        _loading = false;
      });
      _loadEngagementFor(page.posts);
      if (_pages.hasClients) _pages.jumpToPage(0);
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _client.loadVideoPage(
        startIndex: _nextStartIndex,
        federatedOffset: _nextFederatedOffset,
      );
      if (!mounted) return;
      final known = _posts.map((post) => post.postKey).toSet();
      final newPosts = page.posts.where((post) => known.add(post.postKey)).toList(growable: false);
      setState(() {
        _posts.addAll(newPosts);
        _nextStartIndex = page.nextStartIndex;
        _nextFederatedOffset = page.nextFederatedOffset;
        _hasMore = page.hasMore;
        _error = page.sourceWarning;
        _loadingMore = false;
      });
      if (newPosts.isNotEmpty) _loadEngagementFor(newPosts);
    } catch (error) {
      if (mounted) {
        setState(() { _loadingMore = false; _error = error.toString(); });
      }
    }
  }

  int _engagementCount(dynamic value) => value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '') ?? 0;

  Future<void> _loadEngagementFor(List<BloggerVideoPost> posts) async {
    final snapshots = <String, Map<String, dynamic>>{};
    final bloggerPosts = posts.where((post) => !post.isFederated).toList(growable: false);
    for (final post in posts.where((post) => post.isFederated)) {
      snapshots[post.postKey] = {
        'liked': post.liked,
        'likeCount': post.likes,
        'commentCount': post.replies,
        'reposted': post.boosted,
        'repostCount': post.reposts,
      };
    }
    if (snapshots.isNotEmpty && mounted) {
      setState(() => _engagementByPostKey.addAll(snapshots));
    }
    final keys = bloggerPosts.map((post) => post.postKey).toSet().toList(growable: false);
    if (keys.isEmpty) return;
    try {
      // Blogger engagement stays batched; ActivityPub state is supplied by
      // the signed federation discovery response and never sent to Blogger APIs.
      final payload = await widget.api.getFeedEngagement(keys);
      final raw = payload['data'];
      final data = raw is Map ? Map<String, dynamic>.from(raw) : payload;
      final reactions = data['reactions'];
      final comments = data['comments'];
      final reposts = data['reposts'];
      final bloggerSnapshots = <String, Map<String, dynamic>>{};
      for (final key in keys) {
        final reaction = reactions is Map ? reactions[key] : null;
        final commentCount = comments is Map ? comments[key] : null;
        final repost = reposts is Map ? reposts[key] : null;
        bloggerSnapshots[key] = {
          'liked': reaction is Map && reaction['liked'] == true,
          'likeCount': reaction is Map ? _engagementCount(reaction['count']) : 0,
          'commentCount': _engagementCount(commentCount),
          'reposted': repost is Map && repost['reposted'] == true,
          'repostCount': repost is Map ? _engagementCount(repost['count']) : 0,
        };
      }
      if (!mounted) return;
      setState(() => _engagementByPostKey.addAll(bloggerSnapshots));
    } catch (_) {
      // Video playback must not wait for optional engagement hydration.
    }
  }

  @override
  void didUpdateWidget(covariant BloggerVideoFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      if (_posts.isEmpty) {
        _load();
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: _loading
      ? const Center(child: CircularProgressIndicator(color: Colors.white))
      : _error != null && _posts.isEmpty
        ? _empty(_error!, retry: true)
        : _posts.isEmpty
          ? _empty('No Blogger or followed Fediverse videos are ready yet.', retry: true)
          : Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pages,
                  scrollDirection: Axis.vertical,
                  pageSnapping: true,
                  itemCount: _posts.length + (_hasMore ? 1 : 0),
                  onPageChanged: (index) {
                    setState(() => _active = index);
                    if (index >= _posts.length || index >= _posts.length - 3) _loadMore();
                  },
                  itemBuilder: (_, index) => index >= _posts.length
                    ? const Center(child: CircularProgressIndicator(color: Colors.white))
                    : _BloggerVideoCard(
                    key: ValueKey(_posts[index].postKey),
                    post: _posts[index],
                    client: _client,
                    api: widget.api,
                    engagement: _engagementByPostKey[_posts[index].postKey] ?? const {},
                    active: widget.isActive && index == _active,
                  ),
                ),
                if (_error != null && _posts.isNotEmpty)
                  Positioned(
                    top: 58,
                    left: 16,
                    right: 16,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xCC17191F),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 8,
                  left: 16,
                  right: 12,
                  child: SafeArea(
                    bottom: false,
                    child: Row(
                      children: [
                        const Text('REELS', style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                          shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                        )),
                        const Spacer(),
                        const Text('For you', style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                        )),
                        IconButton(
                          tooltip: 'Refresh videos',
                          onPressed: _loading ? null : _load,
                          color: Colors.white,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
  );

  Widget _empty(String message, {bool retry = false}) => Center(
    child: Padding(padding: const EdgeInsets.all(24), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.video_library_outlined, color: Colors.white54, size: 48),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70)),
        if (retry) ...[
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh),
            label: const Text('Try again')),
        ],
      ],
    )),
  );
}

class _BloggerVideoCard extends StatefulWidget {
  const _BloggerVideoCard({super.key, required this.post,
    required this.client, required this.api, required this.engagement, required this.active});
  final BloggerVideoPost post;
  final BloggerVideoFeedClient client;
  final BloggerVideoSocialApi api;
  final Map<String, dynamic> engagement;
  final bool active;

  @override
  State<_BloggerVideoCard> createState() => _BloggerVideoCardState();
}

class _BloggerVideoCardState extends State<_BloggerVideoCard>
    with WidgetsBindingObserver {
  BloggerPlayback? _playback;
  VideoPlayerController? _player;
  WebViewController? _web;
  bool _loading = true;
  bool _failed = false;
  bool _muted = true;
  bool _appResumed = true;
  String? _error;
  bool _resolving = false;
  bool _liked = false;
  bool _reposted = false;
  bool _busyLike = false;
  bool _busyRepost = false;
  bool _following = false;
  bool _followPending = false;
  bool _busyFollow = false;
  bool _engagementChangedLocally = false;
  int _likeCount = 0;
  int _commentCount = 0;
  int _repostCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _liked = widget.engagement['liked'] == true || widget.post.liked;
    _likeCount = _count(widget.engagement['likeCount'] ?? widget.post.likes);
    _commentCount = _count(widget.engagement['commentCount'] ?? widget.post.replies);
    _reposted = widget.engagement['reposted'] == true || widget.post.boosted;
    _repostCount = _count(widget.engagement['repostCount'] ?? widget.post.reposts);
    _following = widget.post.following;
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant _BloggerVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engagement.isNotEmpty && widget.engagement.isEmpty) {
      // A feed refresh invalidates the previous optimistic snapshot guard.
      _engagementChangedLocally = false;
    }
    if (!_engagementChangedLocally && !mapEquals(oldWidget.engagement, widget.engagement)) {
      setState(() {
        _liked = widget.engagement['liked'] == true;
        _likeCount = _count(widget.engagement['likeCount']);
        _commentCount = _count(widget.engagement['commentCount']);
        _reposted = widget.engagement['reposted'] == true;
        _repostCount = _count(widget.engagement['repostCount']);
      });
    }
    if (oldWidget.active != widget.active) {
      if (widget.active && _appResumed) {
        final player = _player;
        if (player?.value.isInitialized == true) {
          unawaited(player!.play());
        } else {
          // A page can become active again while source resolution or native
          // initialization is still finishing. _start coalesces the request.
          unawaited(_start());
        }
      } else if (!widget.active) {
        final player = _player;
        if (player?.value.isInitialized == true) unawaited(player!.pause());
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
          _web?.loadRequest(Uri.parse('about:blank'));
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (!_appResumed) {
      final player = _player;
      if (player?.value.isInitialized == true) unawaited(player!.pause());
      if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
        _web?.loadRequest(Uri.parse('about:blank'));
      }
    } else if (widget.active) {
      final player = _player;
      if (player?.value.isInitialized == true) {
        unawaited(player!.play());
      } else {
        unawaited(_start());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player?.removeListener(_refresh);
    _player?.dispose();
    super.dispose();
  }

  void _refresh() { if (mounted) setState(() {}); }

  Map<String, dynamic> _data(Map<String, dynamic> payload) {
    final value = payload['data'];
    return value is Map ? Map<String, dynamic>.from(value) : payload;
  }

  int _count(dynamic value) => value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '') ?? 0;

  Future<void> _toggleLike() async {
    if (_busyLike) return;
    final next = !_liked;
    _engagementChangedLocally = true;
    setState(() { _busyLike = true; _liked = next; _likeCount += next ? 1 : -1; if (_likeCount < 0) _likeCount = 0; });
    try {
      final result = widget.post.isFederated
          ? _data(await widget.client.federationApi!.setFederatedInteraction(
              objectId: widget.post.objectId ?? widget.post.postKey,
              type: 'Like',
              active: next,
            ))
          : _data(await widget.api.setPostLiked(widget.post.postKey, liked: next));
      if (!mounted) return;
      if (result.containsKey('count')) setState(() => _likeCount = _count(result['count']));
    } catch (error) {
      if (!mounted) return;
      setState(() { _liked = !next; _likeCount += next ? -1 : 1; });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not update like: $error')),
      );
    } finally {
      if (mounted) setState(() => _busyLike = false);
    }
  }

  Future<void> _toggleRepost() async {
    if (_busyRepost) return;
    final next = !_reposted;
    _engagementChangedLocally = true;
    setState(() { _busyRepost = true; _reposted = next; _repostCount += next ? 1 : -1; if (_repostCount < 0) _repostCount = 0; });
    try {
      final result = widget.post.isFederated
          ? _data(await widget.client.federationApi!.setFederatedInteraction(
              objectId: widget.post.objectId ?? widget.post.postKey,
              type: 'Announce',
              active: next,
            ))
          : _data(await widget.api.setPostReposted(widget.post.postKey, reposted: next));
      if (!mounted) return;
      if (result.containsKey('count')) setState(() => _repostCount = _count(result['count']));
    } catch (error) {
      if (!mounted) return;
      setState(() { _reposted = !next; _repostCount += next ? -1 : 1; });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not update repost: $error')),
      );
    } finally {
      if (mounted) setState(() => _busyRepost = false);
    }
  }

  Future<void> _toggleFollow() async {
    final federation = widget.client.federationApi;
    final actorUrl = widget.post.actorUrl ?? '';
    if (!widget.post.isFederated || federation == null || actorUrl.isEmpty || _busyFollow) return;
    final follow = !(_following || _followPending);
    setState(() => _busyFollow = true);
    try {
      final result = _data(await federation.setFederatedFollow(
        actorUrl: actorUrl,
        following: follow,
      ));
      if (!mounted) return;
      setState(() {
        _following = result['following'] == true;
        _followPending = follow && result['pending'] == true;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Could not update remote follow: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyFollow = false);
    }
  }

  Future<void> _showFederatedReplyComposer() async {
    final federation = widget.client.federationApi;
    final objectId = widget.post.objectId ?? widget.post.postKey;
    if (federation == null || objectId.isEmpty) return;
    final controller = TextEditingController();
    final messenger = ScaffoldMessenger.maybeOf(context);
    var sending = false;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF17191F),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, refreshSheet) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Reply to remote conversation · $_commentCount',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  const Text('Your reply will be signed and delivered to the originating ActivityPub instance.',
                    style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    onChanged: (_) => refreshSheet(() {}),
                    maxLength: 5000,
                    minLines: 2,
                    maxLines: 5,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'Write a public reply…',
                      hintStyle: TextStyle(color: Colors.white54),
                      counterStyle: TextStyle(color: Colors.white38),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: sending || controller.text.trim().isEmpty ? null : () async {
                        refreshSheet(() => sending = true);
                        try {
                          await federation.replyToFederatedPost(
                            objectId: objectId,
                            content: controller.text,
                          );
                          if (!mounted) return;
                          setState(() => _commentCount += 1);
                          if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                          if (messenger?.mounted == true) {
                            messenger!.showSnackBar(
                              const SnackBar(content: Text('Reply queued for signed federation delivery.')),
                            );
                          }
                        } catch (error) {
                          refreshSheet(() => sending = false);
                          if (sheetContext.mounted) {
                            ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
                              SnackBar(content: Text('Reply could not be sent: $error')),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.send_rounded),
                      label: Text(sending ? 'Sending…' : 'Send reply'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _showComments() async {
    if (widget.post.isFederated) {
      await _showFederatedReplyComposer();
      return;
    }
    final controller = TextEditingController();
    var sending = false;
    try {
      final payload = _data(await widget.api.listPostComments(widget.post.postKey));
      final raw = payload['comments'];
      final comments = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF17191F),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, refreshSheet) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.62,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Comments · $_commentCount',
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    Expanded(child: comments.isEmpty
                      ? const Center(child: Text('Be the first to comment.', style: TextStyle(color: Colors.white70)))
                      : ListView.separated(
                          itemCount: comments.length,
                          separatorBuilder: (_, __) => const Divider(color: Colors.white12),
                          itemBuilder: (_, index) {
                            final row = comments[index];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text((row['display_name'] ?? 'Testagram member').toString(),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                              subtitle: Text((row['body'] ?? '').toString(),
                                style: const TextStyle(color: Colors.white70)),
                            );
                          },
                        )),
                    Row(children: [
                      Expanded(child: TextField(
                        controller: controller,
                        onChanged: (_) => refreshSheet(() {}),
                        maxLength: 2000,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          hintText: 'Add a comment…',
                          hintStyle: TextStyle(color: Colors.white54),
                          counterStyle: TextStyle(color: Colors.white38),
                        ),
                      )),
                      IconButton(
                        tooltip: 'Send comment',
                        onPressed: sending || controller.text.trim().isEmpty ? null : () async {
                          refreshSheet(() => sending = true);
                          try {
                            await widget.api.createPostComment(widget.post.postKey, controller.text);
                            if (!mounted) return;
                            setState(() => _commentCount += 1);
                            if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                          } catch (error) {
                            refreshSheet(() => sending = false);
                            if (sheetContext.mounted) {
                              ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
                                SnackBar(content: Text('Comment could not be sent: $error')),
                              );
                            }
                          }
                        },
                        icon: const Icon(Icons.send_rounded, color: Colors.white),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Comments are unavailable: $error')),
        );
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _start() async {
    if (_resolving || !widget.active || !_appResumed) return;
    _resolving = true;
    setState(() { _loading = true; _failed = false; _error = null; });
    try {
      final BloggerPlayback playback;
      if (widget.post.isFederated) {
        playback = widget.client.resolveFederated(widget.post);
      } else {
        playback = await widget.client.resolve(widget.post.postKey);
      }
      if (!mounted || !widget.active) return;
      _playback = playback;
      if (playback.mode == BloggerPlaybackMode.native ||
          playback.mode == BloggerPlaybackMode.remoteNative) {
        final player = VideoPlayerController.networkUrl(playback.url);
        _player = player;
        await player.initialize();
        await player.setLooping(true);
        await player.setVolume(_muted ? 0 : 1);
        player.addListener(_refresh);
        if (!mounted || !widget.active) {
          if (identical(_player, player)) _player = null;
          await player.dispose();
          return;
        }
        // Initialization may complete after Android/iOS has already sent the
        // app to the background. Never start playback from that late completion.
        if (_appResumed) {
          await player.play();
        } else {
          await player.pause();
        }
      } else if (kIsWeb) {
        // The Blogger token player is rendered inline by BloggerNativePlayer.
      } else {
        final existingWeb = _web;
        if (existingWeb != null) {
          await existingWeb.loadRequest(playback.url);
        } else {
          final web = WebViewController();
          await web.setJavaScriptMode(JavaScriptMode.unrestricted);
          await web.setBackgroundColor(Colors.black);
          // Android WebView otherwise requires a user gesture before the
          // cross-origin Blogger native player may begin media playback.
          // This is scoped to the active, visible video card; inactive cards
          // unload the player in didUpdateWidget and app lifecycle handling.
          if (web.platform is AndroidWebViewController) {
            await (web.platform as AndroidWebViewController)
                .setMediaPlaybackRequiresUserGesture(false);
          }
          await web.setNavigationDelegate(NavigationDelegate(
            onNavigationRequest: (request) {
              if (request.url == 'about:blank') return NavigationDecision.navigate;
              final uri = Uri.tryParse(request.url);
              if (uri == null || uri.scheme != 'https') { return NavigationDecision.prevent; }
              final host = uri.host.toLowerCase();
              if (host.contains('youtube.com') || host.contains('youtu.be') ||
                  host.contains('ytimg.com')) { return NavigationDecision.prevent; }
              final allowed = host == 'www.blogger.com' ||
                  host == 'blogger.googleusercontent.com' ||
                  host.endsWith('.blogger.googleusercontent.com') ||
                  host == 'bp.blogspot.com' || host.endsWith('.bp.blogspot.com') ||
                  host.endsWith('.googleusercontent.com') || host.endsWith('.gstatic.com') ||
                  host.endsWith('.googleapis.com');
              return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
            },
            onPageFinished: (_) { if (mounted) setState(() => _loading = false); },
            onWebResourceError: (error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() { _failed = true; _error = error.description; _loading = false; });
              }
            },
          ));
          _web = web;
          await web.loadRequest(playback.url);
        }
      }
      if (mounted) setState(() => _loading = false);
    } catch (error) {
      if (mounted) setState(() { _failed = true; _error = error.toString(); _loading = false; });
    } finally {
      _resolving = false;
      final nativePlaybackNeedsStart =
          _playback?.mode == BloggerPlaybackMode.native ||
          _playback?.mode == BloggerPlaybackMode.remoteNative;
      final playerReady = _player?.value.isInitialized == true;
      if (mounted && widget.active && !_failed &&
          (_playback == null || (nativePlaybackNeedsStart && !playerReady))) {
        // If the active page changed while an in-flight resolver was completing,
        // retry once the resolving guard is released instead of leaving a poster.
        scheduleMicrotask(() {
          if (mounted && widget.active && !_resolving && !_failed &&
              (_playback == null ||
               ((_playback?.mode == BloggerPlaybackMode.native ||
                 _playback?.mode == BloggerPlaybackMode.remoteNative) &&
                _player?.value.isInitialized != true))) {
            unawaited(_start());
          }
        });
      }
    }
  }

  Future<void> _openPost() async {
    final uri = Uri.tryParse(widget.post.canonicalUrl ?? widget.post.postKey);
    if (uri != null && uri.scheme == 'https') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _togglePlay() async {
    final player = _player;
    if (player == null) return;
    if (player.value.isPlaying) { await player.pause(); } else { await player.play(); }
  }

  Future<void> _toggleMute() async {
    final player = _player;
    if (player == null) return;
    _muted = !_muted;
    await player.setVolume(_muted ? 0 : 1);
    if (mounted) setState(() {});
  }

  Future<void> _copyPostLink() async {
    await Clipboard.setData(ClipboardData(text: widget.post.canonicalUrl ?? widget.post.postKey));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Video link copied')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final ready = player?.value.isInitialized == true;
    final description = widget.post.description.trim();
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF08090D)),
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative &&
            widget.active && kIsWeb)
          BloggerNativePlayer(url: _playback!.url),
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative &&
            _web != null && widget.active && !kIsWeb)
          WebViewWidget(controller: _web!),
        if (ready)
          Positioned.fill(
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: player!.value.size.width,
                height: player.value.size.height,
                child: VideoPlayer(player),
              ),
            ),
          ),
        if (!ready && _playback == null && widget.post.thumbnailUrl != null)
          Positioned.fill(
            child: Image.network(
              widget.post.thumbnailUrl!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        if (_loading)
          const Center(child: CircularProgressIndicator(color: Colors.white)),
        if (_failed)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, color: Colors.white70, size: 42),
                  Text(_error ?? 'Video unavailable',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white)),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _start,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: _openPost,
                    child: Text(widget.post.isFederated ? 'Open original post' : 'Open Blogger post'),
                  ),
                ],
              ),
            ),
          ),
        if (ready)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _togglePlay,
              child: Center(
                child: AnimatedOpacity(
                  opacity: player!.value.isPlaying ? 0 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: const CircleAvatar(
                    radius: 32,
                    backgroundColor: Color(0x99000000),
                    child: Icon(Icons.play_arrow_rounded,
                      color: Colors.white, size: 46),
                  ),
                ),
              ),
            ),
          ),
        const Positioned(
          top: 0, left: 0, right: 0, height: 150,
          child: IgnorePointer(child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x99000000), Colors.transparent],
            )),
          )),
        ),
        const Positioned(
          bottom: 0, left: 0, right: 0, height: 230,
          child: IgnorePointer(child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xCC000000), Colors.transparent],
            )),
          )),
        ),
        Positioned(
          right: 12, bottom: 112,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 23,
                backgroundColor: Colors.white,
                child: Text(
                  widget.post.author.trim().isEmpty
                      ? 'T' : widget.post.author.trim().substring(0, 1).toUpperCase(),
                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900),
                ),
              ),
              if (widget.post.isFederated && (widget.post.actorUrl ?? '').isNotEmpty) ...[
                _BloggerVideoRailAction(
                  icon: _following ? Icons.person_remove_alt_1_rounded : Icons.person_add_alt_1_rounded,
                  label: _followPending ? 'Requested' : _following ? 'Following' : 'Follow',
                  color: _following ? Colors.lightGreenAccent : Colors.white,
                  onTap: _busyFollow ? () {} : _toggleFollow,
                ),
                const SizedBox(height: 18),
              ],
              _BloggerVideoRailAction(
                icon: _liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                label: _likeCount == 0 ? 'Like' : '$_likeCount',
                color: _liked ? Colors.redAccent : Colors.white,
                onTap: _busyLike ? () {} : _toggleLike),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(
                icon: Icons.mode_comment_outlined,
                label: _commentCount == 0 ? 'Comment' : '$_commentCount',
                onTap: _showComments),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(
                icon: _reposted ? Icons.repeat_on_rounded : Icons.repeat_rounded,
                label: _repostCount == 0 ? 'Repost' : '$_repostCount',
                color: _reposted ? Colors.lightGreenAccent : Colors.white,
                onTap: _busyRepost ? () {} : _toggleRepost),
              const SizedBox(height: 18),
              _BloggerVideoRailAction(icon: Icons.share_rounded,
                label: 'Share', onTap: _copyPostLink),
              if (_player != null) ...[
                const SizedBox(height: 18),
                _BloggerVideoRailAction(
                  icon: _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  label: _muted ? 'Muted' : 'Sound',
                  onTap: _toggleMute,
                ),
              ],
              const SizedBox(height: 18),
              _BloggerVideoRailAction(icon: Icons.open_in_new_rounded,
                label: 'Blogger', onTap: _openPost),
            ],
          ),
        ),
        Positioned(
          left: 18, right: 86, bottom: 38,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.post.isFederated ? 'FEDIVERSE · ACTIVITYPUB' : 'BLOGGER',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                ),
              ),
              const SizedBox(height: 5),
              Row(children: [
                const Icon(Icons.person_rounded, color: Colors.white70, size: 17),
                const SizedBox(width: 6),
                Expanded(child: Text(widget.post.author,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w900, fontSize: 15,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)]))),
              ]),
              const SizedBox(height: 7),
              Text(widget.post.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16,
                  fontWeight: FontWeight.w800,
                  shadows: [Shadow(color: Colors.black87, blurRadius: 8)])),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(description, maxLines: 3, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 8)])),
              ],
              const SizedBox(height: 7),
              const Row(children: [
                Icon(Icons.cloud_done_outlined, color: Colors.white70, size: 14),
                SizedBox(width: 5),
                Text('Original media on Blogger',
                  style: TextStyle(color: Colors.white70, fontSize: 11)),
              ]),
            ],
          ),
        ),
        if (ready)
          Positioned(left: 0, right: 0, bottom: 0,
            child: VideoProgressIndicator(
              player!, allowScrubbing: true,
              padding: const EdgeInsets.symmetric(vertical: 5),
              colors: const VideoProgressColors(
                playedColor: Colors.white,
                bufferedColor: Colors.white54,
                backgroundColor: Colors.white24,
              ),
            )),
      ],
    );
  }
}

class _BloggerVideoRailAction extends StatelessWidget {
  const _BloggerVideoRailAction({
    required this.icon, required this.label, required this.onTap,
    this.color = Colors.white,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Material(
        color: const Color(0x55000000),
        shape: const CircleBorder(),
        child: IconButton(
          onPressed: onTap, color: color, iconSize: 25,
          tooltip: label, icon: Icon(icon),
        ),
      ),
      const SizedBox(height: 3),
      Text(label, style: const TextStyle(color: Colors.white,
        fontSize: 10, fontWeight: FontWeight.w700,
        shadows: [Shadow(color: Colors.black87, blurRadius: 6)])),
    ],
  );
}

