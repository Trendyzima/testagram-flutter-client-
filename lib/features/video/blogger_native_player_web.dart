import 'package:web/web.dart' as web;
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

class BloggerNativePlayer extends StatefulWidget {
  const BloggerNativePlayer({super.key, required this.url});
  final Uri url;

  @override
  State<BloggerNativePlayer> createState() => _BloggerNativePlayerState();
}

class _BloggerNativePlayerState extends State<BloggerNativePlayer> {
  late final String _viewType;

  @override
  void initState() {
    super.initState();
    _viewType = 'testagram-blogger-native-player-${identityHashCode(this)}';
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final frame = web.HTMLIFrameElement()
        ..src = widget.url.toString()
        ..allow = 'autoplay; encrypted-media; fullscreen; picture-in-picture'
        ..style.border = '0'
        ..style.width = '100%'
        ..style.height = '100%';
      frame.setAttribute('allowfullscreen', 'true');
      frame.setAttribute('loading', 'eager');
      frame.setAttribute('referrerpolicy', 'no-referrer');
      return frame;
    });
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _viewType);
}
