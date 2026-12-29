import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/main_blogger_api.dart';

class StoriesStrip extends StatefulWidget {
  const StoriesStrip({
    super.key,
    required this.api,
    required this.accountUserId,
    this.privateProfile = false,
  });

  final MainBloggerApi api;
  final String accountUserId;
  final bool privateProfile;

  @override
  State<StoriesStrip> createState() => _StoriesStripState();
}

class _StoriesStripState extends State<StoriesStrip> {
  List<Map<String, dynamic>> _stories = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = await widget.api.getStories(limit: 80);
      final raw = response['stories'];
      final items = raw is List
          ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
              .where((item) => (item['id'] ?? '').toString().isNotEmpty &&
                  (item['expires_at'] ?? '').toString().isNotEmpty)
              .toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _stories = items);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, List<Map<String, dynamic>>> get _groups {
    final result = <String, List<Map<String, dynamic>>>{};
    for (final story in _stories) {
      final owner = (story['user_id'] ?? '').toString();
      if (owner.isEmpty) continue;
      result.putIfAbsent(owner, () => <Map<String, dynamic>>[]).add(story);
    }
    return result;
  }

  Future<void> _compose() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _StoryComposer(
        api: widget.api,
        privateProfile: widget.privateProfile,
      ),
    );
    if (created == true) await _load();
  }

  Future<void> _open(List<Map<String, dynamic>> stories) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _StoryViewer(
        api: widget.api,
        stories: stories,
        accountUserId: widget.accountUserId,
        onChanged: _load,
      ),
    ));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    final mine = groups[widget.accountUserId] ?? const <Map<String, dynamic>>[];
    final otherGroups = groups.entries.where((entry) => entry.key != widget.accountUserId).toList();
    return SizedBox(
      height: 116,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Expanded(child: Text('Stories', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            if (_loading) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            IconButton(
              tooltip: 'Refresh Stories',
              visualDensity: VisualDensity.compact,
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 19),
            ),
          ]),
          if (_error != null && _stories.isEmpty)
            Expanded(child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.cloud_off_outlined, size: 18),
                label: const Text('Stories unavailable · Retry'),
              ),
            ))
          else
            Expanded(
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _StoryAvatar(
                    title: 'Your Story',
                    imageUrl: mine.isNotEmpty ? (mine.first['avatar_url'] ?? '').toString() : '',
                    isOwn: true,
                    hasStory: mine.isNotEmpty,
                    onTap: mine.isEmpty ? _compose : () => _open(mine),
                    onAdd: _compose,
                  ),
                  for (final entry in otherGroups)
                    _StoryAvatar(
                      title: (entry.value.first['display_name'] ?? 'Member').toString(),
                      imageUrl: (entry.value.first['avatar_url'] ?? '').toString(),
                      hasStory: true,
                      onTap: () => _open(entry.value),
                    ),
                  if (otherGroups.isEmpty && mine.isEmpty && !_loading)
                    const Padding(
                      padding: EdgeInsets.only(left: 8, top: 18),
                      child: Text('Share a moment that disappears after 24 hours.'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StoryAvatar extends StatelessWidget {
  const _StoryAvatar({
    required this.title,
    required this.imageUrl,
    required this.hasStory,
    required this.onTap,
    this.isOwn = false,
    this.onAdd,
  });

  final String title;
  final String imageUrl;
  final bool hasStory;
  final bool isOwn;
  final VoidCallback onTap;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return SizedBox(
      width: 76,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: hasStory ? color.primary : color.outlineVariant,
                        width: hasStory ? 2.4 : 1,
                      ),
                    ),
                    child: CircleAvatar(
                      radius: 25,
                      backgroundColor: color.surfaceContainerHighest,
                      backgroundImage: imageUrl.startsWith('https://') ? NetworkImage(imageUrl) : null,
                      child: imageUrl.startsWith('https://')
                          ? null
                          : Icon(isOwn ? Icons.person_add_alt_1 : Icons.person_outline),
                    ),
                  ),
                  if (onAdd != null)
                    Positioned(
                      right: -1,
                      bottom: 0,
                      child: GestureDetector(
                      onTap: onAdd,
                      child: Container(
                        decoration: BoxDecoration(
                          color: color.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: color.surface, width: 2),
                        ),
                        child: const Icon(Icons.add, size: 16, color: Colors.white),
                      ),
                    ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoryComposer extends StatefulWidget {
  const _StoryComposer({required this.api, required this.privateProfile});
  final MainBloggerApi api;
  final bool privateProfile;

  @override
  State<_StoryComposer> createState() => _StoryComposerState();
}

class _StoryComposerState extends State<_StoryComposer> {
  final _body = TextEditingController();
  List<Map<String, dynamic>> _media = const [];
  String _audience = 'public';
  String _mediaId = '';
  bool _loadingMedia = true;
  bool _publishing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.privateProfile) _audience = 'followers';
    _loadMedia();
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _loadMedia() async {
    try {
      final response = await widget.api.getOwnedMedia();
      final raw = response['media'];
      final items = raw is List
          ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
              .where((item) {
                final mime = (item['mime_type'] ?? '').toString().toLowerCase();
                return (mime.startsWith('image/') || mime.startsWith('video/')) &&
                    (item['id'] ?? '').toString().startsWith('med_');
              }).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _media = items);
    } catch (_) {
      if (mounted) setState(() => _media = const []);
    } finally {
      if (mounted) setState(() => _loadingMedia = false);
    }
  }

  Future<void> _publish() async {
    if (_publishing) return;
    final text = _body.text.trim();
    if (text.isEmpty && _mediaId.isEmpty) {
      setState(() => _error = 'Write a moment or choose a verified photo/video.');
      return;
    }
    setState(() { _publishing = true; _error = null; });
    try {
      await widget.api.createStory(
        body: text,
        audience: widget.privateProfile ? 'followers' : _audience,
        mediaAssetId: _audience == 'followers' || widget.privateProfile ? null : _mediaId.isEmpty ? null : _mediaId,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canAttach = _audience == 'public' && !widget.privateProfile;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Create a Story', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          TextField(
            controller: _body,
            maxLength: 2000,
            maxLines: 4,
            minLines: 2,
            decoration: const InputDecoration(
              hintText: "What's happening right now?",
              border: OutlineInputBorder(),
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: widget.privateProfile ? 'followers' : _audience,
            decoration: const InputDecoration(labelText: 'Audience'),
            items: const [
              DropdownMenuItem(value: 'public', child: Text('Everyone')),
              DropdownMenuItem(value: 'followers', child: Text('Followers only')),
            ],
            onChanged: widget.privateProfile || _publishing ? null : (value) {
              if (value == null) return;
              setState(() { _audience = value; if (value == 'followers') _mediaId = ''; });
            },
          ),
          const SizedBox(height: 8),
          if (_loadingMedia)
            const LinearProgressIndicator()
          else
            DropdownButtonFormField<String>(
              initialValue: _mediaId.isEmpty ? null : _mediaId,
              decoration: InputDecoration(
                labelText: 'Optional Blogger photo/video',
                helperText: canAttach
                    ? 'Media remains on your own public Blogger blog.'
                    : 'Followers-only and private-profile Stories are text-only.',
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('No media')),
                for (final item in _media)
                  DropdownMenuItem(
                    value: item['id'].toString(),
                    child: Text('${(item['mime_type'] ?? '').toString().startsWith('video/') ? 'Video' : 'Photo'} · ${(item['filename'] ?? item['id']).toString()}'),
                  ),
              ],
              onChanged: !canAttach || _publishing ? null : (value) => setState(() => _mediaId = value ?? ''),
            ),
          if (_error != null) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _publishing ? null : _publish,
            icon: _publishing
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.send_rounded),
            label: Text(_publishing ? 'Publishing…' : 'Share for 24 hours'),
          ),
        ],
      ),
    );
  }
}

class _StoryViewer extends StatefulWidget {
  const _StoryViewer({
    required this.api,
    required this.stories,
    required this.accountUserId,
    required this.onChanged,
  });

  final MainBloggerApi api;
  final List<Map<String, dynamic>> stories;
  final String accountUserId;
  final Future<void> Function() onChanged;

  @override
  State<_StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<_StoryViewer> with WidgetsBindingObserver {
  late int _index;
  VideoPlayerController? _video;
  bool _busy = false;
  String? _error;
  final Set<String> _viewReceipts = <String>{};
  Timer? _expiryTicker;

  Map<String, dynamic> get _story => widget.stories[_index];
  String get _storyId => (_story['id'] ?? '').toString();
  bool get _isMine => (_story['user_id'] ?? '').toString() == widget.accountUserId;

  @override
  void initState() {
    super.initState();
    _index = 0;
    WidgetsBinding.instance.addObserver(this);
    _expiryTicker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    _activate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _expiryTicker?.cancel();
    _video?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final video = _video;
    if (video == null || !video.value.isInitialized) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(video.play());
    } else {
      unawaited(video.pause());
    }
  }

  Future<void> _activate() async {
    final story = _story;
    final id = (story['id'] ?? '').toString();
    final alreadyViewed = story['viewed'] == true || (story['viewed'] as num?)?.toInt() == 1;
    if (!_isMine && id.isNotEmpty && _viewReceipts.add(id) && !alreadyViewed) {
      try {
        await widget.api.recordStoryView(id);
        story['viewed'] = 1;
        story['viewer_count'] = ((story['viewer_count'] as num?)?.toInt() ?? 0) + 1;
      } catch (_) {
        // A receipt failure must not prevent a visible Story from being read.
      }
    }
    await _prepareMedia();
    if (mounted) setState(() {});
  }

  Future<void> _prepareMedia() async {
    await _video?.dispose();
    _video = null;
    final mime = (_story['mime_type'] ?? '').toString().toLowerCase();
    final mediaPath = (_story['media_url'] ?? '').toString();
    if (!mime.startsWith('video/') || mediaPath.isEmpty) return;
    final uri = widget.api.baseUri.resolve(mediaPath);
    if (uri.scheme != 'https' || uri.host != widget.api.baseUri.host) return;
    final controller = VideoPlayerController.networkUrl(uri);
    _video = controller;
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();
    } catch (_) {
      await controller.dispose();
      if (identical(_video, controller)) _video = null;
    }
  }

  Future<void> _move(int offset) async {
    final next = _index + offset;
    if (next < 0 || next >= widget.stories.length) return;
    setState(() { _index = next; _error = null; });
    await _activate();
  }

  Future<void> _react(String reaction) async {
    if (_busy || _isMine) return;
    setState(() { _busy = true; _error = null; });
    try {
      await widget.api.reactToStory(storyId: _storyId, reaction: reaction);
      final previous = (_story['my_reaction'] ?? '').toString();
      _story['my_reaction'] = reaction;
      if (previous.isEmpty) {
        _story['reaction_count'] = ((_story['reaction_count'] as num?)?.toInt() ?? 0) + 1;
      }
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Story?'),
        content: const Text('This removes the Story from Blueski. Your original Blogger media is not deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteStory(_storyId);
      widget.stories.removeAt(_index);
      await widget.onChanged();
      if (!mounted) return;
      if (widget.stories.isEmpty) {
        Navigator.of(context).pop();
      } else {
        setState(() => _index = _index.clamp(0, widget.stories.length - 1));
        await _activate();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _remaining() {
    final expiry = DateTime.tryParse((_story['expires_at'] ?? '').toString());
    if (expiry == null) return '24-hour Story';
    final minutes = expiry.difference(DateTime.now()).inMinutes;
    if (minutes <= 0) return 'Expiring';
    if (minutes >= 60) return '${minutes ~/ 60}h left';
    return '${minutes < 1 ? 1 : minutes}m left';
  }

  Widget _media() {
    final path = (_story['media_url'] ?? '').toString();
    final mime = (_story['mime_type'] ?? '').toString().toLowerCase();
    if (path.isEmpty) return const SizedBox.shrink();
    final uri = widget.api.baseUri.resolve(path);
    if (uri.scheme != 'https' || uri.host != widget.api.baseUri.host) return const SizedBox.shrink();
    if (mime.startsWith('video/')) {
      final video = _video;
      if (video == null || !video.value.isInitialized) {
        return const Center(child: CircularProgressIndicator(color: Colors.white));
      }
      return AspectRatio(aspectRatio: video.value.aspectRatio, child: VideoPlayer(video));
    }
    return Image.network(
      uri.toString(),
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white, size: 42)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = (_story['display_name'] ?? 'Member').toString();
    final body = (_story['body'] ?? '').toString();
    final avatar = (_story['avatar_url'] ?? '').toString();
    final reaction = (_story['my_reaction'] ?? '').toString();
    final viewerCount = (_story['viewer_count'] as num?)?.toInt() ?? 0;
    final reactionCount = (_story['reaction_count'] as num?)?.toInt() ?? 0;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 17,
              backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null,
              child: avatar.startsWith('https://') ? null : const Icon(Icons.person_outline, size: 18),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                  Text(_remaining(), style: const TextStyle(fontSize: 11, color: Colors.white70)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (_isMine)
            IconButton(
              tooltip: 'Delete Story',
              onPressed: _busy ? null : _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            LinearProgressIndicator(
              value: (_index + 1) / widget.stories.length,
              backgroundColor: Colors.white24,
              color: Colors.white,
            ),
            Expanded(
              child: GestureDetector(
                onTapUp: (details) {
                  final width = MediaQuery.sizeOf(context).width;
                  unawaited(_move(details.localPosition.dx < width / 2 ? -1 : 1));
                },
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(child: _media()),
                    if (body.isNotEmpty)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(20, 40, 20, 22),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black87],
                            ),
                          ),
                          child: Text(
                            body,
                            style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 8,
                      child: IconButton(
                        onPressed: _index == 0 ? null : () => unawaited(_move(-1)),
                        icon: const Icon(Icons.chevron_left, color: Colors.white, size: 34),
                      ),
                    ),
                    Positioned(
                      right: 8,
                      child: IconButton(
                        onPressed: _index >= widget.stories.length - 1 ? null : () => unawaited(_move(1)),
                        icon: const Icon(Icons.chevron_right, color: Colors.white, size: 34),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
              child: Row(
                children: [
                  Text('$viewerCount views', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(width: 10),
                  Text('$reactionCount reactions', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  const Spacer(),
                  if (!_isMine)
                    for (final item in const [
                      ('heart', '❤️'),
                      ('clap', '👏'),
                      ('laugh', '😂'),
                      ('fire', '🔥'),
                    ])
                      IconButton(
                        tooltip: item.$1,
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy ? null : () => _react(item.$1),
                        icon: Text(
                          item.$2,
                          style: TextStyle(fontSize: 22, color: reaction == item.$1 ? Colors.amber : null),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
