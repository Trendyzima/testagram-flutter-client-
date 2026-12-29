import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/backend_api.dart';

class StoriesStrip extends StatefulWidget {
  const StoriesStrip({super.key, required this.api});
  final BackendApi api;

  @override
  State<StoriesStrip> createState() => _StoriesStripState();
}

class _StoriesStripState extends State<StoriesStrip> {
  List<Map<String, dynamic>> _stories = [];
  String _accountId = '';
  bool _loading = true;
  bool _busy = false;
  String? _error;

  Map<String, dynamic> _payload(Map<String, dynamic> value) {
    final data = value['data'];
    return data is Map ? Map<String, dynamic>.from(data) : value;
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final profile = _payload(await widget.api.getMyProfile());
      final response = _payload(await widget.api.getSocialStories(limit: 80));
      final rows = response['stories'];
      if (!mounted) return;
      setState(() {
        _accountId = (profile['id'] ?? '').toString();
        _stories = rows is List
            ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
            : <Map<String, dynamic>>[];
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() { _loading = false; _error = error.toString(); });
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _create() async {
    final controller = TextEditingController();
    var audience = 'public';
    var mediaAssetId = '';
    var mediaAssets = <Map<String, dynamic>>[];
    try {
      final response = _payload(await widget.api.getOwnedBloggerMedia());
      final rows = response['media'];
      if (rows is List) {
        mediaAssets = rows
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((asset) {
          final id = (asset['id'] ?? '').toString();
          final mime = (asset['mime_type'] ?? '').toString();
          return id.startsWith('med_') &&
              id.length >= 16 &&
              id.length <= 84 &&
              (mime.startsWith('image/') || mime.startsWith('video/'));
        }).toList();
      }
    } catch (_) {
      mediaAssets = [];
    }

    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Share a Story'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                maxLength: 2000,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: 'A moment worth sharing…',
                  border: OutlineInputBorder(),
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: audience,
                decoration: const InputDecoration(labelText: 'Audience'),
                items: const [
                  DropdownMenuItem(value: 'public', child: Text('Public')),
                  DropdownMenuItem(value: 'followers', child: Text('Followers')),
                ],
                onChanged: (value) => setDialogState(() {
                  audience = value ?? 'public';
                  if (audience == 'followers') mediaAssetId = '';
                }),
              ),
              DropdownButtonFormField<String>(
                initialValue: mediaAssetId,
                decoration: const InputDecoration(labelText: 'Blogger media (optional)'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Text only')),
                  for (final asset in mediaAssets)
                    DropdownMenuItem(
                      value: (asset['id'] ?? '').toString(),
                      child: Text(
                        ((asset['mime_type'] ?? '').toString().startsWith('video/') ? 'Video' : 'Photo') +
                            ' · ' +
                            (asset['filename'] ?? asset['id'] ?? 'Media').toString(),
                      ),
                    ),
                ],
                onChanged: audience == 'followers'
                    ? null
                    : (value) => setDialogState(() => mediaAssetId = value ?? ''),
              ),
              if (audience == 'followers')
                const Text(
                  'Followers-only Stories are text-only because Blogger media is publicly reachable.',
                  style: TextStyle(fontSize: 12),
                ),
              const SizedBox(height: 8),
              const Text(
                'Stories expire automatically after 24 hours.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isNotEmpty || mediaAssetId.isNotEmpty) {
                  Navigator.pop(dialogContext, {
                    'body': text,
                    'audience': audience,
                    'mediaAssetId': mediaAssetId,
                  });
                }
              },
              child: const Text('Share'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.createSocialStory(
        body: result['body'] ?? '',
        audience: result['audience'] ?? 'public',
        mediaAssetId: (result['mediaAssetId'] ?? '').isEmpty
            ? null
            : result['mediaAssetId'],
      );
      if (mounted) _message('Your Story is live for 24 hours.');
      await _load();
    } catch (error) {
      if (mounted) _message(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Uri? _mediaUri(Map<String, dynamic> story) {
    final raw = (story['media_url'] ?? '').toString().trim();
    if (raw.isEmpty) return null;
    final uri = widget.api.baseUri.resolve(raw);
    return uri.scheme == 'https' ? uri : null;
  }

  Future<void> _open(Map<String, dynamic> summary) async {
    final id = (summary['id'] ?? '').toString();
    if (id.isEmpty) return;
    try {
      final detail = _payload(await widget.api.getSocialStory(id));
      if (detail['story'] is! Map) throw const BackendApiException('This Story is no longer available.');
      final story = Map<String, dynamic>.from(detail['story'] as Map);
      final owner = (story['user_id'] ?? '') == _accountId;
      if (!owner) await widget.api.recordSocialStoryView(id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            final media = _mediaUri(story);
            final mime = (story['mime_type'] ?? '').toString();
            final activeReaction = (story['my_reaction'] ?? '').toString();
            final viewerCount = story['viewer_count'] ?? 0;
            return AlertDialog(
              title: Text((story['display_name'] ?? 'Story').toString()),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (media != null && mime.startsWith('image/'))
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.network(media.toString(),
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Text('Story media could not be loaded.')),
                        ),
                      if (media != null && mime.startsWith('video/'))
                        _StoryVideoPlayer(uri: media),
                      if ((story['body'] ?? '').toString().trim().isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SelectableText((story['body'] ?? '').toString()),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                if (owner) ...[
                  TextButton(
                    onPressed: _busy ? null : () async {
                      await _archive(story);
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                    },
                    child: const Text('Archive'),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(dialogContext);
                      await _viewers(story);
                    },
                    child: Text('Viewers ($viewerCount)'),
                  ),
                ] else
                  for (final entry in const [('heart', '❤️'), ('clap', '👏'), ('laugh', '😂'), ('fire', '🔥')])
                    IconButton(
                      tooltip: entry.$1,
                      onPressed: _busy ? null : () async {
                        setState(() => _busy = true);
                        try {
                          if (activeReaction == entry.$1) {
                            await widget.api.removeSocialStoryReaction(id);
                            story['my_reaction'] = null;
                          } else {
                            await widget.api.reactToSocialStory(id, reaction: entry.$1);
                            story['my_reaction'] = entry.$1;
                          }
                          if (dialogContext.mounted) setDialogState(() {});
                        } catch (error) {
                          if (mounted) _message(error.toString());
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                      icon: Text(entry.$2, style: TextStyle(
                        fontSize: 21,
                        color: activeReaction == entry.$1 ? Theme.of(context).colorScheme.primary : null,
                      )),
                    ),
                if (owner)
                  TextButton(
                    onPressed: _busy ? null : () async {
                      final confirmed = await showDialog<bool>(
                        context: dialogContext,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Delete Story?'),
                          content: const Text('This Story will be removed for everyone.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                          ],
                        ),
                      );
                      if (confirmed != true) return;
                      try {
                        await widget.api.deleteSocialStory(id);
                        if (!dialogContext.mounted) return;
                        Navigator.pop(dialogContext);
                        await _load();
                      } catch (error) {
                        if (mounted) _message(error.toString());
                      }
                    },
                    child: const Text('Delete'),
                  ),
                TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
              ],
            );
          },
        ),
      );
    } catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _archive(Map<String, dynamic> story) async {
    final id = (story['id'] ?? '').toString();
    if (id.isEmpty) return;
    try {
      await widget.api.archiveSocialStory(id);
      if (mounted) _message('Story saved to your private archive.');
    } catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _showArchive() async {
    final archived = <Map<String, dynamic>>[];
    String? cursor;
    var hasMore = true;
    var loading = false;
    var initialRequested = false;
    String? error;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Future<void> loadMore() async {
            if (loading || !hasMore) return;
            setSheetState(() { loading = true; error = null; });
            try {
              final response = _payload(await widget.api.getSocialStoryArchive(limit: 50, cursor: cursor));
              final rows = response['stories'];
              if (rows is List) {
                archived.addAll(rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)));
              }
              final next = (response['next_cursor'] ?? '').toString();
              cursor = next.isEmpty ? null : next;
              hasMore = response['has_more'] == true && cursor != null;
            } catch (cause) {
              error = cause.toString();
            } finally {
              if (sheetContext.mounted) setSheetState(() => loading = false);
            }
          }

          if (!initialRequested) {
            initialRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) => loadMore());
          }

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * .72,
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Your Story archive', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text('Only you can see saved Stories after their 24-hour feed expiry.'),
                  ),
                  if (error != null) Padding(padding: const EdgeInsets.all(12), child: Text(error!)),
                  Expanded(
                    child: archived.isEmpty && !loading && error == null
                        ? const Center(child: Text('Your archive is empty.'))
                        : ListView(
                            children: archived.map((story) => ListTile(
                              title: Text((story['body'] ?? 'Photo or video Story').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text((story['archived_at'] ?? story['created_at'] ?? '').toString()),
                              trailing: IconButton(
                                tooltip: 'Remove from archive',
                                icon: const Icon(Icons.archive_outlined),
                                onPressed: () async {
                                  try {
                                    await widget.api.unarchiveSocialStory((story['id'] ?? '').toString());
                                    archived.removeWhere((item) => item['id'] == story['id']);
                                    if (sheetContext.mounted) setSheetState(() {});
                                  } catch (cause) {
                                    if (sheetContext.mounted) setSheetState(() => error = cause.toString());
                                  }
                                },
                              ),
                            )).toList(),
                          ),
                  ),
                  if (loading) const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()),
                  if (hasMore && !loading)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: OutlinedButton(onPressed: loadMore, child: const Text('Load more')),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _viewers(Map<String, dynamic> story) async {
    final id = (story['id'] ?? '').toString();
    if (id.isEmpty) return;
    final viewers = <Map<String, dynamic>>[];
    String? cursor;
    var hasMore = true;
    var loading = false;
    var initialRequested = false;
    String? error;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Future<void> loadMore() async {
            if (loading || !hasMore) return;
            if (!sheetContext.mounted) return;
            setSheetState(() { loading = true; error = null; });
            try {
              final response = _payload(await widget.api.getSocialStoryViewers(
                storyId: id,
                limit: 50,
                cursor: cursor,
              ));
              final rows = response['viewers'];
              final page = rows is List
                  ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
                  : <Map<String, dynamic>>[];
              viewers.addAll(page);
              final next = (response['next_cursor'] ?? '').toString();
              cursor = next.isEmpty ? null : next;
              hasMore = response['has_more'] == true && cursor != null;
            } catch (cause) {
              error = cause.toString();
            } finally {
              if (sheetContext.mounted) setSheetState(() => loading = false);
            }
          }

          if (!initialRequested) {
            initialRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) => loadMore());
          }

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * .72,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('Story viewers', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                        ),
                        Text(viewers.length.toString()),
                      ],
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(error!),
                    ),
                  Expanded(
                    child: viewers.isEmpty && !loading && error == null
                        ? const Center(child: Text('No viewers yet.'))
                        : ListView(
                            children: viewers.map((viewer) => ListTile(
                              leading: CircleAvatar(
                                child: Text(((viewer['display_name'] ?? 'M').toString()).substring(0, 1).toUpperCase()),
                              ),
                              title: Text((viewer['display_name'] ?? 'Member').toString()),
                              subtitle: Text((viewer['handle'] ?? '').toString()),
                              trailing: Text((viewer['viewed_at'] ?? '').toString(), style: const TextStyle(fontSize: 10)),
                            )).toList(),
                          ),
                  ),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(),
                    ),
                  if (hasMore && !loading)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: OutlinedButton(
                        onPressed: loadMore,
                        child: const Text('Load more viewers'),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 112,
      child: _loading
          ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
          : _error != null
              ? ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: const Text('Stories unavailable'),
                  subtitle: Text(_error!, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
                )
              : ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  children: [
                    _StoryBubble(label: 'Your story', isOwn: true, onTap: _busy ? null : _create),
                    for (final story in _stories)
                      _StoryBubble(
                        label: (story['display_name'] ?? 'Member').toString(),
                        imageUrl: (story['avatar_url'] ?? '').toString(),
                        onTap: _busy ? null : () => _open(story),
                      ),
                    TextButton.icon(
                      onPressed: _busy ? null : _showArchive,
                      icon: const Icon(Icons.archive_outlined),
                      label: const Text('Archive'),
                    ),
                  ],
                ),
    );
  }
}

class _StoryBubble extends StatelessWidget {
  const _StoryBubble({required this.label, required this.onTap, this.imageUrl = '', this.isOwn = false});
  final String label;
  final String imageUrl;
  final bool isOwn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 76,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          children: [
            Stack(
              alignment: Alignment.bottomRight,
              children: [
                Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.primary, width: isOwn ? 1 : 2.5),
                  ),
                  child: CircleAvatar(
                    radius: 27,
                    backgroundImage: imageUrl.isEmpty ? null : NetworkImage(imageUrl),
                    child: imageUrl.isEmpty ? Text(label.isEmpty ? 'M' : label.substring(0, 1).toUpperCase()) : null,
                  ),
                ),
                if (isOwn)
                  CircleAvatar(
                    radius: 10,
                    backgroundColor: colors.primary,
                    child: Icon(Icons.add, size: 15, color: colors.onPrimary),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _StoryVideoPlayer extends StatefulWidget {
  const _StoryVideoPlayer({required this.uri});
  final Uri uri;

  @override
  State<_StoryVideoPlayer> createState() => _StoryVideoPlayerState();
}

class _StoryVideoPlayerState extends State<_StoryVideoPlayer> {
  late final VideoPlayerController _controller;
  Future<void>? _initialization;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(widget.uri);
    _initialization = _controller.initialize().then((_) {
      _controller.setLooping(true);
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
        future: _initialization,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Text('This video Story could not be played on this device.'),
            );
          }
          if (snapshot.connectionState != ConnectionState.done || !_controller.value.isInitialized) {
            return const SizedBox(
              height: 180,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return Column(
            children: [
              AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
              IconButton(
                tooltip: _controller.value.isPlaying ? 'Pause Story' : 'Play Story',
                onPressed: () {
                  setState(() {
                    if (_controller.value.isPlaying) {
                      _controller.pause();
                    } else {
                      _controller.play();
                    }
                  });
                },
                icon: Icon(_controller.value.isPlaying ? Icons.pause_circle : Icons.play_circle),
              ),
            ],
          );
        },
      );
}
).hasMatch(id) &&
              (mime.startsWith('image/') || mime.startsWith('video/'));
        }).toList();
      }
    } catch (_) {
      mediaAssets = [];
    }
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Share a Story'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                maxLength: 2000,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: 'A moment worth sharing…',
                  border: OutlineInputBorder(),
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: audience,
                decoration: const InputDecoration(labelText: 'Audience'),
                items: const [
                  DropdownMenuItem(value: 'public', child: Text('Public')),
                  DropdownMenuItem(value: 'followers', child: Text('Followers')),
                ],
                onChanged: (value) => setDialogState(() => audience = value ?? 'public'),
              ),
              const SizedBox(height: 8),
              const Text('Stories expire automatically after 24 hours. Followers-only Stories are text-only.',
                  style: TextStyle(fontSize: 12)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isNotEmpty) {
                  Navigator.pop(dialogContext, {'body': text, 'audience': audience});
                }
              },
              child: const Text('Share'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.createSocialStory(
        body: result['body'] ?? '',
        audience: result['audience'] ?? 'public',
      );
      if (mounted) _message('Your Story is live for 24 hours.');
      await _load();
    } catch (error) {
      if (mounted) _message(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Uri? _mediaUri(Map<String, dynamic> story) {
    final raw = (story['media_url'] ?? '').toString().trim();
    if (raw.isEmpty) return null;
    final uri = widget.api.baseUri.resolve(raw);
    return uri.scheme == 'https' ? uri : null;
  }

  Future<void> _open(Map<String, dynamic> summary) async {
    final id = (summary['id'] ?? '').toString();
    if (id.isEmpty) return;
    try {
      final detail = _payload(await widget.api.getSocialStory(id));
      if (detail['story'] is! Map) throw const BackendApiException('This Story is no longer available.');
      final story = Map<String, dynamic>.from(detail['story'] as Map);
      final owner = (story['user_id'] ?? '') == _accountId;
      if (!owner) await widget.api.recordSocialStoryView(id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            final media = _mediaUri(story);
            final mime = (story['mime_type'] ?? '').toString();
            final activeReaction = (story['my_reaction'] ?? '').toString();
            final viewerCount = story['viewer_count'] ?? 0;
            return AlertDialog(
              title: Text((story['display_name'] ?? 'Story').toString()),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (media != null && mime.startsWith('image/'))
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.network(media.toString(),
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Text('Story media could not be loaded.')),
                        ),
                      if (media != null && mime.startsWith('video/'))
                        _StoryVideoPlayer(uri: media),
                      if ((story['body'] ?? '').toString().trim().isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SelectableText((story['body'] ?? '').toString()),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                if (owner) ...[
                  TextButton(
                    onPressed: _busy ? null : () async {
                      await _archive(story);
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                    },
                    child: const Text('Archive'),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(dialogContext);
                      await _viewers(story);
                    },
                    child: Text('Viewers ($viewerCount)'),
                  ),
                ] else
                  for (final entry in const [('heart', '❤️'), ('clap', '👏'), ('laugh', '😂'), ('fire', '🔥')])
                    IconButton(
                      tooltip: entry.$1,
                      onPressed: _busy ? null : () async {
                        setState(() => _busy = true);
                        try {
                          if (activeReaction == entry.$1) {
                            await widget.api.removeSocialStoryReaction(id);
                            story['my_reaction'] = null;
                          } else {
                            await widget.api.reactToSocialStory(id, reaction: entry.$1);
                            story['my_reaction'] = entry.$1;
                          }
                          if (dialogContext.mounted) setDialogState(() {});
                        } catch (error) {
                          if (mounted) _message(error.toString());
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                      icon: Text(entry.$2, style: TextStyle(
                        fontSize: 21,
                        color: activeReaction == entry.$1 ? Theme.of(context).colorScheme.primary : null,
                      )),
                    ),
                if (owner)
                  TextButton(
                    onPressed: _busy ? null : () async {
                      final confirmed = await showDialog<bool>(
                        context: dialogContext,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Delete Story?'),
                          content: const Text('This Story will be removed for everyone.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                          ],
                        ),
                      );
                      if (confirmed != true) return;
                      try {
                        await widget.api.deleteSocialStory(id);
                        if (!dialogContext.mounted) return;
                        Navigator.pop(dialogContext);
                        await _load();
                      } catch (error) {
                        if (mounted) _message(error.toString());
                      }
                    },
                    child: const Text('Delete'),
                  ),
                TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
              ],
            );
          },
        ),
      );
    } catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _archive(Map<String, dynamic> story) async {
    final id = (story['id'] ?? '').toString();
    if (id.isEmpty) return;
    try {
      await widget.api.archiveSocialStory(id);
      if (mounted) _message('Story saved to your private archive.');
    } catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _showArchive() async {
    final archived = <Map<String, dynamic>>[];
    String? cursor;
    var hasMore = true;
    var loading = false;
    var initialRequested = false;
    String? error;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Future<void> loadMore() async {
            if (loading || !hasMore) return;
            setSheetState(() { loading = true; error = null; });
            try {
              final response = _payload(await widget.api.getSocialStoryArchive(limit: 50, cursor: cursor));
              final rows = response['stories'];
              if (rows is List) {
                archived.addAll(rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)));
              }
              final next = (response['next_cursor'] ?? '').toString();
              cursor = next.isEmpty ? null : next;
              hasMore = response['has_more'] == true && cursor != null;
            } catch (cause) {
              error = cause.toString();
            } finally {
              if (sheetContext.mounted) setSheetState(() => loading = false);
            }
          }

          if (!initialRequested) {
            initialRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) => loadMore());
          }

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * .72,
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Your Story archive', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text('Only you can see saved Stories after their 24-hour feed expiry.'),
                  ),
                  if (error != null) Padding(padding: const EdgeInsets.all(12), child: Text(error!)),
                  Expanded(
                    child: archived.isEmpty && !loading && error == null
                        ? const Center(child: Text('Your archive is empty.'))
                        : ListView(
                            children: archived.map((story) => ListTile(
                              title: Text((story['body'] ?? 'Photo or video Story').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text((story['archived_at'] ?? story['created_at'] ?? '').toString()),
                              trailing: IconButton(
                                tooltip: 'Remove from archive',
                                icon: const Icon(Icons.archive_outlined),
                                onPressed: () async {
                                  try {
                                    await widget.api.unarchiveSocialStory((story['id'] ?? '').toString());
                                    archived.removeWhere((item) => item['id'] == story['id']);
                                    if (sheetContext.mounted) setSheetState(() {});
                                  } catch (cause) {
                                    if (sheetContext.mounted) setSheetState(() => error = cause.toString());
                                  }
                                },
                              ),
                            )).toList(),
                          ),
                  ),
                  if (loading) const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()),
                  if (hasMore && !loading)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: OutlinedButton(onPressed: loadMore, child: const Text('Load more')),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _viewers(Map<String, dynamic> story) async {
    final id = (story['id'] ?? '').toString();
    if (id.isEmpty) return;
    final viewers = <Map<String, dynamic>>[];
    String? cursor;
    var hasMore = true;
    var loading = false;
    var initialRequested = false;
    String? error;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Future<void> loadMore() async {
            if (loading || !hasMore) return;
            if (!sheetContext.mounted) return;
            setSheetState(() { loading = true; error = null; });
            try {
              final response = _payload(await widget.api.getSocialStoryViewers(
                storyId: id,
                limit: 50,
                cursor: cursor,
              ));
              final rows = response['viewers'];
              final page = rows is List
                  ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
                  : <Map<String, dynamic>>[];
              viewers.addAll(page);
              final next = (response['next_cursor'] ?? '').toString();
              cursor = next.isEmpty ? null : next;
              hasMore = response['has_more'] == true && cursor != null;
            } catch (cause) {
              error = cause.toString();
            } finally {
              if (sheetContext.mounted) setSheetState(() => loading = false);
            }
          }

          if (!initialRequested) {
            initialRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) => loadMore());
          }

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * .72,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('Story viewers', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                        ),
                        Text(viewers.length.toString()),
                      ],
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(error!),
                    ),
                  Expanded(
                    child: viewers.isEmpty && !loading && error == null
                        ? const Center(child: Text('No viewers yet.'))
                        : ListView(
                            children: viewers.map((viewer) => ListTile(
                              leading: CircleAvatar(
                                child: Text(((viewer['display_name'] ?? 'M').toString()).substring(0, 1).toUpperCase()),
                              ),
                              title: Text((viewer['display_name'] ?? 'Member').toString()),
                              subtitle: Text((viewer['handle'] ?? '').toString()),
                              trailing: Text((viewer['viewed_at'] ?? '').toString(), style: const TextStyle(fontSize: 10)),
                            )).toList(),
                          ),
                  ),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(),
                    ),
                  if (hasMore && !loading)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: OutlinedButton(
                        onPressed: loadMore,
                        child: const Text('Load more viewers'),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 112,
      child: _loading
          ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
          : _error != null
              ? ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: const Text('Stories unavailable'),
                  subtitle: Text(_error!, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
                )
              : ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  children: [
                    _StoryBubble(label: 'Your story', isOwn: true, onTap: _busy ? null : _create),
                    for (final story in _stories)
                      _StoryBubble(
                        label: (story['display_name'] ?? 'Member').toString(),
                        imageUrl: (story['avatar_url'] ?? '').toString(),
                        onTap: _busy ? null : () => _open(story),
                      ),
                    TextButton.icon(
                      onPressed: _busy ? null : _showArchive,
                      icon: const Icon(Icons.archive_outlined),
                      label: const Text('Archive'),
                    ),
                  ],
                ),
    );
  }
}

class _StoryBubble extends StatelessWidget {
  const _StoryBubble({required this.label, required this.onTap, this.imageUrl = '', this.isOwn = false});
  final String label;
  final String imageUrl;
  final bool isOwn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 76,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          children: [
            Stack(
              alignment: Alignment.bottomRight,
              children: [
                Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.primary, width: isOwn ? 1 : 2.5),
                  ),
                  child: CircleAvatar(
                    radius: 27,
                    backgroundImage: imageUrl.isEmpty ? null : NetworkImage(imageUrl),
                    child: imageUrl.isEmpty ? Text(label.isEmpty ? 'M' : label.substring(0, 1).toUpperCase()) : null,
                  ),
                ),
                if (isOwn)
                  CircleAvatar(
                    radius: 10,
                    backgroundColor: colors.primary,
                    child: Icon(Icons.add, size: 15, color: colors.onPrimary),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _StoryVideoPlayer extends StatefulWidget {
  const _StoryVideoPlayer({required this.uri});
  final Uri uri;

  @override
  State<_StoryVideoPlayer> createState() => _StoryVideoPlayerState();
}

class _StoryVideoPlayerState extends State<_StoryVideoPlayer> {
  late final VideoPlayerController _controller;
  Future<void>? _initialization;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(widget.uri);
    _initialization = _controller.initialize().then((_) {
      _controller.setLooping(true);
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
        future: _initialization,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Text('This video Story could not be played on this device.'),
            );
          }
          if (snapshot.connectionState != ConnectionState.done || !_controller.value.isInitialized) {
            return const SizedBox(
              height: 180,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return Column(
            children: [
              AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
              IconButton(
                tooltip: _controller.value.isPlaying ? 'Pause Story' : 'Play Story',
                onPressed: () {
                  setState(() {
                    if (_controller.value.isPlaying) {
                      _controller.pause();
                    } else {
                      _controller.play();
                    }
                  });
                },
                icon: Icon(_controller.value.isPlaying ? Icons.pause_circle : Icons.play_circle),
              ),
            ],
          );
        },
      );
}
