import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/backend_api.dart';

class VideoFeedScreen extends StatefulWidget {
  const VideoFeedScreen({
    super.key,
    required this.api,
    required this.videoApiBaseUri,
    this.isActive = true,
    this.initialVideos,
    this.initialIndex = 0,
  });

  final BackendApi api;
  // Kept for constructor compatibility. Playback never uses a separate video API.
  final Uri? videoApiBaseUri;
  final bool isActive;
  final List<Map<String, dynamic>>? initialVideos;
  final int initialIndex;

  @override
  State<VideoFeedScreen> createState() => _VideoFeedScreenState();
}

class _VideoFeedScreenState extends State<VideoFeedScreen> {
  late final PageController _pages;
  VideoPlayerController? _player;
  List<Map<String, dynamic>> _videos = [];
  int _active = 0;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pages = PageController(initialPage: widget.initialIndex);
    final initial = widget.initialVideos;
    if (initial != null && initial.isNotEmpty) {
      _videos = List<Map<String, dynamic>>.from(initial);
      _active = widget.initialIndex.clamp(0, _videos.length - 1).toInt();
      _loading = false;
      if (widget.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _activate(_active));
      }
    } else if (widget.isActive) {
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant VideoFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) {
      if (!widget.isActive) {
        _player?.pause();
      } else if (_videos.isEmpty && !_busy) {
        _load();
      } else {
        _activate(_active);
      }
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Main's shared public index is the only video feed authority.
      final items = await widget.api.getVideoFeed();
      if (!mounted) return;
      setState(() {
        _videos = items;
        _loading = false;
        _active = items.isEmpty ? 0 : _active.clamp(0, items.length - 1).toInt();
      });
      if (items.isNotEmpty && widget.isActive) {
        await _activate(_active);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    } finally {
      _busy = false;
    }
  }

  bool _isTrustedBloggerVideo(Uri uri) {
    final host = uri.host.toLowerCase();
    final bloggerHost = host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'bp.blogspot.com' || host.endsWith('.bp.blogspot.com');
    return uri.scheme == 'https' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        bloggerHost &&
        RegExp(r'\.(mp4|m4v|webm|ogv|ogg)$', caseSensitive: false).hasMatch(uri.path);
  }

  bool _isBloggerNativePlayer(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.toLowerCase() == 'www.blogger.com' &&
      uri.path == '/video.g' &&
      (uri.queryParameters['token'] ?? '').length >= 8 &&
      uri.userInfo.isEmpty &&
      !uri.hasPort;

  Future<void> _activate(int index) async {
    if (index < 0 || index >= _videos.length) return;
    final old = _player;
    _player = null;
    await old?.dispose();
    if (!mounted) return;

    final raw = (_videos[index]['video_url'] ?? '').toString().trim();
    final uri = Uri.tryParse(raw);
    if (uri == null || !_isTrustedBloggerVideo(uri)) {
      setState(() {
        _active = index;
        _error = null;
      });
      return;
    }

    final player = VideoPlayerController.networkUrl(uri);
    _player = player;
    setState(() {
      _active = index;
      _error = null;
    });
    try {
      await player.initialize();
      await player.setLooping(false);
      if (!mounted || _player != player || _active != index) {
        await player.dispose();
        return;
      }
      if (widget.isActive) await player.play();
    } catch (error) {
      if (mounted && _player == player) {
        setState(() => _error = 'Blogger video could not be played. Check the connection and retry. ($error)');
      }
    }
  }

  Future<void> _retry() async {
    final player = _player;
    if (player != null) {
      try {
        await player.pause();
        await player.seekTo(Duration.zero);
        await player.initialize();
        if (widget.isActive) await player.play();
        if (mounted) setState(() => _error = null);
        return;
      } catch (_) {}
    }
    await _activate(_active);
  }

  Future<void> _openBloggerPlayer(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || !_isBloggerNativePlayer(uri)) {
      _notice('This Blogger player link is not valid.');
      return;
    }
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) _notice('Could not open the Blogger native video player.');
  }

  void _notice(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: const Text('Testagram Videos', style: TextStyle(fontWeight: FontWeight.w900)),
      actions: [
        IconButton(
          tooltip: 'Refresh Blogger videos',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator(color: Colors.white))
        : _error != null && _videos.isEmpty
            ? _empty(_error!, retry: true)
            : _videos.isEmpty
                ? _empty('No public Blogger videos are ready yet.')
                : PageView.builder(
                    controller: _pages,
                    scrollDirection: Axis.vertical,
                    itemCount: _videos.length,
                    onPageChanged: (index) => _activate(index),
                    itemBuilder: (context, index) {
                      final video = _videos[index];
                      final player = index == _active ? _player : null;
                      final ready = player?.value.isInitialized == true;
                      final nativePlayerUrl = (video['native_player_url'] ?? '').toString();
                      final posterUrl = (video['poster_url'] ?? '').toString();
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Color(0xFF101014)),
                          if (!ready && posterUrl.isNotEmpty)
                            Image.network(
                              posterUrl,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) =>
                                  const ColoredBox(color: Color(0xFF101014)),
                            ),
                          if (ready)
                            Center(
                              child: AspectRatio(
                                aspectRatio: player!.value.aspectRatio,
                                child: VideoPlayer(player),
                              ),
                            ),
                          if (ready && player!.value.isBuffering)
                            const Center(
                              child: CircularProgressIndicator(color: Colors.white),
                            ),
                          if (ready)
                            Positioned(
                              left: 18,
                              right: 18,
                              bottom: 112,
                              child: VideoProgressIndicator(
                                player!,
                                allowScrubbing: true,
                                colors: const VideoProgressColors(
                                  playedColor: Colors.white,
                                  bufferedColor: Colors.white54,
                                  backgroundColor: Colors.white24,
                                ),
                              ),
                            ),
                          if (!ready && nativePlayerUrl.isNotEmpty)
                            Center(
                              child: FilledButton.icon(
                                onPressed: () => _openBloggerPlayer(nativePlayerUrl),
                                icon: const Icon(Icons.open_in_new_rounded),
                                label: const Text('Open Blogger native player'),
                              ),
                            ),
                          Positioned(
                            left: 18,
                            right: 18,
                            bottom: 28,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (video['title'] ?? 'Blogger video').toString(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  (video['channel_name'] ?? 'Testagram creator').toString(),
                                  style: const TextStyle(color: Colors.white70),
                                ),
                                if (_error != null) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          _error!,
                                          style: const TextStyle(color: Colors.white70),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: _retry,
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (ready)
                            Positioned(
                              top: 8,
                              right: 8,
                              child: IconButton(
                                tooltip: player!.value.isPlaying ? 'Pause video' : 'Play video',
                                onPressed: () => setState(() {
                                  if (player.value.isPlaying) {
                                    player.pause();
                                  } else {
                                    player.play();
                                  }
                                }),
                                icon: Icon(
                                  player.value.isPlaying
                                      ? Icons.pause_circle
                                      : Icons.play_circle,
                                  color: Colors.white,
                                  size: 38,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
  );

  Widget _empty(String message, {bool retry = false}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.video_library_outlined, color: Colors.white70, size: 54),
          const SizedBox(height: 16),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
          if (retry) ...[
            const SizedBox(height: 14),
            FilledButton(onPressed: _load, child: const Text('Try again')),
          ],
        ],
      ),
    ),
  );
}
