import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:video_player/video_player.dart';

/// Inline, muted-by-default Blogger CDN playback for ordinary member posts.
/// Signed query parameters are passed to VideoPlayerController unchanged.
class BloggerFeedVideoPlayer extends StatefulWidget {
  const BloggerFeedVideoPlayer({super.key, required this.url});

  final String url;

  static bool isTrustedBloggerMediaUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty ||
        uri.hasPort || uri.hasFragment) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'bp.blogspot.com' ||
        host.endsWith('.bp.blogspot.com');
  }

  @override
  State<BloggerFeedVideoPlayer> createState() => _BloggerFeedVideoPlayerState();
}

class _BloggerFeedVideoPlayerState extends State<BloggerFeedVideoPlayer>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  ScrollPosition? _scrollPosition;
  bool _active = false;
  bool _appResumed = true;
  bool _starting = false;
  bool _muted = true;
  bool _userPaused = false;
  String? _error;
  bool _visibilityCheckScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!BloggerFeedVideoPlayer.isTrustedBloggerMediaUrl(widget.url)) {
      _error = 'This Blogger video URL is not trusted.';
    }
  }

  @override
  void didUpdateWidget(covariant BloggerFeedVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _active = false;
      _userPaused = false;
      _error = BloggerFeedVideoPlayer.isTrustedBloggerMediaUrl(widget.url)
          ? null
          : 'This Blogger video URL is not trusted.';
      unawaited(_replaceSource());
      _scheduleVisibilityCheck();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Scrollable.maybeOf(context)?.position;
    if (!identical(next, _scrollPosition)) {
      _scrollPosition?.removeListener(_scheduleVisibilityCheck);
      _scrollPosition = next;
      _scrollPosition?.addListener(_scheduleVisibilityCheck);
    }
    _scheduleVisibilityCheck();
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityCheckScheduled) return;
    _visibilityCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckScheduled = false;
      if (mounted) _syncVisibility();
    });
  }

  bool _isAtLeastHalfVisible() {
    final object = context.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) return false;
    final position = _scrollPosition;
    if (position != null && position.hasContentDimensions &&
        position.viewportDimension > 0) {
      try {
        final viewport = RenderAbstractViewport.of(object);
        final leading = viewport.getOffsetToReveal(object, 0).offset;
        final trailing = viewport.getOffsetToReveal(object, 1).offset;
        final extent = trailing - leading;
        if (extent <= 0) return false;
        final visibleStart = position.pixels;
        final visibleEnd = visibleStart + position.viewportDimension;
        final overlap = (math.min(trailing, visibleEnd) -
                math.max(leading, visibleStart))
            .clamp(0.0, extent);
        return overlap / extent >= 0.5;
      } catch (_) {
        // Fall back to screen geometry for nested or unusual scrollables.
      }
    }
    final rect = object.localToGlobal(Offset.zero) & object.size;
    final screen = MediaQuery.sizeOf(context);
    final clipped = rect.intersect(
      Rect.fromLTWH(0, 0, screen.width, screen.height),
    );
    return !clipped.isEmpty &&
        clipped.height / math.max(1.0, rect.height) >= 0.5;
  }

  void _syncVisibility() {
    final visible = _error == null && _isAtLeastHalfVisible();
    if (visible == _active) return;
    _active = visible;
    final controller = _controller;
    if (!visible) {
      if (controller?.value.isInitialized == true) {
        unawaited(controller!.pause());
      }
    } else if (_appResumed && !_userPaused) {
      unawaited(_start());
    }
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    if (_starting || !_active || !_appResumed || _userPaused || _error != null) {
      return;
    }
    _starting = true;
    try {
      var controller = _controller;
      if (controller == null) {
        controller = VideoPlayerController.networkUrl(
          Uri.parse(widget.url),
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
        );
        _controller = controller;
        controller.addListener(_onControllerChanged);
        await controller.setLooping(false);
        await controller.setVolume(_muted ? 0 : 1);
        await controller.initialize();
      }
      if (!mounted || controller != _controller) return;
      if (_active && _appResumed && !_userPaused) {
        await controller.play();
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Video playback failed: $error');
    } finally {
      _starting = false;
      if (mounted) setState(() {});
    }
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _replaceSource() async {
    final old = _controller;
    _controller = null;
    old?.removeListener(_onControllerChanged);
    if (old != null) await old.dispose();
    if (mounted && _active && _appResumed && !_userPaused && _error == null) {
      await _start();
    }
  }

  Future<void> _togglePlayback() async {
    final controller = _controller;
    if (controller?.value.isInitialized != true) {
      _userPaused = false;
      await _start();
      return;
    }
    if (controller!.value.isPlaying) {
      _userPaused = true;
      await controller.pause();
    } else {
      _userPaused = false;
      if (_active && _appResumed) await controller.play();
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleMute() async {
    _muted = !_muted;
    final controller = _controller;
    if (controller?.value.isInitialized == true) {
      await controller!.setVolume(_muted ? 0 : 1);
    }
    if (mounted) setState(() {});
  }

  Future<void> _retry() async {
    setState(() {
      _error = null;
      _userPaused = false;
    });
    await _replaceSource();
    if (_active && _appResumed) await _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    final controller = _controller;
    if (!_appResumed) {
      if (controller?.value.isInitialized == true) {
        unawaited(controller!.pause());
      }
    } else if (_active && !_userPaused) {
      unawaited(_start());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    final controller = _controller;
    controller?.removeListener(_onControllerChanged);
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller?.value.isInitialized == true;
    return SizedBox(
      height: 230,
      width: double.infinity,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (ready)
              Positioned.fill(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: controller!.value.size.width,
                    height: controller.value.size.height,
                    child: VideoPlayer(controller),
                  ),
                ),
              ),
            if (_error != null)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, color: Colors.white),
                  const SizedBox(height: 8),
                  Text(_error!, style: const TextStyle(color: Colors.white),
                      textAlign: TextAlign.center),
                  TextButton(onPressed: _retry, child: const Text('Retry video')),
                ],
              )
            else if (!ready || controller!.value.isBuffering)
              const CircularProgressIndicator(color: Colors.white)
            else
              IconButton(
                onPressed: _togglePlayback,
                iconSize: 44,
                color: Colors.white,
                icon: Icon(controller.value.isPlaying
                    ? Icons.pause_circle_filled
                    : Icons.play_circle_fill),
              ),
            if (_error == null)
              Positioned(
                right: 8,
                bottom: 8,
                child: IconButton.filledTonal(
                  onPressed: _toggleMute,
                  tooltip: _muted ? 'Unmute video' : 'Mute video',
                  icon: Icon(_muted ? Icons.volume_off : Icons.volume_up),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
