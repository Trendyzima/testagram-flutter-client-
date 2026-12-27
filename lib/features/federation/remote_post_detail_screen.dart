import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import '../feed/feed_media_url.dart';

/// Detail and native social-action surface for a remote object returned by the
/// Backend-authorized unified feed. Remote objects never enter local UUID APIs.
class RemotePostDetailScreen extends StatefulWidget {
  const RemotePostDetailScreen({
    super.key,
    required this.api,
    required this.post,
  });

  final BackendApi api;
  final Map<String, dynamic> post;

  @override
  State<RemotePostDetailScreen> createState() => _RemotePostDetailScreenState();
}

class _RemotePostDetailScreenState extends State<RemotePostDetailScreen> {
  late final TextEditingController _replyController;
  bool _liked = false;
  bool _boosted = false;
  bool _following = false;
  bool _followPending = false;
  bool _busyLike = false;
  bool _busyBoost = false;
  bool _busyFollow = false;
  bool _busyReply = false;
  int _likes = 0;
  int _boosts = 0;
  String? _actionError;
  String? _actionMessage;

  Map<String, dynamic> get _author {
    final value = widget.post['author'];
    return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
  }

  Map<String, dynamic> get _sourceIdentity {
    final value = _author['source_identity'];
    return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
  }

  String get _origin => (widget.post['origin'] ?? '').toString().toLowerCase();

  bool get _isActivityPub => _origin == 'activitypub';

  String get _objectId => (widget.post['object_id'] ??
          widget.post['canonical_uri'] ??
          '')
      .toString()
      .trim();

  String get _actorUrl => (widget.post['actor_url'] ??
          _author['actor_url'] ??
          _sourceIdentity['actor_url'] ??
          '')
      .toString()
      .trim();

  bool get _canInteract => _isActivityPub && _objectId.isNotEmpty;
  bool get _canFollow => _isActivityPub && _actorUrl.isNotEmpty;

  String get _sourceLabel => switch (_origin) {
        'activitypub' => 'Fediverse · ActivityPub',
        'atproto' || 'bluesky' => 'Bluesky · AT Protocol',
        _ => 'Federated network',
      };

  static int _count(dynamic value) {
    if (value is int) return value < 0 ? 0 : value;
    return int.tryParse(value?.toString() ?? '')?.clamp(0, 1 << 30).toInt() ?? 0;
  }

  @override
  void initState() {
    super.initState();
    _replyController = TextEditingController();
    _liked = widget.post['liked'] == true || widget.post['is_liked'] == true;
    _boosted = widget.post['boosted'] == true || widget.post['is_reposted'] == true;
    _following = widget.post['following'] == true || widget.post['is_following'] == true;
    _followPending = widget.post['follow_pending'] == true;
    _likes = _count(widget.post['likes'] ?? widget.post['likes_count']);
    _boosts = _count(widget.post['reposts'] ??
        widget.post['reposts_count'] ??
        widget.post['boosts_count']);
  }

  @override
  void dispose() {
    _replyController.dispose();
    super.dispose();
  }

  Future<void> _toggleInteraction(String type) async {
    final isLike = type == 'Like';
    final active = isLike ? !_liked : !_boosted;
    setState(() {
      if (isLike) {
        _busyLike = true;
      } else {
        _busyBoost = true;
      }
      _actionError = null;
      _actionMessage = null;
    });
    try {
      final result = await widget.api.setRemoteFederatedInteraction(
        objectId: _objectId,
        type: type,
        active: active,
      );
      if (!mounted) return;
      final confirmed = result['active'] is bool ? result['active'] as bool : active;
      setState(() {
        if (isLike) {
          _liked = confirmed;
          _likes = (_likes + (confirmed ? 1 : -1)).clamp(0, 1 << 30).toInt();
        } else {
          _boosted = confirmed;
          _boosts = (_boosts + (confirmed ? 1 : -1)).clamp(0, 1 << 30).toInt();
        }
        _actionMessage = type == 'Like'
            ? (confirmed ? 'Like queued for the originating instance.' : 'Like withdrawn.')
            : (confirmed ? 'Boost queued for the originating instance.' : 'Boost withdrawn.');
      });
    } catch (error) {
      if (mounted) setState(() => _actionError = error.toString());
    } finally {
      if (mounted) {
        setState(() {
          if (isLike) {
            _busyLike = false;
          } else {
            _busyBoost = false;
          }
        });
      }
    }
  }

  Future<void> _toggleFollow() async {
    final follow = !(_following || _followPending);
    setState(() {
      _busyFollow = true;
      _actionError = null;
      _actionMessage = null;
    });
    try {
      final result = await widget.api.setRemoteActivityPubFollow(
        actorUrl: _actorUrl,
        following: follow,
      );
      if (!mounted) return;
      setState(() {
        _following = result['following'] == true;
        _followPending = follow && result['pending'] == true;
        _actionMessage = follow
            ? (_followPending
                ? 'Follow request queued; waiting for the remote instance to accept it.'
                : 'Follow request sent.')
            : 'Remote follow withdrawn.';
      });
    } catch (error) {
      if (mounted) setState(() => _actionError = error.toString());
    } finally {
      if (mounted) setState(() => _busyFollow = false);
    }
  }

  Future<void> _sendReply() async {
    final content = _replyController.text.trim();
    if (content.isEmpty || _busyReply) return;
    setState(() {
      _busyReply = true;
      _actionError = null;
      _actionMessage = null;
    });
    try {
      await widget.api.replyToRemoteFederatedPost(
        objectId: _objectId,
        content: content,
      );
      if (!mounted) return;
      _replyController.clear();
      setState(() => _actionMessage = 'Your reply was queued for signed delivery to the remote conversation.');
    } catch (error) {
      if (mounted) setState(() => _actionError = error.toString());
    } finally {
      if (mounted) setState(() => _busyReply = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final author = _author;
    final name = (author['display_name'] ?? author['username'] ?? 'Remote author').toString();
    final handle = (author['username'] ?? _sourceIdentity['handle'] ?? '').toString();
    final avatar = FeedMediaUrl.normalize(author['avatar_url']);
    final content = (widget.post['content'] ?? '').toString();
    final createdAt = DateTime.tryParse((widget.post['created_at'] ?? '').toString());
    final canonicalUri = (widget.post['canonical_uri'] ?? _objectId).toString().trim();
    final visibility = (widget.post['visibility'] ?? '').toString();
    final rawMedia = widget.post['media_urls'];
    final mediaUrls = rawMedia is List
        ? rawMedia.map(FeedMediaUrl.normalize).whereType<String>().toList()
        : <String>[];
    final rawTypes = widget.post['media_content_types'];
    final mediaTypes = rawTypes is List
        ? rawTypes.map((value) => value.toString().toLowerCase()).toList()
        : <String>[];
    final mediaHeaders = <String, String>{};
    final rawHeaders = widget.post['media_auth_headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        final url = FeedMediaUrl.normalize(entry.key);
        final authorization = entry.value.toString();
        if (url != null &&
            url.startsWith('https://') &&
            authorization.startsWith('Bearer v1.')) {
          mediaHeaders[url] = authorization;
        }
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Remote post')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
        children: [
          Row(
            children: [
              Icon(Icons.public_rounded, color: theme.colorScheme.secondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _sourceLabel,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.secondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (_canFollow)
                OutlinedButton.icon(
                  onPressed: _busyFollow ? null : _toggleFollow,
                  icon: Icon(_following ? Icons.person_remove_alt_1_rounded : Icons.person_add_alt_1_rounded),
                  label: Text(_followPending ? 'Pending' : _following ? 'Following' : 'Follow'),
                ),
              if (visibility == 'public' || visibility == 'unlisted')
                Chip(label: Text(visibility == 'unlisted' ? 'Unlisted' : 'Public')),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CircleAvatar(
                radius: 25,
                backgroundImage: avatar != null && avatar.startsWith('https://')
                    ? NetworkImage(avatar)
                    : null,
                child: avatar == null || !avatar.startsWith('https://')
                    ? const Icon(Icons.person_outline_rounded)
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: theme.textTheme.titleMedium),
                    if (handle.isNotEmpty)
                      Text(
                        handle.startsWith('@') ? handle : '@$handle',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (createdAt != null) ...[
            const SizedBox(height: 12),
            Text(
              createdAt.toLocal().toString().split('.').first,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
            ),
          ],
          const SizedBox(height: 20),
          SelectableText(
            content.isEmpty ? 'This remote post has no text content.' : content,
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
          ),
          for (var index = 0; index < mediaUrls.length; index++) ...[
            const SizedBox(height: 14),
            if ((index < mediaTypes.length && mediaTypes[index].startsWith('video/')) ||
                (index == 0 && widget.post['is_video'] == true))
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.play_circle_outline_rounded, size: 30),
                    SizedBox(width: 12),
                    Expanded(child: Text('Remote video preview is not available in this detail view.')),
                  ],
                ),
              )
            else
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.network(
                  mediaUrls[index],
                  fit: BoxFit.contain,
                  headers: mediaHeaders[mediaUrls[index]] == null
                      ? null
                      : {'Authorization': mediaHeaders[mediaUrls[index]]!},
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
          ],
          if (_canInteract) ...[
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton.icon(
                  onPressed: _busyLike ? null : () => _toggleInteraction('Like'),
                  icon: Icon(_liked ? Icons.favorite_rounded : Icons.favorite_border_rounded),
                  label: Text('${_liked ? 'Liked' : 'Like'} · $_likes'),
                ),
                OutlinedButton.icon(
                  onPressed: _busyBoost ? null : () => _toggleInteraction('Announce'),
                  icon: Icon(_boosted ? Icons.repeat_rounded : Icons.repeat_one_rounded),
                  label: Text('${_boosted ? 'Boosted' : 'Boost'} · $_boosts'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Reply to this remote conversation', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            TextField(
              controller: _replyController,
              minLines: 2,
              maxLines: 5,
              maxLength: 5000,
              enabled: !_busyReply,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'Write a public reply…',
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _busyReply || _replyController.text.trim().isEmpty ? null : _sendReply,
                icon: const Icon(Icons.send_rounded),
                label: Text(_busyReply ? 'Sending…' : 'Send reply'),
              ),
            ),
          ] else ...[
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'This remote object is not an ActivityPub post with an actionable actor/object reference. It remains viewable, but ActivityPub Like, Boost and Reply actions are not available here.',
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_actionError != null) ...[
            const SizedBox(height: 10),
            Text(_actionError!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          if (_actionMessage != null) ...[
            const SizedBox(height: 10),
            Text(_actionMessage!, style: TextStyle(color: theme.colorScheme.primary)),
          ],
          if (canonicalUri.isNotEmpty) ...[
            const SizedBox(height: 22),
            Text('Canonical remote reference', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            SelectableText(
              canonicalUri,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
            ),
          ],
        ],
      ),
    );
  }
}
