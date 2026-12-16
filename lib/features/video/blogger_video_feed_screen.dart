import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';

class BloggerVideoPost {
  const BloggerVideoPost({required this.postKey, required this.title,
    required this.author, this.description = '', this.thumbnailUrl});
  final String postKey;
  final String title;
  final String author;
  final String description;
  final String? thumbnailUrl;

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
    return BloggerVideoPost(
      postKey: key,
      title: _text(row['title']).trim().isEmpty ? 'Blogger video' : _text(row['title']).trim(),
      author: author.trim().isEmpty ? 'Testagram creator' : author.trim(),
      description: _text(row['summary']).replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\\s+'), ' ').trim(),
      thumbnailUrl: thumb is Map ? thumb['url']?.toString() : null,
    );
  }
}

enum BloggerPlaybackMode { native, bloggerNative }

class BloggerPlayback {
  const BloggerPlayback(this.url, this.mode);
  final Uri url;
  final BloggerPlaybackMode mode;
}

class BloggerVideoFeedClient {
  BloggerVideoFeedClient(this.baseUri, {http.Client? client})
      : _client = client ?? http.Client();
  final Uri baseUri;
  final http.Client _client;

  Future<List<BloggerVideoPost>> loadVideos() async {
    final uri = baseUri.resolve('/api/public/videos').replace(
      queryParameters: const {'maxResults': '30', 'startIndex': '1'});
    final response = await _client.get(uri, headers: const {
      'accept': 'application/json', 'cache-control': 'no-cache'});
    if (response.statusCode != 200) {
      throw StateError('Main Blogger video feed returned HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map || decoded['feed'] is! Map) {
      throw const FormatException('Invalid Main Blogger video feed');
    }
    final entries = (decoded['feed'] as Map)['entry'];
    if (entries is! List) return const [];
    return entries.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
      .where((row) => (row['provider'] ?? 'blogger') == 'blogger')
      .map(BloggerVideoPost.fromAtom)
      .where((post) {
        final uri = Uri.tryParse(post.postKey);
        return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
            uri.userInfo.isEmpty && !uri.hasPort && !uri.hasFragment;
      }).toList(growable: false);
  }

  Future<BloggerPlayback> resolve(String postKey) async {
    final uri = baseUri.resolve('/api/public/blogger-video')
        .replace(queryParameters: {'postKey': postKey});
    final response = await _client.get(uri, headers: const {
      'accept': 'application/json', 'cache-control': 'no-cache'});
    if (response.statusCode != 200) {
      throw StateError('Blogger player resolution returned HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body);
    if (body is! Map || body['provider'] != 'blogger' ||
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

  void close() => _client.close();
}

class BloggerVideoFeedScreen extends StatefulWidget {
  const BloggerVideoFeedScreen({super.key, required this.mainWorkerBaseUri,
    this.isActive = true});
  final Uri mainWorkerBaseUri;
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
  String? _error;

  @override
  void initState() {
    super.initState();
    _pages = PageController();
    _client = BloggerVideoFeedClient(widget.mainWorkerBaseUri);
    if (widget.isActive) _load();
  }

  @override
  void dispose() {
    _pages.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final posts = await _client.loadVideos();
      if (!mounted) return;
      setState(() { _posts = posts; _active = 0; _loading = false; });
      if (_pages.hasClients) _pages.jumpToPage(0);
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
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
          ? _empty('No public Blogger videos are ready yet.')
          : Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pages,
                  scrollDirection: Axis.vertical,
                  pageSnapping: true,
                  itemCount: _posts.length,
                  onPageChanged: (index) => setState(() => _active = index),
                  itemBuilder: (_, index) => _BloggerVideoCard(
                    key: ValueKey(_posts[index].postKey),
                    post: _posts[index],
                    client: _client,
                    active: widget.isActive && index == _active,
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
                        const Text('VIDEOS', style: TextStyle(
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
    required this.client, required this.active});
  final BloggerVideoPost post;
  final BloggerVideoFeedClient client;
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
  String? _error;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant _BloggerVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      if (widget.active) {
        if (_playback?.mode == BloggerPlaybackMode.native) {
          _player?.play();
        } else {
          _start();
        }
      } else {
        _player?.pause();
        if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
          _web?.loadRequest(Uri.parse('about:blank'));
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _player?.pause();
      if (_playback?.mode == BloggerPlaybackMode.bloggerNative) {
        _web?.loadRequest(Uri.parse('about:blank'));
      }
    } else if (widget.active) {
      if (_playback?.mode == BloggerPlaybackMode.native) {
        _player?.play();
      } else {
        _start();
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

  Future<void> _start() async {
    if (_resolving || !widget.active) return;
    _resolving = true;
    setState(() { _loading = true; _failed = false; _error = null; });
    try {
      final playback = await widget.client.resolve(widget.post.postKey);
      if (!mounted || !widget.active) return;
      _playback = playback;
      if (playback.mode == BloggerPlaybackMode.native) {
        final player = VideoPlayerController.networkUrl(playback.url);
        _player = player;
        await player.initialize();
        await player.setLooping(true);
        await player.setVolume(_muted ? 0 : 1);
        player.addListener(_refresh);
        if (!mounted || !widget.active) { await player.dispose(); return; }
        await player.play();
      } else if (kIsWeb) {
        await launchUrl(playback.url, mode: LaunchMode.externalApplication);
      } else {
        final existingWeb = _web;
        if (existingWeb != null) {
          await existingWeb.loadRequest(playback.url);
        } else {
          final web = WebViewController();
          await web.setJavaScriptMode(JavaScriptMode.unrestricted);
          await web.setBackgroundColor(Colors.black);
          await web.setNavigationDelegate(NavigationDelegate(
            onNavigationRequest: (request) {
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
    }
  }

  Future<void> _openPost() async {
    final uri = Uri.tryParse(widget.post.postKey);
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

  Future<void> _fullscreen() async {
    final player = _player;
    if (player == null || !player.value.isInitialized) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
      _FullscreenBloggerPlayer(controller: player)));
  }

  Future<void> _copyPostLink() async {
    await Clipboard.setData(ClipboardData(text: widget.post.postKey));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Blogger video link copied')),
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
                  Text(_error ?? 'Blogger video unavailable',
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
                    child: const Text('Open Blogger post'),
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
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Material(
        color: const Color(0x55000000),
        shape: const CircleBorder(),
        child: IconButton(
          onPressed: onTap, color: Colors.white, iconSize: 25,
          tooltip: label, icon: Icon(icon),
        ),
      ),
      const SizedBox(height: 3),
      Text(label, style: const TextStyle(color: Colors.white,
        fontSize: 10, fontWeight: FontWeight.w700,
        shadows: [Shadow(color: Colors.black87, blurRadius: 6)])),
    ],
  );


class _FullscreenBloggerPlayer extends StatefulWidget {
  const _FullscreenBloggerPlayer({required this.controller});
  final VideoPlayerController controller;
  @override
  State<_FullscreenBloggerPlayer> createState() => _FullscreenBloggerPlayerState();
}

class _FullscreenBloggerPlayerState extends State<_FullscreenBloggerPlayer> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }
  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: Stack(children: [
      Center(child: AspectRatio(
        aspectRatio: widget.controller.value.aspectRatio,
        child: VideoPlayer(widget.controller))),
      Positioned(top: 8, left: 8, child: IconButton(
        color: Colors.white, onPressed: () => Navigator.pop(context),
        icon: const Icon(Icons.close_fullscreen))),
      Positioned(left: 16, right: 16, bottom: 16,
        child: VideoProgressIndicator(widget.controller, allowScrubbing: true)),
    ]),
  );
}
