import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

class OfflineMediaPlayerScreen extends StatefulWidget {
  const OfflineMediaPlayerScreen({super.key, required this.filePath, required this.title});
  final String filePath;
  final String title;

  @override
  State<OfflineMediaPlayerScreen> createState() => _OfflineMediaPlayerScreenState();
}

class _OfflineMediaPlayerScreenState extends State<OfflineMediaPlayerScreen> {
  late final VideoPlayerController _controller;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.filePath));
    _controller.initialize().then((_) {
      if (mounted) setState(() {});
    }).catchError((Object error) {
      if (mounted) setState(() => _error = error);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
    body: Center(
      child: _error != null
        ? const Text('This saved video cannot be played on this device.')
        : !_controller.value.isInitialized
          ? const CircularProgressIndicator()
          : AspectRatio(
              aspectRatio: _controller.value.aspectRatio,
              child: Stack(alignment: Alignment.center, children: [
                VideoPlayer(_controller),
                IconButton.filledTonal(
                  iconSize: 56,
                  onPressed: () => setState(() {
                    _controller.value.isPlaying ? _controller.pause() : _controller.play();
                  }),
                  icon: Icon(_controller.value.isPlaying ? Icons.pause_circle : Icons.play_circle),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: VideoProgressIndicator(_controller, allowScrubbing: true),
                ),
              ]),
            ),
    ),
  );
}
