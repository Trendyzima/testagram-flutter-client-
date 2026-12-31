import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../monetization/monetization_hub_screen.dart';
import '../posts/post_detail_screen.dart';
import '../video/blogger_video_feed_screen.dart';

import '../../core/backend_api.dart';
import 'follow_requests_screen.dart';
import '../posts/saved_posts_screen.dart';
import '../../core/widgets/testagram_app_bar.dart';
import 'profile_connections_screen.dart';
import 'profile_edit_screen.dart';
import 'profile_social_link.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.api, required this.userId, this.initialTab = 0});

  const ProfileScreen.currentUser({super.key, required this.api, this.initialTab = 0}) : userId = null;

  final BackendApi api;
  final String? userId;
  final int initialTab;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? _profile;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  final List<Map<String, dynamic>> _posts = [];
  String? _postsCursor;
  bool _postsHasMore = false;
  bool _loadingPosts = false;
  String? _postsError;
  String? _resolvedUserId;
  int _profileTabIndex = 0;
  final List<Map<String, dynamic>> _activity = [];
  int _activityOffset = 0;
  bool _activityHasMore = false;
  bool _loadingActivity = false;
  String? _activityError;

  String get _targetUserId => widget.userId ?? _resolvedUserId ?? '';

  @override
  void initState() {
    super.initState();
    _profileTabIndex = widget.initialTab.clamp(0, 3).toInt();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = widget.userId == null
          ? await widget.api.getMyProfile()
          : await widget.api.getProfile(widget.userId!);
      final raw = response['data'];
      if (raw is! Map) {
        throw const BackendApiException('The server returned an invalid profile.');
      }
      if (mounted) {
        setState(() {
          _profile = Map<String, dynamic>.from(raw);
          _resolvedUserId = (raw['id'] ?? raw['user_id'] ?? '').toString();
          _posts.clear();
          _postsCursor = null;
          _postsHasMore = false;
          _postsError = null;
        });
        // Public profiles remain viewable when older API payloads omit this flag.
        // Protected profiles require the server's explicit permission grant.
        if (_canViewPosts(raw)) {
          if (_profileTabIndex < 2) {
            await _loadPosts(reset: true);
          } else {
            await _loadActivity(reset: true);
          }
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _canViewPosts(Map profile) =>
      profile['is_self'] == true ||
      profile['protected_account'] != true ||
      profile['can_view_posts'] == true;

  List<Map<String, dynamic>> get _mediaPosts =>
      _posts.where(_postHasMedia).toList(growable: false);

  bool _postHasMedia(Map<String, dynamic> post) {
    final urls = post['media_urls'];
    final contentTypes = post['media_content_types'];
    final hasTypedMedia = contentTypes is List && contentTypes.any((value) {
      final type = value.toString().toLowerCase().trim();
      return type.startsWith('image/') ||
          type.startsWith('video/') ||
          type.startsWith('audio/');
    });
    return (post['image_url'] ?? '').toString().isNotEmpty ||
        (urls is List && urls.isNotEmpty) ||
        post['is_video'] == true ||
        hasTypedMedia;
  }

  Future<void> _loadPosts({bool reset = false}) async {
    if (_loadingPosts || (!reset && !_postsHasMore)) {
      return;
    }
    setState(() {
      _loadingPosts = true;
      _postsError = null;
      if (reset) {
        _posts.clear();
        _postsCursor = null;
        _postsHasMore = true;
      }
    });
    try {
      // Avoid an apparently empty Media tab when recent posts are text-only.
      // Scan a bounded number of Main-owned pages until media appears or the
      // timeline is exhausted; pagination and visibility remain server-owned.
      final mediaCountBefore = _mediaPosts.length;
      final pageBudget = _profileTabIndex == 1 ? 4 : 1;
      var pagesLoaded = 0;
      do {
        final response = await widget.api.getProfilePosts(
          _targetUserId,
          cursor: _postsCursor,
          mediaOnly: _profileTabIndex == 1,
        );
        final data = response['data'];
        if (data is! Map || data['posts'] is! List) {
          throw const BackendApiException('The server returned an invalid profile posts page.');
        }
        final page = (data['posts'] as List)
            .whereType<Map>()
            .map((post) => Map<String, dynamic>.from(post))
            .toList();
        if (!mounted) return;
        setState(() {
          final knownIds = _posts
              .map((post) => (post['id'] ?? '').toString())
              .where((id) => id.isNotEmpty)
              .toSet();
          for (final post in page) {
            final id = (post['id'] ?? '').toString();
            if (id.isEmpty || knownIds.add(id)) _posts.add(post);
          }
          final nextCursor = (data['next_cursor'] ?? '').toString();
          final cursorAdvanced =
              nextCursor.isNotEmpty && nextCursor != _postsCursor;
          _postsCursor = nextCursor.isEmpty ? null : nextCursor;
          _postsHasMore = data['has_more'] == true && cursorAdvanced;
        });
        pagesLoaded++;
      } while (_profileTabIndex == 1 &&
          _mediaPosts.length == mediaCountBefore &&
          _postsHasMore &&
          pagesLoaded < pageBudget);
    } catch (error) {
      if (mounted) setState(() => _postsError = error.toString());
    } finally {
      if (mounted) setState(() => _loadingPosts = false);
    }
  }

  void _openProfilePost(Map<String, dynamic> post) {
    final videoKey = (post['video'] ?? '').toString().trim();
    final videoUri = Uri.tryParse(videoKey);
    final host = videoUri?.host.toLowerCase() ?? '';
    final isYouTube = host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtu.be';
    if (videoUri != null &&
        videoUri.scheme == 'https' &&
        videoUri.userInfo.isEmpty &&
        videoUri.host.isNotEmpty &&
        post['provider'] == 'blogger' &&
        !isYouTube) {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => BloggerVideoPlayerScreen(
          api: widget.api,
          postKey: videoKey,
          title: (post['title'] ?? 'Blogger video').toString(),
          author: (post['author'] ?? _profile?['display_name'] ?? 'Testagram creator').toString(),
          description: (post['content'] ?? '').toString(),
          thumbnailUrl: (post['image_url'] ?? '').toString().isEmpty
              ? null
              : post['image_url'].toString(),
        ),
      ));
      return;
    }
    final postId = (post['id'] ?? '').toString();
    if (postId.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PostDetailScreen(api: widget.api, postId: postId),
    ));
  }

  Future<void> _loadActivity({bool reset = false}) async {
    if (_loadingActivity || (!reset && !_activityHasMore)) return;
    final kind = _profileTabIndex == 2 ? 'replies' : 'reposts';
    final offset = reset ? 0 : _activityOffset;
    setState(() {
      _loadingActivity = true;
      _activityError = null;
      if (reset) {
        _activity.clear();
        _activityOffset = 0;
        _activityHasMore = false;
      }
    });
    try {
      final response = await widget.api.getProfileActivity(
        _targetUserId,
        kind: kind,
        offset: offset,
      );
      final data = response['data'];
      if (data is! Map || data['activity'] is! List) {
        throw const BackendApiException('The server returned an invalid profile activity page.');
      }
      final page = (data['activity'] as List)
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (mounted) {
        setState(() {
          final known = _activity.map((item) =>
            '${item['id'] ?? item['post_key'] ?? ''}:${item['created_at'] ?? ''}').toSet();
          for (final item in page) {
            final key = '${item['id'] ?? item['post_key'] ?? ''}:${item['created_at'] ?? ''}';
            if (known.add(key)) _activity.add(item);
          }
          _activityOffset = (data['next_offset'] as num?)?.toInt() ?? offset + page.length;
          _activityHasMore = data['has_more'] == true && _activityOffset > offset;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _activityError = error.toString());
    } finally {
      if (mounted) setState(() => _loadingActivity = false);
    }
  }

  Widget _buildMediaPreview(Map<String, dynamic> post) {
    final rawUrls = post['media_urls'];
    final firstUrl = rawUrls is List && rawUrls.isNotEmpty
        ? rawUrls.first
        : post['image_url'];
    final url = firstUrl is Map
        ? (firstUrl['url'] ?? firstUrl['media_url'] ?? firstUrl['src'] ?? '').toString()
        : (firstUrl ?? '').toString();
    final contentTypes = post['media_content_types'];
    final firstType = contentTypes is List && contentTypes.isNotEmpty
        ? contentTypes.first.toString().toLowerCase()
        : '';
    final icon = firstType.startsWith('video/') || post['is_video'] == true
        ? Icons.play_circle_outline_rounded
        : firstType.startsWith('audio/')
            ? Icons.audio_file_outlined
            : Icons.image_outlined;

    if (url.startsWith('https://')) {
      // Profile grids render many small thumbnails. Bound decoded image size
      // to the physical thumbnail dimensions instead of retaining full-size
      // creator uploads in the image cache while scrolling.
      final thumbnailPixels = (64 * MediaQuery.devicePixelRatioOf(context)).round();
      return ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Image.network(
          url,
          width: 64,
          height: 64,
          cacheWidth: thumbnailPixels,
          cacheHeight: thumbnailPixels,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => SizedBox(
            width: 64,
            height: 64,
            child: Icon(icon, size: 28),
          ),
        ),
      );
    }
    return SizedBox(width: 64, height: 64, child: Icon(icon, size: 30));
  }

  Future<void> _toggleFollow() async {
    final profile = _profile;
    if (profile == null || _busy) return;
    setState(() => _busy = true);
    try {
      final following = profile['is_following'] == true;
      if (following || profile['follow_status'] == 'pending') {
        await widget.api.unfollowUser(_targetUserId);
      } else {
        await widget.api.followUser(_targetUserId);
      }
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _blockProfileAccount() async {
    if (_busy || _targetUserId.isEmpty || _profile?['is_self'] == true) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Block this account?'),
        content: const Text(
          'They will no longer be able to interact with you through this account. '
          'Both follow relationships will be removed and will not be restored if you unblock them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Block account'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.blockUser(_targetUserId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Account blocked.')),
      );
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSocialLink(String network, String value) async {
    final uri = socialProfileUri(network, value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This social profile link is invalid or unsupported.')),
      );
      return;
    }
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this social profile link.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open this social profile link.')),
        );
      }
    }
  }

  Future<void> _editProfile() async {
    final current = _profile;
    if (current == null || current['is_self'] != true) return;
    final updated = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute<Map<String, dynamic>>(
        builder: (_) => ProfileEditScreen(api: widget.api, profile: current),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _profile = updated);
      await _load();
    }
  }

  void _openConnections(String kind) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ProfileConnectionsScreen(api: widget.api, userId: _targetUserId, kind: kind),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final avatar = (profile?['avatar_url'] ?? '').toString();
    final username = (profile?['username'] ?? '').toString();
    final displayName = (profile?['display_name'] ?? username).toString();
    final isSelf = profile?['is_self'] == true;
    final following = profile?['is_following'] == true;
    final pending = profile?['follow_status'] == 'pending';
    final socialLinks = profile?['social_links'] is Map
        ? Map<String, dynamic>.from(profile!['social_links'] as Map)
        : <String, dynamic>{};
    final profileFields = profile?['profile_fields'] is Map
        ? Map<String, dynamic>.from(profile!['profile_fields'] as Map)
        : <String, dynamic>{};
    final headline = (profile?['headline'] ?? '').toString();
    final pronouns = (profile?['pronouns'] ?? '').toString();
    final profileCategory = (profile?['profile_category'] ?? '').toString();

    return Scaffold(
      appBar: TestagramAppBar(
        title: 'Profile',
        showBrand: !Navigator.of(context).canPop(),
        actions: [
          if (_profile != null && _profile?['is_self'] != true)
            PopupMenuButton<String>(
              tooltip: 'Profile safety',
              enabled: !_busy,
              onSelected: (value) {
                if (value == 'block') _blockProfileAccount();
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(
                  value: 'block',
                  child: Row(
                    children: [
                      Icon(Icons.block_outlined),
                      SizedBox(width: 12),
                      Text('Block account'),
                    ],
                  ),
                ),
              ],
            ),
          if (_profile?['is_self'] == true) ...[
            IconButton(
              tooltip: 'Creator wallet and monetization',
              onPressed: _busy ? null : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MonetizationHubScreen(api: widget.api),
                ),
              ),
              icon: const Icon(Icons.account_balance_wallet_outlined),
            ),
            IconButton(
              tooltip: 'Follow requests',
              onPressed: _busy ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => FollowRequestsScreen(api: widget.api),
              )),
              icon: const Icon(Icons.person_add_alt_1_outlined),
            ),
            IconButton(
              tooltip: 'Browsing history',
              onPressed: _busy ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => BrowsingHistoryScreen(api: widget.api),
              )),
              icon: const Icon(Icons.history_rounded),
            ),
            IconButton(
              tooltip: 'Edit profile',
              onPressed: _busy ? null : _editProfile,
              icon: const Icon(Icons.edit_outlined),
            ),
          ],
        ],
      ),
      body: _loading && profile == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && profile == null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, textAlign: TextAlign.center),
                    TextButton(onPressed: _load, child: const Text('Retry')),
                  ]),
                ))
              : profile == null
                  ? const Center(child: Text('Profile unavailable.'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 600),
                          child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Container(
                                height: 200,
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.zero,
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: (profile['cover_url'] ?? '').toString().startsWith('http')
                                    ? Image.network(
                                        profile['cover_url'].toString(),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => const SizedBox.expand(),
                                      )
                                    : const Center(child: Icon(Icons.landscape_outlined, size: 38)),
                              ),
                              Positioned(
                                left: 16,
                                bottom: -42,
                                child: CircleAvatar(
                                  radius: 54,
                                  backgroundColor: Theme.of(context).colorScheme.surface,
                                  child: CircleAvatar(
                                    radius: 48,
                                    backgroundImage: avatar.startsWith('http') ? NetworkImage(avatar) : null,
                                    child: avatar.startsWith('http') ? null : Text(
                                      displayName.isEmpty ? '?' : displayName[0].toUpperCase(),
                                      style: const TextStyle(fontSize: 28),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 54),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            displayName.isEmpty ? 'Testagram user' : displayName,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                                          ),
                                        ),
                                        if (profile['is_verified'] == true || profile['verified'] == true) ...[
                                          const SizedBox(width: 6),
                                          Icon(Icons.verified_rounded, size: 20, color: Theme.of(context).colorScheme.primary),
                                        ],
                                      ],
                                    ),
                                    if (username.isNotEmpty)
                                      Text(
                                        '@$username${pronouns.isNotEmpty ? ' · $pronouns' : ''}',
                                        style: Theme.of(context).textTheme.bodyMedium,
                                      ),
                                    if (headline.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(headline, style: Theme.of(context).textTheme.bodyMedium),
                                    ],
                                    if (profileCategory.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Align(
                                        alignment: Alignment.centerLeft,
                                        child: Chip(
                                          visualDensity: VisualDensity.compact,
                                          label: Text(profileCategory),
                                          avatar: const Icon(Icons.category_outlined, size: 16),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (isSelf)
                                OutlinedButton.icon(
                                  onPressed: _editProfile,
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  label: const Text('Edit'),
                                ),
                            ],
                          ),
                          if ((profile['bio'] ?? '').toString().isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(profile['bio'].toString(), style: Theme.of(context).textTheme.bodyLarge),
                          ],
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 16,
                            runSpacing: 8,
                            children: [
                              if ((profile['location'] ?? '').toString().isNotEmpty)
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  const Icon(Icons.location_on_outlined, size: 16),
                                  const SizedBox(width: 4),
                                  Text(profile['location'].toString()),
                                ]),
                              if ((profile['website'] ?? '').toString().isNotEmpty)
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  const Icon(Icons.link_rounded, size: 16),
                                  const SizedBox(width: 4),
                                  Text(profile['website'].toString()),
                                ]),
                            ],
                          ),
                          if (profileFields.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('About', style: Theme.of(context).textTheme.titleMedium),
                                    const SizedBox(height: 8),
                                    for (final entry in profileFields.entries)
                                      if (entry.key.toString().trim().isNotEmpty &&
                                          entry.value.toString().trim().isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 4),
                                          child: Row(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              SizedBox(
                                                width: 112,
                                                child: Text(entry.key, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                                              ),
                                              Expanded(child: Text(entry.value.toString())),
                                            ],
                                          ),
                                        ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (socialLinks.values.any((value) => value.toString().trim().isNotEmpty)) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final entry in socialLinks.entries)
                                  if (entry.value.toString().trim().isNotEmpty)
                                    ActionChip(
                                      visualDensity: VisualDensity.compact,
                                      avatar: Icon(
                                        entry.key == 'instagram'
                                            ? Icons.camera_alt_outlined
                                            : entry.key == 'linkedin'
                                                ? Icons.work_outline_rounded
                                                : entry.key == 'facebook'
                                                    ? Icons.facebook
                                                    : entry.key == 'bluesky'
                                                        ? Icons.cloud_outlined
                                                        : Icons.alternate_email_rounded,
                                        size: 16,
                                      ),
                                      label: Text('${entry.key.isEmpty ? 'Social' : entry.key == 'x' ? 'X' : entry.key[0].toUpperCase() + entry.key.substring(1)}: ${entry.value}', maxLines: 1, overflow: TextOverflow.ellipsis),
                                      onPressed: () => _openSocialLink(entry.key, entry.value.toString()),
                                    ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 20),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  _Count(
                                    label: 'Followers',
                                    value: profile['followers_count'],
                                    onTap: () => _openConnections('followers'),
                                  ),
                                  _Count(
                                    label: 'Following',
                                    value: profile['following_count'],
                                    onTap: () => _openConnections('following'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (!isSelf) ...[
                            const SizedBox(height: 18),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                FilledButton(
                                  onPressed: _busy ? null : _toggleFollow,
                                  child: _busy
                                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                      : Text(following ? 'Following' : pending ? 'Requested' : 'Follow'),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 20),
                          if (_canViewPosts(profile)) ...[
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text('Posts'),
                                  selected: _profileTabIndex == 0,
                                  onSelected: _loadingPosts || _loadingActivity ? null : (_) {
                                    setState(() => _profileTabIndex = 0);
                                    _loadPosts(reset: true);
                                  },
                                ),
                                ChoiceChip(
                                  label: const Text('Media'),
                                  selected: _profileTabIndex == 1,
                                  onSelected: _loadingPosts || _loadingActivity ? null : (_) {
                                    setState(() => _profileTabIndex = 1);
                                    _loadPosts(reset: true);
                                  },
                                ),
                                ChoiceChip(
                                  label: const Text('Replies'),
                                  selected: _profileTabIndex == 2,
                                  onSelected: _loadingPosts || _loadingActivity ? null : (_) {
                                    setState(() => _profileTabIndex = 2);
                                    _loadActivity(reset: true);
                                  },
                                ),
                                ChoiceChip(
                                  label: const Text('Reposts'),
                                  selected: _profileTabIndex == 3,
                                  onSelected: _loadingPosts || _loadingActivity ? null : (_) {
                                    setState(() => _profileTabIndex = 3);
                                    _loadActivity(reset: true);
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          if (!_canViewPosts(profile))
                            const Center(child: Text('This account is private. Follow to see their posts.'))
                          else ...[
                            const SizedBox(height: 12),
                            if (_profileTabIndex < 2) ...[
                              Text(_profileTabIndex == 0 ? 'Posts' : 'Media',
                                  style: Theme.of(context).textTheme.titleLarge),
                              if (_postsError != null)
                                TextButton(
                                  onPressed: () => _loadPosts(reset: _posts.isEmpty),
                                  child: const Text('Could not load posts. Retry'),
                                ),
                              for (final post in (_profileTabIndex == 0 ? _posts : _mediaPosts))
                                Card(
                                  child: ListTile(
                                    leading: _profileTabIndex == 1 ? _buildMediaPreview(post) : null,
                                    title: Text((post['content'] ?? '').toString(),
                                        maxLines: 5, overflow: TextOverflow.ellipsis),
                                    subtitle: Text('${post['likes_count'] ?? 0} likes · ${post['replies_count'] ?? 0} replies'),
                                    onTap: (post['id'] ?? '').toString().isEmpty ? null : () {
                                      _openProfilePost(post);
                                    },
                                  ),
                                ),
                              if (_loadingPosts)
                                const Padding(padding: EdgeInsets.all(16),
                                    child: Center(child: CircularProgressIndicator())),
                              if (_postsHasMore && !_loadingPosts)
                                Center(child: TextButton(
                                  onPressed: _loadPosts,
                                  child: Text(_profileTabIndex == 1 ? 'Load more media' : 'Load more posts'),
                                )),
                              if ((_profileTabIndex == 0 ? _posts.isEmpty : _mediaPosts.isEmpty) &&
                                  !_loadingPosts && _postsError == null)
                                Center(child: Text(_profileTabIndex == 0 ? 'No posts yet.' : 'No media posts yet.')),
                            ] else ...[
                              Text(_profileTabIndex == 2 ? 'Replies' : 'Reposts',
                                  style: Theme.of(context).textTheme.titleLarge),
                              if (_activityError != null)
                                TextButton(
                                  onPressed: () => _loadActivity(reset: _activity.isEmpty),
                                  child: const Text('Could not load activity. Retry'),
                                ),
                              for (final item in _activity)
                                Card(
                                  child: ListTile(
                                    leading: Icon(_profileTabIndex == 2
                                        ? Icons.mode_comment_outlined
                                        : Icons.repeat_rounded),
                                    title: Text(
                                      _profileTabIndex == 2
                                          ? (item['body'] ?? '').toString()
                                          : 'Reposted: ${item['title'] ?? 'Post'}',
                                      maxLines: 4,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${item['author_name'] ?? 'Testagram member'} · ${item['created_at'] ?? ''}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onTap: (item['post_key'] ?? '').toString().isEmpty ? null : () {
                                      Navigator.of(context).push(MaterialPageRoute<void>(
                                        builder: (_) => PostDetailScreen(
                                          api: widget.api,
                                          postId: item['post_key'].toString(),
                                        ),
                                      ));
                                    },
                                  ),
                                ),
                              if (_loadingActivity)
                                const Padding(padding: EdgeInsets.all(16),
                                    child: Center(child: CircularProgressIndicator())),
                              if (_activityHasMore && !_loadingActivity)
                                Center(child: TextButton(
                                  onPressed: _loadActivity,
                                  child: const Text('Load more activity'),
                                )),
                              if (_activity.isEmpty && !_loadingActivity && _activityError == null)
                                Center(child: Text(_profileTabIndex == 2
                                    ? 'No replies yet.' : 'No reposts yet.')),
                            ],
                          ],
                        ],
                      ),
                        ),
                      ),
                    ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.label, required this.value, required this.onTap});
  final String label;
  final dynamic value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Column(children: [
        Text((value ?? 0).toString(), style: Theme.of(context).textTheme.titleLarge),
        Text(label),
      ]),
    ),
  );
}
