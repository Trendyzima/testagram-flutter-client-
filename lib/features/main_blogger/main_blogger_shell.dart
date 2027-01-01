import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../video/blogger_feed_video_player.dart';
import '../../core/main_blogger_api.dart';
import '../../core/backend_api.dart';
import '../../core/testagram_deep_link.dart';
import 'main_blogger_navigation.dart';
import '../../core/offline_feed_cache.dart';
import '../../core/offline_content_store.dart';
import '../video/blogger_video_feed_screen.dart';
import '../stories/stories_strip.dart';
import '../knowledge/knowledge_hub_screen.dart';
import '../communities/community_events_screen.dart';
import '../lists/native_curation_screen.dart';
import '../settings/mute_preferences_card.dart';
import '../video/offline_media_player_screen.dart';
import '../video/offline_storage_screen.dart';
import 'profile_avatar_studio.dart';

class MainBloggerShell extends StatefulWidget {
  const MainBloggerShell({
    super.key,
    required this.api,
    required this.onSignOut,
    this.initialDeepLink = '/',
  });

  final MainBloggerApi api;
  final Future<void> Function() onSignOut;
  final String initialDeepLink;

  @override
  State<MainBloggerShell> createState() => _MainBloggerShellState();
}

class _MainBloggerShellState extends State<MainBloggerShell> with WidgetsBindingObserver {
  int _tab = 0;
  int _composeReturnTab = 0;
  Map<String, dynamic> _me = const {};
  List<Map<String, dynamic>> _blogs = const [];
  List<Map<String, dynamic>> _entries = const [];
  List<Map<String, dynamic>> _federatedPosts = const [];
  List<BloggerVideoPost> _videoPosts = const [];
  final OfflineFeedCache _offlineFeedCache = OfflineFeedCache();
  final OfflineContentStore _offlineContentStore = OfflineContentStore();
  final Set<String> _savingOfflineMedia = <String>{};
  late final BloggerVideoFeedClient _videoFeedClient;
  bool _offlineFeed = false;
  Map<String, dynamic> _federationSettings = const {};
  List<Map<String, dynamic>> _topics = const [];
  List<Map<String, dynamic>> _suggestions = const [];
  List<Map<String, dynamic>> _notifications = const [];
  List<Map<String, dynamic>> _messageConversations = const [];
  List<Map<String, dynamic>> _threadMessageMetadata = const [];
  String? _messageError;
  String? _threadError;
  String _activeMessageUserId = '';
  String _activeMessageName = '';
  int _unreadNotifications = 0;
  bool _loading = true;
  bool _blogDiscoveryLoading = false;
  bool _blogSyncPending = false;
  String? _blogDiscoveryError;
  Timer? _blogRefreshTimer;
  Timer? _blogSyncStatusTimer;
  bool _blogSyncStatusChecking = false;
  int _blogSyncPollFailures = 0;
  DateTime _blogSyncPollRetryAfter = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastBloggerSyncMarker = '';
  String _lastBloggerVideoSyncMarker = '';
  bool _exploreLoading = false;
  bool _notificationsLoading = false;
  bool _messagesLoading = false;
  bool _threadLoading = false;
  bool _searchLoading = false;
  String? _error;
  String? _exploreError;
  String? _notificationsError;
  String? _searchError;
  Map<String, dynamic> _searchResults = const {};
  final TextEditingController _searchController = TextEditingController();
  bool _autoBloggerConnectAttempted = false;
  bool _bloggerConnectBusy = false;
  bool _refreshBloggerOnResume = false;
  static const _pendingBloggerStateKey = "testagram.blogger.oauth.pending_state.v1";
  static const _pendingBloggerStateCreatedAtKey = "testagram.blogger.oauth.pending_state_created_at.v1";
  static const _bloggerCallbackMaxAge = Duration(minutes: 10);
  final FlutterSecureStorage _bloggerOAuthStorage = const FlutterSecureStorage();
  StreamSubscription<Uri>? _bloggerLinkSubscription;
  bool _handlingBloggerCallback = false;
  String? _lastHandledBloggerCallback;

  String _secureToken([int bytes = 32]) {
    final random = Random.secure();
    return base64UrlEncode(List<int>.generate(bytes, (_) => random.nextInt(256))).replaceAll('=', '');
  }

  bool _isBloggerCallback(Uri uri) =>
      uri.scheme == 'testagram' && uri.host == 'oauth' && uri.path == '/blogger/callback';

  void _handleIncomingLink(Uri uri) {
    if (_isBloggerCallback(uri)) {
      unawaited(_consumeBloggerCallback(uri));
      return;
    }
    final tab = mainBloggerTabForDeepLink(TestagramDeepLink.parse(uri.toString()));
    if (tab != null && mounted && tab != _tab) {
      setState(() => _tab = tab);
    }
  }

  Future<void> _consumeBloggerCallback(Uri callback) async {
    if (!_isBloggerCallback(callback) || _handlingBloggerCallback || _lastHandledBloggerCallback == callback.toString()) return;
    _handlingBloggerCallback = true;
    try {
      final expectedState = await _bloggerOAuthStorage.read(key: _pendingBloggerStateKey);
      final createdAtRaw = await _bloggerOAuthStorage.read(key: _pendingBloggerStateCreatedAtKey);
      final createdAt = int.tryParse(createdAtRaw ?? '');
      final returnedState = callback.queryParameters['state'];
      final isExpired = createdAt == null || DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(createdAt)) > _bloggerCallbackMaxAge;
      if (expectedState == null || expectedState.isEmpty || returnedState != expectedState || isExpired) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Blogger callback could not be verified. Start the connection again.")));
        return;
      }
      await _bloggerOAuthStorage.delete(key: _pendingBloggerStateKey);
      await _bloggerOAuthStorage.delete(key: _pendingBloggerStateCreatedAtKey);
      _lastHandledBloggerCallback = callback.toString();
      final status = callback.queryParameters['status'] ?? 'authorization_failed';
      final diagnostic = callback.queryParameters['diagnostic'];
      if (status == 'connected' || status == 'blogger_setup_required') {
        await _load();
        if (mounted && status == 'blogger_setup_required') ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Google access is connected. Create your Blogger blog, then return here to sync it automatically.')));
      } else if (mounted) {
        final message = status == 'authorization_cancelled' ? 'Blogger authorization was cancelled. You can continue using Testagram.' : 'Blogger authorization failed${diagnostic == null || diagnostic.isEmpty ? '' : ' ($diagnostic)'}. Your existing blog connections have been preserved.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
        await _load();
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Could not finish Blogger connection: $error")));
    } finally {
      _handlingBloggerCallback = false;
    }
  }

  Future<void> _consumeInitialBloggerLink() async {
    if (kIsWeb) return;
    try {
      final initial = await AppLinks().getInitialLink();
      if (initial != null) await _consumeBloggerCallback(initial);
    } catch (_) {
      // A missing initial intent is normal on warm launches; the live stream handles those callbacks.
    }
  }

  Future<void> _connectBlogger({bool automatic = false}) async {
    if (_bloggerConnectBusy || kIsWeb) return;
    _bloggerConnectBusy = true;
    final state = 'testagram_mobile_blogger_v1_${_secureToken(32)}';
    final verifier = _secureToken(48);
    try {
      // Persist one-time state before browser launch so Android process death does not break callback verification.
      await _bloggerOAuthStorage.write(key: _pendingBloggerStateKey, value: state);
      await _bloggerOAuthStorage.write(key: _pendingBloggerStateCreatedAtKey, value: DateTime.now().millisecondsSinceEpoch.toString());
      final response = await widget.api.startBloggerAuthorization(state: state, codeVerifier: verifier);
      final authorizationUrl = (response['authorizationUrl'] ?? '').toString();
      if (authorizationUrl.isEmpty) throw const BloggerPublishingException('Main did not return a Blogger authorization URL.');
      final opened = await launchUrl(Uri.parse(authorizationUrl), mode: LaunchMode.externalApplication);
      if (!opened) {
        await _bloggerOAuthStorage.delete(key: _pendingBloggerStateKey);
        await _bloggerOAuthStorage.delete(key: _pendingBloggerStateCreatedAtKey);
        throw const BloggerPublishingException('Testagram could not open Google authorization. Check your browser and retry.');
      }
    } catch (error) {
      if (mounted && !automatic) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      _bloggerConnectBusy = false;
    }
  }
  Future<void> _openBloggerSetup() async {
    _refreshBloggerOnResume = true;
    final opened = await launchUrl(Uri.parse('https://www.blogger.com/'), mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      _refreshBloggerOnResume = false;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open Blogger. Please try again.')));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      if (_refreshBloggerOnResume) {
        _refreshBloggerOnResume = false;
        unawaited(_refreshBlogs());
      }
      unawaited(_pollBloggerFeedSync());
    }
  }


  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initialTab = mainBloggerTabForDeepLink(TestagramDeepLink.parse(widget.initialDeepLink));
    if (initialTab != null) _tab = initialTab;
    _videoFeedClient = BloggerVideoFeedClient(widget.api);
    if (!kIsWeb) {
      _bloggerLinkSubscription = AppLinks().uriLinkStream.listen(_handleIncomingLink, onError: (_) {});
      unawaited(_consumeInitialBloggerLink());
    }
    _load();
    _loadExplore();
    _loadNotifications();
    _loadMessages();
    _blogRefreshTimer = Timer.periodic(const Duration(minutes: 15), (_) {
      if (mounted && _blogs.isNotEmpty && !_blogDiscoveryLoading) {
        unawaited(_refreshBlogs().catchError((Object _) {}));
      }
    });
    _blogSyncStatusTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && _tab == 0) unawaited(_pollBloggerFeedSync());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _blogRefreshTimer?.cancel();
    _blogSyncStatusTimer?.cancel();
    _bloggerLinkSubscription?.cancel();
    _searchController.dispose();
    _offlineContentStore.dispose();
    super.dispose();
  }

  Future<void> _loadExplore() async {
    if (mounted) setState(() { _exploreLoading = true; _exploreError = null; });
    try {
      final values = await Future.wait([
        widget.api.getPublicTopics(),
        widget.api.getSuggestedMembers(),
      ]);
      final rawTopics = values[0]['topics'];
      final rawSuggestions = values[1]['suggestions'];
      if (!mounted) return;
      setState(() {
        _topics = rawTopics is List
            ? rawTopics.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
            : [];
        _suggestions = rawSuggestions is List
            ? rawSuggestions.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
            : [];
      });
    } catch (error) {
      if (mounted) setState(() => _exploreError = error.toString());
    } finally {
      if (mounted) setState(() => _exploreLoading = false);
    }
  }

  Future<void> _loadNotifications() async {
    if (mounted) setState(() { _notificationsLoading = true; _notificationsError = null; });
    try {
      final response = await widget.api.getNotifications();
      final raw = response['notifications'];
      if (!mounted) return;
      setState(() {
        _notifications = raw is List
            ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
            : [];
        _unreadNotifications = (response['unread'] as num?)?.toInt() ?? 0;
      });
    } catch (error) {
      if (mounted) setState(() => _notificationsError = error.toString());
    } finally {
      if (mounted) setState(() => _notificationsLoading = false);
    }
  }

  Future<void> _loadMessages() async {
    if (mounted) setState(() { _messagesLoading = true; _messageError = null; });
    try {
      final response = await widget.api.getMessageInbox();
      final raw = response['conversations'];
      final safe = raw is List ? raw.whereType<Map>().map((item) => <String, dynamic>{
        'id': item['id'], 'sender_id': item['sender_id'], 'recipient_id': item['recipient_id'],
        'created_at': item['created_at'], 'user_id': item['user_id'],
        'display_name': item['display_name'], 'avatar_url': item['avatar_url'],
        'unread_count': item['unread_count'],
      }).toList() : <Map<String, dynamic>>[];
      if (mounted) setState(() => _messageConversations = safe);
    } catch (error) {
      if (mounted) setState(() => _messageError = error.toString());
    } finally {
      if (mounted) setState(() => _messagesLoading = false);
    }
  }

  Future<void> _openMessageThread(Map<String, dynamic> conversation) async {
    final userId = (conversation['user_id'] ?? '').toString();
    if (userId.isEmpty || _threadLoading) return;
    setState(() {
      _activeMessageUserId = userId;
      _activeMessageName = (conversation['display_name'] ?? 'Testagram member').toString();
      _threadMessageMetadata = [];
      _threadError = null;
      _threadLoading = true;
    });
    try {
      final response = await widget.api.getMessageThread(userId);
      final raw = response['messages'];
      final safe = raw is List ? raw.whereType<Map>().map((item) => <String, dynamic>{
        'id': item['id'], 'sender_id': item['sender_id'], 'recipient_id': item['recipient_id'],
        'created_at': item['created_at'], 'read_at': item['read_at'],
      }).toList() : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _threadMessageMetadata = safe;
          _messageConversations = _messageConversations.map((item) => item['user_id'] == userId
            ? {...item, 'unread_count': 0} : item).toList();
        });
      }
      unawaited(_loadNotifications());
    } catch (error) {
      if (mounted) setState(() => _threadError = error.toString());
    } finally {
      if (mounted) setState(() => _threadLoading = false);
    }
  }

  void _closeMessageThread() {
    setState(() {
      _activeMessageUserId = '';
      _activeMessageName = '';
      _threadMessageMetadata = [];
      _threadError = null;
    });
    unawaited(_loadMessages());
  }

  Future<void> _runSearch([String? value]) async {
    final query = (value ?? _searchController.text).trim();
    if (query.isEmpty || _searchLoading) return;
    _searchController.text = query;
    setState(() { _searchLoading = true; _searchError = null; });
    try {
      final response = await widget.api.search(query);
      if (mounted) setState(() => _searchResults = response);
    } catch (error) {
      if (mounted) setState(() => _searchError = error.toString());
    } finally {
      if (mounted) setState(() => _searchLoading = false);
    }
  }

  Future<void> _markNotificationRead(Map<String, dynamic> item) async {
    final id = (item['id'] ?? '').toString();
    if (id.isEmpty || item['read_at'] != null) return;
    try {
      await widget.api.markNotificationRead(id);
      if (!mounted) return;
      setState(() {
        item['read_at'] = DateTime.now().toUtc().toIso8601String();
        if (_unreadNotifications > 0) _unreadNotifications -= 1;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not mark notification as read: $error')),
        );
      }
    }
  }

  Widget _messagesPage() {
    if (_activeMessageUserId.isNotEmpty) {
      return Column(children: [
        ListTile(leading: IconButton(onPressed: _closeMessageThread, icon: const Icon(Icons.arrow_back)), title: Text(_activeMessageName), subtitle: const Text('Protected conversation metadata')),
        const Divider(height: 1),
        Expanded(child: _threadLoading && _threadMessageMetadata.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _threadError != null && _threadMessageMetadata.isEmpty
            ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text(_threadError!, textAlign: TextAlign.center), const SizedBox(height: 12), FilledButton(onPressed: () => _openMessageThread({'user_id': _activeMessageUserId, 'display_name': _activeMessageName}), child: const Text('Retry'))]))
            : RefreshIndicator(onRefresh: () async => _openMessageThread({'user_id': _activeMessageUserId, 'display_name': _activeMessageName}), child: _threadMessageMetadata.isEmpty
              ? ListView(children: const [SizedBox(height: 120), Center(child: Text('No message history is available.'))])
              : ListView.separated(padding: const EdgeInsets.all(12), itemCount: _threadMessageMetadata.length, separatorBuilder: (_, __) => const Divider(), itemBuilder: (context, index) {
                  final item = _threadMessageMetadata[index];
                  final own = item['sender_id'] == _me['id'];
                  return ListTile(leading: Icon(own ? Icons.call_made : Icons.call_received), title: const Text('Message content hidden until secure messaging is verified'), subtitle: Text('${item['created_at'] ?? ''}${own && item['read_at'] != null ? ' · Read' : ''}'));
                }))),
        const SafeArea(top: false, child: Padding(padding: EdgeInsets.all(12), child: Text('Sending is disabled until end-to-end encryption and verified device keys are ready.', textAlign: TextAlign.center))),
      ]);
    }
    if (_messagesLoading && _messageConversations.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_messageError != null && _messageConversations.isEmpty) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [Text(_messageError!, textAlign: TextAlign.center), const SizedBox(height: 12), FilledButton(onPressed: _loadMessages, child: const Text('Retry'))])));
    if (_messageConversations.isEmpty) return RefreshIndicator(onRefresh: _loadMessages, child: ListView(children: const [SizedBox(height: 140), Center(child: Text('No conversations yet.'))]));
    return RefreshIndicator(onRefresh: _loadMessages, child: ListView.separated(padding: const EdgeInsets.fromLTRB(12, 8, 12, 90), itemCount: _messageConversations.length, separatorBuilder: (_, __) => const Divider(height: 1), itemBuilder: (context, index) {
      final item = _messageConversations[index];
      final name = (item['display_name'] ?? 'Testagram member').toString();
      final avatar = (item['avatar_url'] ?? '').toString();
      final unread = (item['unread_count'] as num?)?.toInt() ?? 0;
      return ListTile(leading: CircleAvatar(backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null, child: avatar.startsWith('https://') ? null : Text(name.isEmpty ? 'T' : name.characters.first.toUpperCase())), title: Text(name), subtitle: const Text('Message preview hidden until secure messaging is verified'), trailing: unread > 0 ? Badge(label: Text('$unread')) : const Icon(Icons.chevron_right), onTap: () => _openMessageThread(item));
    }));
  }

  void _openComposer() {
    _composeReturnTab = _tab < 9 ? _tab : 0;
    setState(() => _tab = 9);
  }

  Future<void> _onPublished() async {
    await _load();
    if (mounted) setState(() => _tab = _composeReturnTab);
  }

  Future<bool> _waitForBloggerSync({int maxAttempts = 15}) async {
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final status = await widget.api.getBloggerSyncStatus();
        if (status['syncing'] != true) return status['ready'] == true;
      } catch (_) {
        return false;
      }
      await Future.delayed(const Duration(seconds: 1));
    }
    return false;
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final values = await Future.wait<Map<String, dynamic>>([
        widget.api.getMe(),
        widget.api.getPublicFeed(maxResults: 40),
        widget.api.getFederatedDiscovery(limit: 20).catchError((_) => <String, dynamic>{'posts': <dynamic>[]}),
        widget.api.getFederationSettings().catchError((_) => <String, dynamic>{}),
      ]);
      var meResponse = values[0];
      var feedResponse = values[1];
      final onboarding = meResponse['bloggerOnboarding'];
      final onboardingStatus = onboarding is Map ? (onboarding['status'] ?? '').toString() : '';
      final onboardingError = onboarding is Map ? (onboarding['last_error_code'] ?? '').toString() : '';
      if (onboardingStatus == 'authorization_required') {
        if (!_autoBloggerConnectAttempted && onboardingError.isEmpty) {
          _autoBloggerConnectAttempted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_connectBlogger(automatic: true));
          });
        }
        _blogDiscoveryError = switch (onboardingError) {
          'google_account_mismatch' =>
            'The saved Blogger authorization needs a fresh identity check. Reconnect the Google account that owns your blogs; it can be different from your Testagram sign-in.',
          'google_identity_reverification_failed' =>
            'Testagram could not re-verify the saved Blogger authorization. Reconnect the Google account that owns your Blogger blogs.',
          'blogger_scope_missing' =>
            'Google Blogger permission is missing. Reconnect and approve Blogger access.',
          'refresh_token_missing' =>
            'Google did not provide durable Blogger access. Reconnect and approve the requested permission.',
          _ => 'Blogger authorization needs attention. Reconnect Blogger on the Testagram website.',
        };
      }
      final retryLegacyBloggerGrant = onboardingStatus == 'authorization_required' && onboardingError == 'google_account_mismatch';
      if (const {'connected', 'blogger_setup_required', 'discovery_error'}.contains(onboardingStatus) || retryLegacyBloggerGrant) {
        if (mounted) {
          setState(() {
            _blogDiscoveryLoading = true;
          });
        }
        try {
          final discovery = await widget.api.refreshConnectedBlogs();
          if (discovery['syncQueued'] == true) {
            try {
              await widget.api.syncConnectedBlogs();
            } catch (_) {
              // Blog discovery already queues an incremental sync; keep the feed usable while older Workers roll forward.
            }
          }
          final syncPending = discovery['syncQueued'] == true
              ? !await _waitForBloggerSync()
              : false;
          if (mounted) setState(() => _blogSyncPending = syncPending);
          meResponse = await widget.api.getMe();
          if (meResponse['blogs'] is! List || meResponse['user'] is! Map) {
            throw const BloggerPublishingException('Blogger discovery did not return a verified account and blog list.');
          }
          if (mounted) setState(() => _blogDiscoveryError = null);
          feedResponse = await widget.api.getPublicFeed(maxResults: 40);
        } catch (error) {
          _blogDiscoveryError = error.toString();
        } finally {
          if (mounted) setState(() => _blogDiscoveryLoading = false);
        }
      }
      final user = meResponse['user'];
      final rawBlogs = meResponse['blogs'];
      final feed = feedResponse['feed'];
      final rawEntries = feed is Map ? feed['entry'] : null;
      final rawFederated = values[2]['posts'];
      final federationSettings = values[3];
      List<BloggerVideoPost> videoPosts = const [];
      try {
        videoPosts = (await _videoFeedClient.loadVideoPage(includeFederated: false)).posts;
      } catch (_) {
        // The ordinary feed remains usable when video discovery is unavailable.
      }
      if (user is! Map || rawBlogs is! List || rawEntries is! List) {
        throw const BloggerPublishingException('Main returned an incomplete account or feed response.');
      }
      if (!mounted) return;
      setState(() {
        _me = Map<String, dynamic>.from(user);
        _blogs = rawBlogs.whereType<Map>()
            .where((value) => const {'ADMIN', 'AUTHOR'}.contains((value['role'] ?? '').toString().toUpperCase()))
            .map((value) => Map<String, dynamic>.from(value)).toList();
        _entries = rawEntries.whereType<Map>().map((value) => Map<String, dynamic>.from(value)).toList();
        _federatedPosts = rawFederated is List
            ? rawFederated.whereType<Map>().map((value) => Map<String, dynamic>.from(value)).toList()
            : const [];
        _federationSettings = Map<String, dynamic>.from(federationSettings);
        _videoPosts = videoPosts;
        _offlineFeed = false;
        _error = null;
      });
      final accountId = (user['id'] ?? '').toString();
      try {
        await _offlineFeedCache.save(
          accountId: accountId,
          blogger: _entries,
          federated: _federatedPosts,
          videos: videoPosts.map((post) => {
          'postKey': post.postKey,
          'title': post.title,
          'author': post.author,
          'description': post.description,
          'thumbnailUrl': post.thumbnailUrl,
          'videoUrl': post.videoUrl,
          'origin': post.origin,
          'canonicalUrl': post.canonicalUrl,
          'publishedAt': post.publishedAt,
          'mediaType': post.mediaType,
          }).toList(),
        );
      } catch (_) {
        // A local-storage failure must not discard a successfully loaded feed.
      }
    } catch (error) {
      Map<String, dynamic>? cached;
      try {
        var activeAccountId = (_me['id'] ?? '').toString();
        if (activeAccountId.isEmpty) {
          activeAccountId = (await _offlineFeedCache.readActiveAccountId() ?? '').toString();
        }
        if (activeAccountId.isNotEmpty) {
          cached = await _offlineFeedCache.readLatest(expectedAccountId: activeAccountId);
        }
      } catch (_) {}
      if (cached != null && mounted && _entries.isEmpty && _federatedPosts.isEmpty && _videoPosts.isEmpty) {
        final snapshot = cached;
        final blogger = snapshot['blogger'];
        final federated = snapshot['federated'];
        final videos = snapshot['videos'];
        setState(() {
          _me = {'id': snapshot['accountId']};
          _entries = blogger is List ? blogger.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : const [];
          _federatedPosts = federated is List ? federated.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList() : const [];
          _videoPosts = videos is List ? videos.whereType<Map>().map((row) => BloggerVideoPost(
            postKey: (row['postKey'] ?? '').toString(),
            title: (row['title'] ?? 'Blogger video').toString(),
            author: (row['author'] ?? 'Testagram creator').toString(),
            description: (row['description'] ?? '').toString(),
            thumbnailUrl: row['thumbnailUrl']?.toString(),
            videoUrl: row['videoUrl']?.toString(),
            origin: (row['origin'] ?? 'blogger').toString(),
            canonicalUrl: row['canonicalUrl']?.toString(),
            publishedAt: row['publishedAt']?.toString(),
            mediaType: row['mediaType']?.toString(),
          )).where((post) => post.postKey.isNotEmpty).toList() : const [];
          _offlineFeed = true;
          _error = error.toString();
        });
      } else if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _feedPage(),
      _explorePage(),
      _searchPage(),
      BloggerVideoFeedScreen(api: widget.api, isActive: _tab == 3),
      _notificationsPage(),
      _messagesPage(),
      _accountPage(),
      KnowledgeHubScreen(api: widget.api),
      NativeCurationScreen(api: widget.api),
      _composePage(),
    ];
    final composing = _tab == 9;
    final isVideo = _tab == 3;
    final isKnowledge = _tab == 7;
    final isCuration = _tab == 8;
    return Scaffold(
      appBar: (isVideo || isKnowledge || isCuration) ? null : AppBar(
        leading: composing
            ? IconButton(
                tooltip: 'Back',
                onPressed: () => setState(() => _tab = _composeReturnTab),
                icon: const Icon(Icons.arrow_back_rounded),
              )
            : null,
        title: Text(composing ? 'Create post' : _tab == 7 ? 'Ask the community' : 'testagram'),
        actions: [
          if (!composing && !isKnowledge && !isCuration)
            IconButton(
              tooltip: 'Lists and starter packs',
              onPressed: () => setState(() => _tab = 8),
              icon: const Icon(Icons.group_work_outlined),
            ),
          if (!composing && !isKnowledge && !isCuration)
            IconButton(
              tooltip: 'Ask the community',
              onPressed: () => setState(() => _tab = 7),
              icon: const Icon(Icons.question_answer_outlined),
            ),
          if (!composing && !isKnowledge)
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loading || _exploreLoading || _notificationsLoading
                  ? null
                  : () {
                      if (_tab == 1) {
                        _loadExplore();
                      } else if (_tab == 4) {
                        _loadNotifications();
                      } else if (_tab == 5) {
                        _loadMessages();
                      } else if (_tab == 6) {
                        _refreshAccount();
                      } else if (_tab == 0) {
                        _load();
                      } else if (_tab == 2) {
                        _runSearch();
                      }
                    },
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: IndexedStack(index: _tab, children: pages),
      floatingActionButton: (composing || isKnowledge || isCuration) ? null : FloatingActionButton.extended(
        onPressed: _openComposer,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Post'),
      ),
      bottomNavigationBar: composing ? null : NavigationBar(
        selectedIndex: _tab < 7 ? _tab : 1,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          const NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: 'Explore'),
          const NavigationDestination(icon: Icon(Icons.search_rounded), selectedIcon: Icon(Icons.search_rounded), label: 'Search'),
          const NavigationDestination(icon: Icon(Icons.play_circle_outline_rounded), selectedIcon: Icon(Icons.play_circle_rounded), label: 'Reels'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _unreadNotifications > 0,
              label: Text(_unreadNotifications > 99 ? '99+' : '$_unreadNotifications'),
              child: const Icon(Icons.notifications_none_rounded),
            ),
            selectedIcon: const Icon(Icons.notifications_rounded),
            label: 'Alerts',
          ),
          const NavigationDestination(icon: Icon(Icons.mail_outline_rounded), selectedIcon: Icon(Icons.mail_rounded), label: 'Messages'),
          const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }

  Future<void> _openCommunityEvents() async {
    final api = BackendApi(
      baseUri: widget.api.baseUri,
      getAccessToken: widget.api.getAccessToken,
    );
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CommunityEventsScreen(api: api),
      ));
    } finally {
      api.close();
    }
  }

  void _searchCreator(String username) {
    final query = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (query.isEmpty || _searchLoading) return;
    _searchController.text = query;
    setState(() => _tab = 2);
    unawaited(_runSearch(query));
  }

  Widget _explorePage() {
    if (_exploreLoading && _topics.isEmpty && _suggestions.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_exploreError != null && _topics.isEmpty && _suggestions.isEmpty) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_off_outlined, size: 40),
          const SizedBox(height: 12),
          Text(_exploreError!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: _loadExplore, child: const Text('Retry')),
        ]),
      ));
    }
    return RefreshIndicator(
      onRefresh: _loadExplore,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 90), children: [
        Text('Explore Testagram', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text('Discover real topics and creators from the shared Blueski network.', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 14),
        Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
          onPressed: _openCommunityEvents,
          icon: const Icon(Icons.event_available_outlined),
          label: const Text('Community events'),
        )),
        const SizedBox(height: 22),
        Text('Topics gaining attention', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (_topics.isEmpty) const Text('No public topics are trending yet.'),
        Wrap(spacing: 8, runSpacing: 8, children: _topics.map((topic) {
          final name = (topic['name'] ?? '').toString();
          return ActionChip(
            label: Text('#$name'),
            onPressed: name.isEmpty ? null : () {
              _searchController.text = name;
              setState(() => _tab = 2);
              _runSearch(name);
            },
          );
        }).toList()),
        if (_federatedPosts.isNotEmpty) ...[
          const SizedBox(height: 24),
          Row(children: [
            Expanded(child: Text('Across the Fediverse', style: Theme.of(context).textTheme.titleLarge)),
            Text('${_federatedPosts.length} remote posts', style: Theme.of(context).textTheme.labelSmall),
          ]),
          const SizedBox(height: 8),
          ..._federatedPosts.take(4).map(_federatedPostCard),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: () => launchUrl(Uri.parse('https://blueski.top/#/federation'), mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.public, size: 17), label: const Text('Manage federation'),
          )),
        ],
        const SizedBox(height: 24),
        Text('Creators to discover', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (_suggestions.isEmpty) const Text('No creator suggestions are available yet.'),
        ..._suggestions.map((person) {
          final name = (person['display_name'] ?? person['username'] ?? 'Testagram member').toString();
          final username = (person['username'] ?? '').toString();
          final bio = (person['bio'] ?? '').toString();
          final avatar = (person['avatar_url'] ?? '').toString();
          return Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null,
                child: avatar.startsWith('https://') ? null : Text(name.isNotEmpty ? name.characters.first.toUpperCase() : 'T'),
              ),
              title: Text(name),
              subtitle: Text([if (username.isNotEmpty) '@$username', if (bio.isNotEmpty) bio].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: username.isEmpty ? null : () => _searchCreator(username),
              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
            ),
          );
        }),
      ]),
    );
  }

  Widget _searchPage() {
    final groups = <String, List<Map<String, dynamic>>>{
      'People': _searchRows('people'),
      'Posts': _searchRows('posts'),
      'Fediverse': _searchRows('federatedPosts'),
      'Communities': _searchRows('communities'),
      'Questions': _searchRows('questions'),
      'Answers': _searchRows('answers'),
      'Pages': _searchRows('pages'),
      'Media': _searchRows('media'),
      'Hashtags': _searchRows('hashtags'),
    };
    final populated = groups.entries.where((entry) => entry.value.isNotEmpty).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: TextField(
          controller: _searchController,
          textInputAction: TextInputAction.search,
          onSubmitted: _runSearch,
          decoration: InputDecoration(
            hintText: 'Search people, posts, topics and communities',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: IconButton(
              tooltip: 'Search',
              onPressed: _searchLoading ? null : _runSearch,
              icon: const Icon(Icons.arrow_forward_rounded),
            ),
          ),
        ),
      ),
      if (_searchLoading) const LinearProgressIndicator(),
      if (_searchError != null) Padding(
        padding: const EdgeInsets.all(12),
        child: Text(_searchError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ),
      Expanded(
        child: _searchController.text.trim().isEmpty
            ? const Center(child: Text('Search the shared Testagram network.'))
            : populated.isEmpty && !_searchLoading
                ? const Center(child: Text('No matching results yet.'))
                : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 90), children: [
                    for (final group in populated) Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                            child: Text(group.key, style: Theme.of(context).textTheme.titleMedium),
                          ),
                          ...group.value.take(8).map((item) {
                            final title = (item['display_name'] ?? item['name'] ?? item['title'] ?? item['username'] ?? item['preferred_username'] ?? 'Testagram result').toString();
                            final subtitle = (item['bio'] ?? item['description'] ?? item['content_text'] ?? item['domain'] ?? item['created_at'] ?? '').toString();
                            final avatar = (item['avatar_url'] ?? '').toString();
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null,
                                child: avatar.startsWith('https://') ? null : Text(title.isNotEmpty ? title.characters.first.toUpperCase() : 'T'),
                              ),
                              title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: subtitle.isEmpty ? null : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
                            );
                          }),
                        ]),
                      ),
                    ),
                  ]),
      ),
    ]);
  }

  List<Map<String, dynamic>> _searchRows(String key) {
    final raw = _searchResults[key];
    return raw is List
        ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
        : [];
  }

  Widget _notificationsPage() {
    if (_notificationsLoading && _notifications.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_notificationsError != null && _notifications.isEmpty) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.notifications_off_outlined, size: 40),
          const SizedBox(height: 12),
          Text(_notificationsError!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: _loadNotifications, child: const Text('Retry')),
        ]),
      ));
    }
    if (_notifications.isEmpty) return const Center(child: Text('You are all caught up.'));
    return RefreshIndicator(
      onRefresh: _loadNotifications,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 90),
        itemCount: _notifications.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = _notifications[index];
          final name = (item['display_name'] ?? 'Testagram').toString();
          final rawKind = (item['kind'] ?? 'activity').toString();
          final isBloggerOnboarding = rawKind == 'blogger_onboarding';
          final isBloggerSetup = rawKind == 'blogger_setup_required';
          final kind = isBloggerOnboarding ? 'Set up Blogger'
              : isBloggerSetup ? 'Create your Blogger blog' : rawKind.replaceAll('_', ' ');
          final target = (item['target_key'] ?? item['entity_key'] ?? '').toString();
          final subtitle = isBloggerOnboarding
              ? 'Connect the Google account that owns your Blogger blogs.'
              : isBloggerSetup
                  ? 'No Blogger blog was found. Create one, then return to Testagram; it will connect automatically.'
                  : target;
          final read = item['read_at'] != null;
          final avatar = (item['avatar_url'] ?? '').toString();
          return ListTile(
            tileColor: read ? null : Theme.of(context).colorScheme.primary.withValues(alpha: 0.06),
            leading: CircleAvatar(
              backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null,
              child: avatar.startsWith('https://') ? null : Text(name.isNotEmpty ? name.characters.first.toUpperCase() : 'T'),
            ),
            title: Text('$name · $kind', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: subtitle.isEmpty ? null : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: isBloggerOnboarding || isBloggerSetup
                ? const Icon(Icons.chevron_right_rounded)
                : read ? null : IconButton(
                    tooltip: 'Mark as read',
                    onPressed: () => _markNotificationRead(item),
                    icon: const Icon(Icons.mark_email_read_outlined),
                  ),
            onTap: isBloggerOnboarding || isBloggerSetup
                ? () async {
                    await _markNotificationRead(item);
                    if (isBloggerOnboarding) {
                      await _connectBlogger();
                    } else {
                      await _openBloggerSetup();
                    }
                  }
                : () => _markNotificationRead(item),
          );
        },
      ),
    );
  }

  Widget _feedPage() {
    if (_loading && _entries.isEmpty && _videoPosts.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null && _entries.isEmpty) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_off_outlined, size: 42),
          const SizedBox(height: 12),
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: _load, child: const Text('Retry')),
        ]),
      ));
    }
    final mixed = _mixedFeedEntries;
    final accountId = (_me['id'] ?? _me['user_id'] ?? '').toString();
    final privateProfile = _me['isPrivate'] == true || _me['is_private'] == true;
    const storageOffset = 1;
    final offlineOffset = _offlineFeed ? 1 : 0;
    final syncOffset = _blogSyncPending ? 1 : 0;
    final errorOffset = _error != null ? 1 : 0;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: 1 + storageOffset + offlineOffset + syncOffset + errorOffset + mixed.length + (mixed.isEmpty ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: StoriesStrip(
                api: widget.api,
                accountUserId: accountId,
                privateProfile: privateProfile,
              ),
            );
          }
          if (index == 1) {
            return ListTile(
              leading: const Icon(Icons.offline_pin_outlined),
              title: const Text('Offline storage · up to 2 GiB'),
              subtitle: const Text('Save public photos, videos and audio for offline use.'),
              trailing: IconButton(
                tooltip: 'Manage offline storage',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => OfflineStorageScreen(store: _offlineContentStore),
                )),
              ),
            );
          }
          if (_offlineFeed && index == 1 + storageOffset) {
            return const ListTile(
              leading: Icon(Icons.cloud_off_outlined),
              title: Text('Offline · showing your saved feed'),
              subtitle: Text('Posts are read-only until you reconnect. Video playback may require internet.'),
            );
          }
          if (_blogSyncPending && index == 1 + storageOffset + offlineOffset) {
            return const ListTile(
              leading: Icon(Icons.sync, color: Colors.orange),
              title: Text('Blogger posts are still syncing'),
              subtitle: Text('Your feed will update when the first posts finish indexing.'),
            );
          }
          if (_error != null && index == 1 + storageOffset + offlineOffset + syncOffset) {
            return ListTile(
              leading: const Icon(Icons.cloud_off_outlined),
              title: const Text('Live feed refresh failed'),
              subtitle: Text(_error!, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                tooltip: 'Retry feed refresh',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            );
          }
          if (mixed.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Text(_blogSyncPending
                  ? 'Your Blogger posts are still syncing. Testagram will show them as soon as indexing finishes.'
                  : 'No public posts yet. Follow creators on Testagram or the Fediverse to build your world feed.'),
            );
          }
          final item = mixed[index - 1 - storageOffset - offlineOffset - syncOffset - errorOffset];
          if (item['_source'] == 'video' && item['_videoPost'] is BloggerVideoPost) {
            return _mixedVideoPostCard(item['_videoPost'] as BloggerVideoPost);
          }
          return item['_source'] == 'federation' ? _federatedPostCard(item) : _postCard(item);
        },
      ),
    );
  }

  List<Map<String, dynamic>> get _mixedFeedEntries {
    String atom(Map? value) => (value?['\$t'] ?? '').toString();
    final local = _entries.map((entry) {
      final published = atom(entry['published'] is Map ? entry['published'] as Map : null);
      return <String, dynamic>{...entry, '_source': 'blogger', '_publishedAt': published};
    });
    final remote = _federatedPosts.map((entry) => <String, dynamic>{
      ...entry, '_source': 'federation', '_publishedAt': (entry['published'] ?? '').toString(),
    });
    final known = <String>{};
    for (final row in [...local, ...remote]) {
      final links = row['link'];
      if (links is List) {
        for (final link in links.whereType<Map>()) {
          final href = (link['href'] ?? '').toString();
          if (href.isNotEmpty) known.add(href);
        }
      }
      final remoteId = (row['objectId'] ?? row['id'] ?? '').toString();
      if (remoteId.isNotEmpty) known.add(remoteId);
    }
    final videos = _videoPosts.where((post) => known.add(post.postKey)).map((post) => <String, dynamic>{
      '_source': 'video',
      '_videoPost': post,
      '_publishedAt': post.publishedAt ?? '',
    });
    final result = [...local, ...remote, ...videos];
    result.sort((a, b) {
      final left = DateTime.tryParse((a['_publishedAt'] ?? '').toString())?.millisecondsSinceEpoch ?? 0;
      final right = DateTime.tryParse((b['_publishedAt'] ?? '').toString())?.millisecondsSinceEpoch ?? 0;
      return right.compareTo(left);
    });
    return result;
  }

  bool _isSafeFederationUri(Uri? uri) {
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty ||
        uri.hasFragment || (uri.hasPort && uri.port != 443)) { return false; }
    final host = uri.host.toLowerCase();
    if (host.isEmpty || !host.contains('.') || host.endsWith('.') ||
        host == 'localhost' || host.endsWith('.localhost') ||
        host.endsWith('.local') || host.endsWith('.internal') ||
        host.endsWith('.test') || host.endsWith('.invalid') ||
        host.endsWith('.onion')) { return false; }
    if (RegExp(r'^\\d{1,3}(\\.\\d{1,3}){3}$').hasMatch(host) ||
        host.contains(':') || host.startsWith('[')) { return false; }
    return true;
  }

  Widget _federatedPostCard(Map<String, dynamic> post) {
    var liked = post['liked'] == true;
    var boosted = post['boosted'] == true;
    var likeCount = int.tryParse((post['likes'] ?? 0).toString()) ?? 0;
    var busy = false;
    return StatefulBuilder(builder: (context, setCardState) {
      final actorUrl = (post['actorUrl'] ?? '').toString();
      final actor = Uri.tryParse(actorUrl);
      final safeActor = _isSafeFederationUri(actor);
      final author = (post['author'] ?? post['handle'] ?? 'Fediverse member').toString();
      final handle = (post['handle'] ?? '').toString();
      final title = (post['title'] ?? '').toString();
      final postUrl = (post['url'] ?? '').toString();
      final postUri = Uri.tryParse(postUrl);
      final objectId = (post['objectId'] ?? '').toString();
      final objectUri = Uri.tryParse(objectId);
      final safeObject = _isSafeFederationUri(objectUri);
      final attachments = post['attachments'] is List
          ? (post['attachments'] as List).whereType<Map>().map((value) => Map<String, dynamic>.from(value)).toList()
          : <Map<String, dynamic>>[];
      Future<void> interact(String type, bool active) async {
        if (busy || objectId.isEmpty) return;
        setCardState(() => busy = true);
        try {
          await widget.api.setFederatedInteraction(objectId: objectId, type: type, active: active);
          setCardState(() {
            if (type == 'Like') {
              liked = active;
              likeCount = (likeCount + (active ? 1 : -1)).clamp(0, 1 << 30).toInt();
            } else {
              boosted = active;
            }
          });
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(this.context).showSnackBar(
              SnackBar(content: Text('Federated action failed: $error')),
            );
          }
        } finally {
          setCardState(() => busy = false);
        }
      }
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const CircleAvatar(child: Icon(Icons.public_rounded, size: 18)),
              const SizedBox(width: 9),
              Expanded(child: InkWell(
                onTap: safeActor ? () => _showFederatedProfile(post) : null,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(author, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(handle, style: Theme.of(context).textTheme.labelSmall),
                ]),
              )),
              const Chip(label: Text('Fediverse')),
            ]),
            const SizedBox(height: 10),
            if (title.isNotEmpty) Text(title, style: Theme.of(context).textTheme.bodyLarge),
            for (final attachment in attachments.take(4)) _federatedAttachment(attachment),
            const Divider(height: 20),
            Wrap(spacing: 4, children: [
              TextButton.icon(
                onPressed: busy || objectId.isEmpty ? null : () => interact('Like', !liked),
                icon: Icon(liked ? Icons.favorite : Icons.favorite_border, size: 18),
                label: Text('Like $likeCount'),
              ),
              TextButton.icon(
                onPressed: busy || objectId.isEmpty ? null : () => interact('Announce', !boosted),
                icon: Icon(boosted ? Icons.repeat_on : Icons.repeat, size: 18),
                label: Text(boosted ? 'Boosted' : 'Boost'),
              ),
              TextButton.icon(
                onPressed: safeObject ? () => _replyToFederatedPost(post) : null,
                icon: const Icon(Icons.reply_rounded, size: 18),
                label: Text('Reply ${post['replies'] ?? 0}'),
              ),
              TextButton(onPressed: safeActor ? () => _showFederatedProfile(post) : null, child: const Text('Profile')),
              if (!_offlineFeed && attachments.any((item) =>
                  (item['mediaType'] ?? '').toString().startsWith('image/') ||
                  (item['mediaType'] ?? '').toString().startsWith('video/') ||
                  (item['mediaType'] ?? '').toString().startsWith('audio/')))
                TextButton.icon(
                  onPressed: () => _savePublicMediaUrls(attachments
                    .where((item) => (item['mediaType'] ?? '').toString().startsWith('image/') ||
                        (item['mediaType'] ?? '').toString().startsWith('video/') ||
                        (item['mediaType'] ?? '').toString().startsWith('audio/'))
                    .map((item) => (item['url'] ?? '').toString()).toList()),
                  icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                  label: const Text('Save media offline'),
                ),
              TextButton.icon(
                onPressed: _isSafeFederationUri(postUri) ? () => launchUrl(postUri!, mode: LaunchMode.externalApplication) : null,
                icon: const Icon(Icons.open_in_new_rounded, size: 16), label: const Text('Original'),
              ),
            ]),
          ]),
        ),
      );
    });
  }

  Widget _federatedAttachment(Map<String, dynamic> attachment) {
    final url = (attachment['url'] ?? '').toString();
    final uri = Uri.tryParse(url);
    if (!_isSafeFederationUri(uri)) return const SizedBox.shrink();
    final type = (attachment['type'] ?? '').toString().toLowerCase();
    final mime = (attachment['mediaType'] ?? '').toString().toLowerCase();
    if (type == 'image' || mime.startsWith('image/')) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(
          url, width: double.infinity, fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox(height: 90, child: Center(child: Icon(Icons.broken_image_outlined))),
        )),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: () => launchUrl(uri!, mode: LaunchMode.externalApplication),
        icon: Icon(mime.startsWith('video/') ? Icons.play_circle_outline : Icons.attach_file),
        label: Text('Open original ${type.isEmpty ? 'media' : type} attachment'),
      ),
    );
  }

  Future<void> _replyToFederatedPost(Map<String, dynamic> post) async {
    final objectId = (post['objectId'] ?? '').toString();
    final objectUri = Uri.tryParse(objectId);
    if (objectUri == null || !_isSafeFederationUri(objectUri)) return;
    final controller = TextEditingController();
    final messenger = ScaffoldMessenger.maybeOf(context);
    var sending = false;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, refreshSheet) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Reply to Fediverse post', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  TextField(
                    controller: controller,
                    onChanged: (_) => refreshSheet(() {}),
                    maxLength: 5000,
                    minLines: 2,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      hintText: 'Write a public reply…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: sending || controller.text.trim().isEmpty ? null : () async {
                        refreshSheet(() => sending = true);
                        try {
                          await widget.api.replyToFederatedPost(
                            objectId: objectUri.toString(),
                            content: controller.text,
                          );
                          if (!mounted) return;
                          setState(() {
                            final count = int.tryParse((post['replies'] ?? 0).toString()) ?? 0;
                            post['replies'] = count + 1;
                          });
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
                              SnackBar(content: Text('Reply failed: $error')),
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

  Future<void> _showFederatedProfile(Map<String, dynamic> post) async {
    final actorUrl = (post['actorUrl'] ?? '').toString();
    final uri = Uri.tryParse(actorUrl);
    if (!_isSafeFederationUri(uri)) return;
    final actorPosts = _federatedPosts.where((item) => item['actorUrl'] == actorUrl).toList();
    var busy = false;
    var following = post['personalized'] == true;
    var followPending = post['follow_pending'] == true;
    String? message;
    String? error;
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(builder: (context, setSheetState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((post['author'] ?? post['handle'] ?? 'Fediverse member').toString(), style: Theme.of(context).textTheme.titleLarge),
            Text((post['handle'] ?? uri!.host).toString(), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 6),
            SelectableText(actorUrl, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: busy ? null : () async {
                final follow = !(following || followPending);
                setSheetState(() { busy = true; error = null; message = null; });
                try {
                  final result = await widget.api.setFederatedFollow(
                    actorUrl: actorUrl,
                    following: follow,
                  );
                  setSheetState(() {
                    following = result['following'] == true;
                    followPending = follow && result['pending'] == true;
                    message = followPending
                        ? 'Follow request sent; the remote server must accept it.'
                        : following ? 'You follow this remote actor.' : 'Remote follow removed.';
                  });
                } catch (e) {
                  setSheetState(() => error = e.toString());
                } finally {
                  setSheetState(() => busy = false);
                }
              },
              icon: Icon(following ? Icons.person_remove_alt_1_rounded : Icons.person_add_alt_1_rounded),
              label: Text(busy ? 'Updating…' : followPending ? 'Requested · Cancel' : following ? 'Following · Unfollow' : 'Follow on Fediverse'),
            ),
            if (message != null) Text(message!, style: TextStyle(color: Theme.of(context).colorScheme.primary)),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 8),
            Text('Recent public posts · ${actorPosts.length}', style: Theme.of(context).textTheme.titleMedium),
            ...actorPosts.take(4).map((item) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text((item['title'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text((item['published'] ?? '').toString()),
              onTap: () {
                final url = Uri.tryParse((item['url'] ?? '').toString());
                if (url != null && url.scheme == 'https') launchUrl(url, mode: LaunchMode.externalApplication);
              },
            )),
            TextButton(onPressed: () => launchUrl(uri!, mode: LaunchMode.externalApplication), child: const Text('Open canonical remote profile ↗')),
          ]),
        ),
      )),
    );
  }

  Future<void> _savePublicMediaUrls(List<String> urls) async {
    final accountId = (_me['id'] ?? '').toString();
    if (accountId.isEmpty) return;
    final safe = urls.map((value) => value.trim()).where((value) {
      final uri = Uri.tryParse(value);
      return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
          uri.userInfo.isEmpty && !uri.hasFragment && !uri.hasPort;
    }).toSet().take(4).toList();
    if (safe.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No downloadable public media was found in this post.')),
      );
      return;
    }
    try {
      for (final url in safe) {
        await _offlineContentStore.savePublicMedia(accountId: accountId, url: url);
      }
      final used = await _offlineContentStore.usedBytes();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Saved post media offline · ${(used / (1024 * 1024)).toStringAsFixed(1)} MiB of 2 GiB used'),
        ));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save post media: $error')),
        );
      }
    }
  }

  Future<void> _saveVideoForOffline(BloggerVideoPost post) async {
    final accountId = (_me['id'] ?? '').toString();
    if (accountId.isEmpty) return;
    final candidates = <String>[
      if (post.videoUrl != null) post.videoUrl!,
      if (post.thumbnailUrl != null) post.thumbnailUrl!,
    ].where((url) => Uri.tryParse(url)?.scheme == 'https').toList();
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This provider does not expose downloadable media. Save the post text instead.')),
      );
      return;
    }
    setState(() => _savingOfflineMedia.add(post.postKey));
    try {
      String? playablePath;
      for (final url in candidates) {
        final path = await _offlineContentStore.savePublicMedia(accountId: accountId, url: url);
        if (url == post.videoUrl && path.isNotEmpty) playablePath = path;
      }
      final used = await _offlineContentStore.usedBytes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Saved for offline use · ${(used / (1024 * 1024)).toStringAsFixed(1)} MiB of 2 GiB used'),
        action: playablePath == null ? null : SnackBarAction(
          label: 'Play',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => OfflineMediaPlayerScreen(filePath: playablePath!, title: post.title),
          )),
        ),
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save this media: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingOfflineMedia.remove(post.postKey));
    }
  }

  Widget _mixedVideoPostCard(BloggerVideoPost post) {
    final thumbnail = post.thumbnailUrl;
    final canOpen = post.isFederated
        ? (post.videoUrl?.isNotEmpty ?? false)
        : (!_offlineFeed && post.postKey.isNotEmpty);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.play_arrow_rounded)),
          title: Text(post.author, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(post.publishedAt == null || post.publishedAt!.isEmpty
              ? 'Video post' : post.publishedAt!.substring(0, post.publishedAt!.length > 10 ? 10 : post.publishedAt!.length)),
          trailing: const Chip(label: Text('Video')),
        ),
        if (thumbnail != null && Uri.tryParse(thumbnail)?.scheme == 'https')
          Image.network(thumbnail, width: double.infinity, height: 190, fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const SizedBox(height: 110, child: Center(child: Icon(Icons.videocam_outlined, size: 42))))
        else
          const SizedBox(height: 110, child: Center(child: Icon(Icons.videocam_outlined, size: 42))),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(post.title, style: Theme.of(context).textTheme.titleMedium),
            if (post.description.isNotEmpty) Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(post.description, maxLines: 3, overflow: TextOverflow.ellipsis),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              children: [
                TextButton.icon(
                  onPressed: _offlineFeed || _savingOfflineMedia.contains(post.postKey)
                      ? null : () => _saveVideoForOffline(post),
                  icon: _savingOfflineMedia.contains(post.postKey)
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.download_for_offline_outlined),
                  label: Text(_savingOfflineMedia.contains(post.postKey) ? 'Saving…' : (post.videoUrl == null ? 'Save preview' : 'Save offline')),
                ),
                TextButton.icon(
                onPressed: !canOpen ? null : () async {
                  if (_offlineFeed) {
                    final accountId = (_me['id'] ?? '').toString();
                    final path = await _offlineContentStore.findSavedPath(
                      accountId: accountId, url: post.videoUrl ?? '',
                    );
                    if (!mounted) return;
                    if (path == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('This video was not saved for offline playback.')),
                      );
                      return;
                    }
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
                      OfflineMediaPlayerScreen(filePath: path, title: post.title)));
                  } else if (post.isFederated) {
                    final uri = Uri.tryParse(post.videoUrl ?? '');
                    if (uri != null && uri.scheme == 'https') {
                      unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
                    }
                  } else {
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
                      BloggerVideoPlayerScreen(api: widget.api, postKey: post.postKey,
                        title: post.title, author: post.author, description: post.description,
                        thumbnailUrl: post.thumbnailUrl)));
                  }
                },
                icon: const Icon(Icons.play_circle_outline_rounded),
                label: Text(_offlineFeed && !post.isFederated ? 'Provider video · online only' : (_offlineFeed ? 'Play saved video' : 'Play video')),
              ),
              ],
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _postCard(Map<String, dynamic> entry) {
    String atom(Map? value) => (value?['\$t'] ?? '').toString();
    final title = atom(entry['title'] is Map ? entry['title'] as Map : null);
    final content = atom(entry['content'] is Map ? entry['content'] as Map : null);
    final authorRows = entry['author'];
    final author = authorRows is List && authorRows.isNotEmpty && authorRows.first is Map
        ? atom((authorRows.first as Map)['name'] is Map ? (authorRows.first as Map)['name'] as Map : null)
        : 'Testagram member';
    final published = atom(entry['published'] is Map ? entry['published'] as Map : null);
    final linkRows = entry['link'];
    final postUrl = linkRows is List
        ? linkRows.whereType<Map>().where((item) => item['rel'] == 'alternate').map((item) => item['href']?.toString() ?? '').firstWhere((value) => value.isNotEmpty, orElse: () => '')
        : '';
    final iframe = RegExp(r"""<iframe\b[^>]*src=["']([^"']+)["']""", caseSensitive: false).firstMatch(content)?.group(1);
    final image = RegExp(r"""<img\b[^>]*src=["']([^"']+)["']""", caseSensitive: false).firstMatch(content)?.group(1);
    final video = RegExp(r"""<video\b[^>]*src=["']([^"']+)["']""", caseSensitive: false).firstMatch(content)?.group(1);
    final plain = content.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final postUri = postUrl.isEmpty ? null : Uri.tryParse(postUrl);
    final safePostUrl = postUri != null && postUri.scheme == 'https' ? postUrl : '';
    final iframeUri = iframe == null ? null : Uri.tryParse(iframe);
    final safeIframeUrl = iframeUri != null && iframeUri.scheme == 'https' &&
        (iframeUri.host == 'www.blogger.com' || iframeUri.host == 'www.youtube-nocookie.com') ? iframe : null;
    final isBloggerNativeVideo = iframeUri != null && iframeUri.scheme == 'https' &&
        iframeUri.host.toLowerCase() == 'www.blogger.com' &&
        iframeUri.path == '/video.g' &&
        iframeUri.queryParametersAll['token']?.length == 1 &&
        (iframeUri.queryParameters['token'] ?? '').length >= 8;
    final videoUri = video == null ? null : Uri.tryParse(video);
    final isBloggerDirectVideo = video != null && videoUri != null &&
        BloggerFeedVideoPlayer.isTrustedBloggerMediaUrl(video);
    final safeVideo = video != null && videoUri != null &&
        videoUri.scheme == 'https' &&
        (BloggerFeedVideoPlayer.isTrustedBloggerMediaUrl(video) ||
         videoUri.host == 'googlevideo.com' ||
         videoUri.host.endsWith('.googlevideo.com')) ? video : null;
    final imageUri = image == null ? null : Uri.tryParse(image);
    final safeImage = imageUri != null && imageUri.scheme == 'https' &&
        (imageUri.host == 'blogger.googleusercontent.com' ||
         imageUri.host.endsWith('.blogger.googleusercontent.com') ||
         imageUri.host == 'bp.blogspot.com' ||
         imageUri.host.endsWith('.bp.blogspot.com')) ? image : null;
    final allImages = RegExp(r"""<img\b[^>]*src=["']([^"']+)["']""", caseSensitive: false)
        .allMatches(content).map((match) => match.group(1) ?? '').where((url) => url.isNotEmpty).toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const CircleAvatar(radius: 17, child: Icon(Icons.person, size: 18)),
            const SizedBox(width: 9),
            Expanded(child: Text(author, style: const TextStyle(fontWeight: FontWeight.w700))),
            Text(published.length >= 10 ? published.substring(0, 10) : published,
                style: Theme.of(context).textTheme.labelSmall),
          ]),
          const SizedBox(height: 12),
          if (title.isNotEmpty) Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          if (iframe != null && isBloggerNativeVideo && !kIsWeb) ...[
            const SizedBox(height: 10),
            BloggerNativeVideoPlayer(key: ValueKey(iframe), url: iframe),
          ] else if (safeIframeUrl != null) ...[
            const SizedBox(height: 10),
            _mediaLink(safeIframeUrl, 'Open video'),
          ] else if (safeVideo != null && isBloggerDirectVideo) ...[
            const SizedBox(height: 10),
            BloggerFeedVideoPlayer(key: ValueKey(safeVideo), url: safeVideo),
          ] else if (safeVideo != null) ...[
            const SizedBox(height: 10),
            _mediaLink(safeVideo, 'Open video'),
          ] else if (safeImage != null) ...[
            const SizedBox(height: 10),
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(safeImage, width: double.infinity, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox(height: 100, child: Center(child: Icon(Icons.broken_image_outlined))))),
          ],
          if (plain.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(plain.length > 500 ? '${plain.substring(0, 500)}…' : plain),
          ],
          if ((safeVideo != null || safeImage != null || allImages.isNotEmpty) && !_offlineFeed)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _savePublicMediaUrls([
                  if (safeVideo != null) safeVideo,
                  if (safeImage != null) safeImage,
                  ...allImages,
                ]),
                icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                label: const Text('Save media offline'),
              ),
            ),
          if (safePostUrl.isNotEmpty) Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => launchUrl(Uri.parse(safePostUrl), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Open post'),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _mediaLink(String url, String label) => OutlinedButton.icon(
    onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    icon: const Icon(Icons.play_circle_outline),
    label: Text(label),
  );

  Widget _composePage() => _MainBloggerComposer(
    ownerId: (_me['id'] ?? 'unknown').toString(),
    blogs: _blogs,
    onRefreshBlogs: _refreshBlogs,
    onPublished: _onPublished,
    api: widget.api,
  );

  Future<void> _pollBloggerFeedSync() async {
    if (!mounted || _tab != 0 || _blogSyncStatusChecking || DateTime.now().isBefore(_blogSyncPollRetryAfter)) return;
    _blogSyncStatusChecking = true;
    try {
      final status = await widget.api.getPublicBloggerFeedRevision();
      _blogSyncPollFailures = 0;
      _blogSyncPollRetryAfter = DateTime.fromMillisecondsSinceEpoch(0);
      final marker = (status['revision'] as num?)?.toInt().toString() ?? '0';
      final needsFeedRefresh = marker != _lastBloggerSyncMarker;
      final needsVideoRefresh = marker != _lastBloggerVideoSyncMarker;
      if (!needsFeedRefresh && !needsVideoRefresh) return;

      Map<String, dynamic>? feedResponse;
      List<BloggerVideoPost>? refreshedVideos;
      if (needsFeedRefresh) {
        try {
          feedResponse = await widget.api.getPublicFeed(maxResults: 40);
        } catch (_) {
          // Keep the previous timeline and retry this revision on the next poll.
        }
      }
      if (needsVideoRefresh) {
        try {
          refreshedVideos = (await _videoFeedClient.loadVideoPage()).posts;
        } catch (_) {
          // A text/photo refresh must not depend on video-feed availability.
        }
      }
      final feed = feedResponse?['feed'];
      final rawEntries = feed is Map ? feed['entry'] : null;
      if (!mounted) return;
      if (feedResponse != null || refreshedVideos != null) {
        setState(() {
          if (rawEntries is List) {
            _entries = rawEntries.whereType<Map>()
                .map((value) => Map<String, dynamic>.from(value)).toList();
          }
          if (refreshedVideos != null) _videoPosts = refreshedVideos;
        });
      }
      if (feedResponse != null) _lastBloggerSyncMarker = marker;
      if (refreshedVideos != null) _lastBloggerVideoSyncMarker = marker;
    } catch (_) {
      // Back off during outages so every open client does not retry in lockstep.
      if (_blogSyncPollFailures < 4) _blogSyncPollFailures++;
      final retrySeconds = _blogSyncPollFailures == 1 ? 60 : _blogSyncPollFailures == 2 ? 120 : _blogSyncPollFailures == 3 ? 240 : 300;
      _blogSyncPollRetryAfter = DateTime.now().add(Duration(seconds: retrySeconds));
    } finally {
      _blogSyncStatusChecking = false;
    }
  }

  Future<void> _refreshBlogs() async {
    if (mounted) {
      setState(() {
        _blogDiscoveryLoading = true;
      });
    }
    try {
      final discovery = await widget.api.refreshConnectedBlogs();
      if (discovery['syncQueued'] == true) {
        try {
          await widget.api.syncConnectedBlogs();
        } catch (_) {
          // Blog discovery already queues an incremental sync; keep the feed usable while older Workers roll forward.
        }
      }
      final syncPending = discovery['syncQueued'] == true
          ? !await _waitForBloggerSync()
          : false;
      if (mounted) setState(() => _blogSyncPending = syncPending);
      final response = await widget.api.getMe();
      final raw = response['blogs'];
      if (raw is List && mounted) {
        setState(() => _blogs = raw.whereType<Map>()
            .where((value) => const {'ADMIN', 'AUTHOR'}.contains((value['role'] ?? '').toString().toUpperCase()))
            .map((value) => Map<String, dynamic>.from(value)).toList());
      }
      try {
        final feedResponse = await widget.api.getPublicFeed(maxResults: 40);
        final rawFeed = feedResponse['feed'];
        final rawEntries = rawFeed is Map ? rawFeed['entry'] : null;
        if (rawEntries is List && mounted) {
          setState(() => _entries = rawEntries.whereType<Map>()
              .map((value) => Map<String, dynamic>.from(value)).toList());
        }
      } catch (_) { /* Keep the existing timeline if the feed refresh is temporarily unavailable. */ }
    } catch (error) {
      if (mounted) setState(() => _blogDiscoveryError = error.toString());
      rethrow;
    } finally {
      if (mounted) setState(() => _blogDiscoveryLoading = false);
    }
  }

  Future<void> _refreshAccount() async {
    final response = await widget.api.getMe();
    final user = response['user'];
    final rawBlogs = response['blogs'];
    if (!mounted || user is! Map || rawBlogs is! List) return;
    setState(() {
      _me = Map<String, dynamic>.from(user);
      _blogs = rawBlogs.whereType<Map>()
          .where((value) => const {'ADMIN', 'AUTHOR'}.contains((value['role'] ?? '').toString().toUpperCase()))
          .map((value) => Map<String, dynamic>.from(value)).toList();
    });
  }

  Widget _accountPage() {
    final email = (_me['email'] ?? '').toString();
    final name = (_me['displayName'] ?? _me['display_name'] ?? '').toString();
    final customAvatar = (_me['customAvatarUrl'] ?? '').toString().trim();
    final avatar = customAvatar.isNotEmpty ? customAvatar : (_me['avatarUrl'] ?? '').toString();
    return ListView(padding: const EdgeInsets.all(18), children: [
      Center(child: CircleAvatar(
        radius: 38,
        backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null,
        child: avatar.startsWith('https://') ? null : Text(name.isNotEmpty ? name.characters.first.toUpperCase() : 'T', style: const TextStyle(fontSize: 24)),
      )),
      const SizedBox(height: 12),
      Text(name.isEmpty ? 'Testagram account' : name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      Text(email, textAlign: TextAlign.center),
      const SizedBox(height: 20),
      ProfileAvatarStudio(
        api: widget.api,
        user: _me,
        blogs: _blogs,
        onSaved: _refreshAccount,
      ),
      const SizedBox(height: 20),
      if ((_me['id'] ?? _me['user_id'] ?? '').toString().isNotEmpty)
        MutePreferencesCard(
          api: widget.api,
          currentUserId: (_me['id'] ?? _me['user_id']).toString(),
        ),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          leading: const Icon(Icons.public_rounded),
          title: const Text('Fediverse identity'),
          subtitle: Text((_federationSettings['enabled'] == true)
              ? (_federationSettings['webfingerHandle'] ?? _federationSettings['actorUrl'] ?? 'ActivityPub identity enabled').toString()
              : 'Connect your Testagram profile to Mastodon, Misskey and other ActivityPub servers.'),
          trailing: const Icon(Icons.open_in_new_rounded),
          onTap: () => launchUrl(Uri.parse('https://blueski.top/#/federation'), mode: LaunchMode.externalApplication),
        ),
      ),
      const SizedBox(height: 20),
      Text('Your connected Blogger blogs', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (_blogDiscoveryLoading) const ListTile(
        leading: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
        title: Text('Checking your existing Blogger blogs…'),
        subtitle: Text('Testagram is syncing every blog this Google account can publish to.'),
      ),
      if (_blogSyncPending) const ListTile(
        leading: Icon(Icons.sync, color: Colors.orange),
        title: Text('Your Blogger posts are still syncing'),
        subtitle: Text('Your connected blogs are saved. Testagram will show their published posts as soon as indexing finishes.'),
      ),
      if (_blogDiscoveryError != null) ListTile(
        leading: const Icon(Icons.cloud_off_outlined),
        title: const Text('Blogger discovery needs attention'),
        subtitle: Text(_blogDiscoveryError!),
      ),
      if (_blogs.isEmpty && !_blogDiscoveryLoading && _blogDiscoveryError == null) const Text('No writable Blogger blogs have been discovered yet. Check your existing blogs before creating another one.'),
      ..._blogs.map((blog) => ListTile(
        leading: const Icon(Icons.article_outlined),
        title: Text((blog['name'] ?? 'Blogger blog').toString()),
        subtitle: Text((blog['url'] ?? '').toString()),
        trailing: const Icon(Icons.verified_user_outlined),
      )),
      if (_blogs.isEmpty && !_blogDiscoveryLoading)
        OutlinedButton.icon(
          onPressed: _bloggerConnectBusy ? null : () => _connectBlogger(),
          icon: const Icon(Icons.link),
          label: Text(_bloggerConnectBusy ? 'Connecting Blogger…' : 'Connect Blogger securely'),
        ),
      if (_blogs.isEmpty && !_blogDiscoveryLoading)
        OutlinedButton.icon(
          onPressed: _openBloggerSetup,
          icon: const Icon(Icons.open_in_new_rounded),
          label: const Text('Create or open Blogger'),
        ),
      OutlinedButton.icon(onPressed: _refreshBlogs, icon: const Icon(Icons.sync), label: const Text('Refresh connected blogs')),
      const SizedBox(height: 20),
      FilledButton.tonalIcon(onPressed: () async { await _offlineFeedCache.clearLatest(); await widget.onSignOut(); }, icon: const Icon(Icons.logout), label: const Text('Sign out')),
    ]);
  }
}

class _MainBloggerComposer extends StatefulWidget {
  const _MainBloggerComposer({
    required this.ownerId,
    required this.blogs,
    required this.api,
    required this.onRefreshBlogs,
    required this.onPublished,
  });
  final String ownerId;
  final List<Map<String, dynamic>> blogs;
  final MainBloggerApi api;
  final Future<void> Function() onRefreshBlogs;
  final Future<void> Function() onPublished;

  @override
  State<_MainBloggerComposer> createState() => _MainBloggerComposerState();
}

class _MainBloggerComposerState extends State<_MainBloggerComposer>
    with WidgetsBindingObserver {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  final _title = TextEditingController();
  final _caption = TextEditingController();
  String? _blogId;
  final List<XFile> _selectedImages = <XFile>[];
  XFile? _selectedVideo;
  Map<String, dynamic>? _pendingDraft;
  List<Map<String, dynamic>>? _verifiedMedia;
  bool _busy = false;
  bool _publishInDoubt = false;
  String? _publishIdempotencyKey;
  int? _pendingProviderFailureStatus;
  String? _pendingProviderFailureAttemptId;
  String? _draftSessionIdempotencyKey;
  String? _error;
  String? _notice;
  int _restoredExpectedMediaCount = 0;
  bool _restoreAttempted = false;
  bool _awaitingBloggerEditorReturn = false;
  bool _syncAfterBusyOperation = false;

  String get _storageKey => 'testagram_blogger_composer_${widget.ownerId}';
  bool get _hasSelectedMedia =>
      _selectedImages.isNotEmpty || _selectedVideo != null || _restoredExpectedMediaCount > 0;
  XFile? get _draftSeedFile => _selectedImages.isNotEmpty ? _selectedImages.first : _selectedVideo;
  String get _draftMediaType => _selectedImages.isNotEmpty ? 'image' : 'video';
  int get _expectedMediaCount => _restoredExpectedMediaCount > 0
      ? _restoredExpectedMediaCount
      : _selectedImages.length + (_selectedVideo == null ? 0 : 1);

  @override
  void didUpdateWidget(covariant _MainBloggerComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_blogId == null && widget.blogs.isNotEmpty) {
      _blogId = widget.blogs.first['blog_id']?.toString();
    }
    if (oldWidget.blogs.isEmpty && widget.blogs.isNotEmpty && !_restoreAttempted) {
      unawaited(_restorePendingDraft());
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.blogs.isNotEmpty) {
      _blogId = widget.blogs.first['blog_id']?.toString();
    }
    unawaited(_restorePendingDraft());
  }

  Future<void> _persistDraftState({bool requiredForPublish = false}) async {
    if (_draftSessionIdempotencyKey == null &&
        _pendingDraft == null &&
        _publishIdempotencyKey == null) {
      return;
    }
    try {
      await _storage.write(
        key: _storageKey,
        value: jsonEncode({
          'blogId': _blogId,
          'postId': (_pendingDraft?['postId'] ?? '').toString(),
          'uploadId': (_pendingDraft?['uploadId'] ?? '').toString(),
          'provider': (_pendingDraft?['provider'] ?? '').toString(),
          'uploadStatus': (_pendingDraft?['uploadStatus'] ?? '').toString(),
          'sessionKey': _draftSessionIdempotencyKey,
          'publishKey': _publishIdempotencyKey,
          'providerFailureStatus': _pendingProviderFailureStatus,
          'providerFailureAttemptId': _pendingProviderFailureAttemptId,
          'expectedMediaCount': _expectedMediaCount,
          'title': _title.text,
          'caption': _caption.text,
          'publishInDoubt': _publishInDoubt,
        }),
      );
    } catch (_) {
      // A publishing operation must not start unless its recovery key and exact
      // composer payload have been saved. Other draft helpers remain best-effort.
      if (requiredForPublish) rethrow;
    }
  }

  Future<void> _clearDraftStorage() async {
    try {
      await _storage.delete(key: _storageKey);
    } catch (_) {
      // A stale recovery record cannot change Blogger ownership or publish state.
    }
  }

  Future<void> _restorePendingDraft() async {
    if (_restoreAttempted || widget.blogs.isEmpty) return;
    _restoreAttempted = true;
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final blogId = (decoded['blogId'] ?? '').toString();
      final sessionKey = (decoded['sessionKey'] ?? '').toString();
      final publishKey = (decoded['publishKey'] ?? '').toString();
      final providerFailureStatus = decoded['providerFailureStatus'] is num
          ? (decoded['providerFailureStatus'] as num).toInt()
          : int.tryParse((decoded['providerFailureStatus'] ?? '').toString());
      final providerFailureAttemptId = (decoded['providerFailureAttemptId'] ?? '').toString();
      final expectedCount = decoded['expectedMediaCount'] is num
          ? (decoded['expectedMediaCount'] as num).toInt()
          : int.tryParse((decoded['expectedMediaCount'] ?? '').toString()) ?? 0;
      final hasPendingMediaDraft = sessionKey.isNotEmpty && expectedCount > 0;
      final hasPendingPublication = publishKey.length >= 16 &&
          publishKey.length <= 128 &&
          publishKey.codeUnits.every((unit) =>
              (unit >= 48 && unit <= 57) ||
              (unit >= 65 && unit <= 90) ||
              (unit >= 97 && unit <= 122) ||
              unit == 95 || unit == 45);
      if (blogId.isEmpty ||
          (!hasPendingMediaDraft && !hasPendingPublication) ||
          !widget.blogs.any((blog) => blog['blog_id']?.toString() == blogId)) {
        return;
      }
      if (!mounted) return;
      _title.text = (decoded['title'] ?? '').toString();
      _caption.text = (decoded['caption'] ?? '').toString();
      if (!hasPendingMediaDraft && hasPendingPublication) {
        setState(() {
          _blogId = blogId;
          _publishIdempotencyKey = publishKey;
          _pendingProviderFailureStatus = providerFailureStatus;
          _pendingProviderFailureAttemptId = providerFailureAttemptId.isEmpty ? null : providerFailureAttemptId;
          // A saved operation key means the previous process may have stopped
          // before, during or after the provider write. Keep the exact composer
          // content locked and let Main/D1 plus Blogger duplicate preflight
          // decide whether to resume, reconcile or safely refuse another insert.
          _publishInDoubt = true;
          _notice = 'Recovered a pending Blogger publication. Resume it with the same operation key; do not create a new post.';
        });
        return;
      }
      setState(() {
        _blogId = blogId;
        _restoredExpectedMediaCount = expectedCount;
        _draftSessionIdempotencyKey = sessionKey;
        _publishIdempotencyKey = hasPendingPublication ? publishKey : null;
        _pendingProviderFailureStatus = providerFailureStatus;
        _pendingProviderFailureAttemptId = providerFailureAttemptId.isEmpty ? null : providerFailureAttemptId;
        _publishInDoubt = decoded['publishInDoubt'] == true;
        _pendingDraft = {
          'postId': (decoded['postId'] ?? '').toString(),
          'uploadId': (decoded['uploadId'] ?? '').toString(),
          'provider': (decoded['provider'] ?? '').toString(),
          'uploadStatus': (decoded['uploadStatus'] ?? '').toString(),
          'idempotencyKey': sessionKey,
          'binaryUploaded': false,
        };
        _notice = decoded['provider'] == 'blogger-mail2blogger'
            ? 'Recovered your Gmail-to-Blogger image upload. Check reconciliation status; do not resend while Blogger storage is being confirmed.'
            : 'Recovered your pending Blogger draft and selected media count. Reopen the exact draft, then synchronize to verify it again before publishing.';
      });
    } catch (_) {
      // The user can still continue with a fresh draft if local recovery fails.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingBloggerEditorReturn &&
        !_busy &&
        _pendingDraft != null) {
      _awaitingBloggerEditorReturn = false;
      if (_busy) {
        _syncAfterBusyOperation = true;
        return;
      }
      // Reconcile the exact draft on return. Main still verifies the Blogger
      // post, owner, media URL and provider metadata before it can be published.
      unawaited(_syncDraft());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _caption.dispose();
    super.dispose();
  }

  bool _validBloggerId(String value) =>
      value.length >= 5 &&
      value.length <= 30 &&
      value.runes.every((character) => character >= 48 && character <= 57);

  void _runDeferredResumeSync() {
    if (!_syncAfterBusyOperation || _busy || !mounted || _pendingDraft == null) return;
    _syncAfterBusyOperation = false;
    unawaited(_syncDraft());
  }

  Future<void> _openBloggerDraft(String blogId, String postId) async {
    if (!_validBloggerId(blogId) || !_validBloggerId(postId)) {
      if (mounted) {
        setState(() => _error = 'Blogger returned an invalid draft address.');
      }
      return;
    }
    final uri = Uri.https('www.blogger.com', '/blog/post/edit/$blogId/$postId');
    _awaitingBloggerEditorReturn = true;
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened) _awaitingBloggerEditorReturn = false;
    if (!opened && mounted) {
      setState(() => _error = 'Blogger could not be opened. Open the exact draft in Blogger, then return to synchronize.');
    }
  }

  Future<void> _pickMedia(bool video) async {
    final picker = ImagePicker();
    if (video) {
      final file = await picker.pickVideo(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      unawaited(_clearDraftStorage());
      setState(() {
        _selectedVideo = file;
        _restoredExpectedMediaCount = 0;
        _pendingDraft = null;
        _verifiedMedia = null;
        _publishIdempotencyKey = null;
        _draftSessionIdempotencyKey = null;
        _publishInDoubt = false;
        _error = null;
        _notice = 'Video selected. You can combine it with up to 10 photos in one Blogger post.';
      });
      return;
    }
    final files = await picker.pickMultiImage();
    if (files.isEmpty || !mounted) return;
    final combined = <XFile>[..._selectedImages];
    for (final file in files) {
      if (!combined.any((item) => item.path == file.path && item.name == file.name)) {
        combined.add(file);
      }
    }
    if (combined.length > 10) {
      setState(() => _error = 'A Testagram post can contain up to 10 photos and one video.');
      return;
    }
    unawaited(_clearDraftStorage());
    setState(() {
      _selectedImages
        ..clear()
        ..addAll(combined);
      _restoredExpectedMediaCount = 0;
      _pendingDraft = null;
      _verifiedMedia = null;
      _publishIdempotencyKey = null;
      _draftSessionIdempotencyKey = null;
      _publishInDoubt = false;
      _error = null;
      _notice = '${combined.length} photo(s) selected${_selectedVideo == null ? '' : ' with a video'}. Add every selected item in the same Blogger draft before synchronizing.';
    });
  }

  void _removeSelectedPhoto(XFile file) {
    unawaited(_clearDraftStorage());
    setState(() {
      _selectedImages.remove(file);
      _restoredExpectedMediaCount = 0;
      _pendingDraft = null;
      _verifiedMedia = null;
      _publishIdempotencyKey = null;
      _draftSessionIdempotencyKey = null;
    });
  }

  void _removeSelectedVideo() {
    unawaited(_clearDraftStorage());
    setState(() {
      _selectedVideo = null;
      _restoredExpectedMediaCount = 0;
      _pendingDraft = null;
      _verifiedMedia = null;
      _publishIdempotencyKey = null;
      _draftSessionIdempotencyKey = null;
    });
  }

  Future<void> _prepareBloggerDraft() async {
    final blogId = _blogId;
    final file = _draftSeedFile;
    final type = _hasSelectedMedia ? _draftMediaType : null;
    if (blogId == null || file == null || type == null) {
      setState(() => _error = 'Choose a connected Blogger blog and at least one photo or video.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      _draftSessionIdempotencyKey ??= widget.api.newIdempotencyKey();
      await _persistDraftState();
      final sessionKey = _draftSessionIdempotencyKey!;
      final mime = MainBloggerApi.mimeTypeForFile(file);
      if (type == 'image') {
        final images = _selectedImages.isNotEmpty
            ? _selectedImages
            : <XFile>[file];
        for (final image in images) {
          final imageMime = MainBloggerApi.mimeTypeForFile(image);
          if (!MainBloggerApi.supportsBloggerEditorImage(
            await image.length(),
            imageMime,
          )) {
            throw const BloggerPublishingException(
              'Each Blogger image must be JPEG, PNG, GIF, WebP or AVIF and no larger than 15 MB.',
            );
          }
        }
      }
      final directMail2Blogger = _selectedImages.length == 1 &&
          _selectedVideo == null &&
          type == 'image' &&
          MainBloggerApi.supportsDirectMail2BloggerImage(
            await file.length(),
            mime,
          );
      Map<String, dynamic> result;
      if (directMail2Blogger) {
        try {
          result = await widget.api.uploadImage(
            blogId: blogId,
            file: file,
            altText: _caption.text.trim(),
            idempotencyKey: sessionKey,
          );
        } on BloggerPublishingException catch (error) {
          if (error.statusCode != 412 && error.statusCode != 415) rethrow;
          result = await widget.api.prepareBloggerEditorUpload(
            blogId: blogId,
            file: file,
            mediaType: type,
            idempotencyKey: sessionKey,
          );
        }
      } else {
        result = await widget.api.prepareBloggerEditorUpload(
          blogId: blogId,
          file: file,
          mediaType: type,
          idempotencyKey: sessionKey,
        );
      }
      if (!mounted) return;
      final mail2Blogger = result['provider'] == 'blogger-mail2blogger';
      setState(() {
        _pendingDraft = result;
        _notice = mail2Blogger
            ? 'Image sent through Gmail to your own Blogger blog. Gmail acceptance is not Blogger storage confirmation: check status until Testagram verifies the exact Blogger-hosted image before publishing.'
            : 'Blogger created a draft in your own blog. In Blogger, choose Insert image or Insert video, add every selected file, save the draft, then return here to synchronize and verify the Blogger-hosted media.';
      });
      await _persistDraftState();
      final postId = (result['postId'] ?? '').toString();
      if (!mail2Blogger && postId.isNotEmpty) {
        await _openBloggerDraft(blogId, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
      _runDeferredResumeSync();
    }
  }

  Future<void> _checkUploadStatus() async {
    final key = (_pendingDraft?['idempotencyKey'] ?? _draftSessionIdempotencyKey ?? '').toString();
    if (key.isEmpty) {
      setState(() => _error = 'The Blogger upload has no reconciliation key. Start a new media draft.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final status = await widget.api.getUploadStatus(key);
      if (!mounted) return;
      final rawMedia = status['media'];
      final media = rawMedia is Map ? Map<String, dynamic>.from(rawMedia) : null;
      final verifiedMailImage = media != null &&
          (media['id'] ?? '').toString().isNotEmpty &&
          (media['blog_id'] ?? '').toString() == _blogId &&
          (media['media_url'] ?? '').toString().startsWith('https://') &&
          (media['mime_type'] ?? '').toString().toLowerCase().startsWith('image/');
      final mail2Blogger = _pendingDraft?['provider'] == 'blogger-mail2blogger' || verifiedMailImage;
      setState(() {
        _pendingDraft = {...?_pendingDraft, ...status, 'provider': mail2Blogger ? 'blogger-mail2blogger' : (_pendingDraft?['provider'] ?? 'blogger'), 'idempotencyKey': key};
        if (verifiedMailImage) _verifiedMedia = [media];
        _notice = verifiedMailImage
            ? 'Blogger verified and registered your image. It is ready to publish from this same canonical Blogger draft.'
            : mail2Blogger
                ? 'Gmail delivery is not proof of Blogger storage. Testagram is still reconciling the exact draft and hosted image; check again shortly.'
                : (status['postId'] ?? '').toString().isNotEmpty
                    ? 'Blogger draft found. Add every selected photo/video in Blogger, save as a draft, then synchronize it here.'
                    : 'Blogger is still reconciling the draft. Wait a moment and check again.';
      });
      await _persistDraftState();
      final postId = (status['postId'] ?? '').toString();
      if (!mail2Blogger && postId.isNotEmpty && _blogId != null) {
        await _openBloggerDraft(_blogId!, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
      _runDeferredResumeSync();
    }
  }

  Future<void> _syncDraft() async {
    final draft = _pendingDraft;
    final blogId = _blogId;
    final postId = (draft?['postId'] ?? '').toString();
    if (draft == null || blogId == null || !_validBloggerId(postId)) {
      setState(() => _error = 'Create a Blogger media draft first.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.syncBloggerDraft(
        blogId: blogId,
        postId: postId,
        status: 'DRAFT',
      );
      final media = response['media'];
      final images = media is Map && media['registeredImages'] is List
          ? (media['registeredImages'] as List).whereType<Map>().toList()
          : <Map>[];
      final videos = media is Map && media['registeredVideos'] is List
          ? (media['registeredVideos'] as List).whereType<Map>().toList()
          : <Map>[];
      final all = [...images, ...videos];
      if (all.isEmpty) {
        throw const BloggerPublishingException('Blogger has not returned a verified photo or video yet. Check that you saved the media in the correct draft.');
      }
      final verified = all.map((item) => Map<String, dynamic>.from(item)).toList();
      if (verified.length < _expectedMediaCount) {
        throw BloggerPublishingException(
          'Blogger verified ${verified.length} of $_expectedMediaCount selected media items. Add every selected photo/video to this same draft, save it, then synchronize again.',
        );
      }
      if (!mounted) return;
      _awaitingBloggerEditorReturn = false;
      setState(() {
        _verifiedMedia = verified;
        _notice = 'Blogger verified ${verified.length} media item(s). Your photo carousel and video are ready to publish.';
      });
      await _persistDraftState();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  Future<void> _publish() async {
    final blogId = _blogId;
    final title = _title.text.trim();
    final caption = _caption.text.trim();
    if (_hasSelectedMedia && _verifiedMedia == null) {
      setState(() => _error = 'Complete the Blogger editor upload and synchronize every selected photo/video before publishing.');
      return;
    }
    if (blogId == null || title.isEmpty || caption.isEmpty) {
      setState(() => _error = 'Choose a Blogger blog and enter both a title and caption.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    var publishRequestStarted = false;
    try {
      final assets = _verifiedMedia ?? const <Map<String, dynamic>>[];
      final escapedCaption = _escapeHtml(caption).replaceAll(String.fromCharCode(10), '<br>');
      var html = '<p>$escapedCaption</p>';
      String? sourceAssetId;
      for (final asset in assets) {
        final url = (asset['media_url'] ?? '').toString();
        final mime = (asset['mime_type'] ?? '').toString().toLowerCase();
        final assetId = (asset['id'] ?? '').toString();
        if (url.isEmpty || assetId.isEmpty) {
          throw const BloggerPublishingException('A verified Blogger media record is incomplete.');
        }
        sourceAssetId ??= assetId;
        final safeUrl = _escapeHtml(url);
        if (mime.startsWith('image/')) {
          html += '<p><img src="$safeUrl" alt="" loading="lazy" /></p>';
        } else if (mime.contains('google-apps') || url.contains('/video.g?')) {
          html += '<iframe src="$safeUrl" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>';
        } else if (mime.startsWith('video/')) {
          html += '<video controls playsinline src="$safeUrl"></video>';
        } else {
          throw const BloggerPublishingException('Blogger returned an unsupported media type.');
        }
      }
      _publishIdempotencyKey ??= widget.api.newIdempotencyKey();
      await _persistDraftState(requiredForPublish: true);
      publishRequestStarted = true;
      final result = await widget.api.publishBloggerPost(
        blogId: blogId,
        title: title,
        content: html,
        sourceMediaAssetId: sourceAssetId,
        idempotencyKey: _publishIdempotencyKey,
        pendingProviderFailureStatus: _pendingProviderFailureStatus,
        pendingProviderFailureAttemptId: _pendingProviderFailureAttemptId,
        onProviderFailureReceiptRecovered: _pendingProviderFailureStatus == null
            ? null
            : () async {
                _pendingProviderFailureStatus = null;
          _pendingProviderFailureAttemptId = null;
                _pendingProviderFailureAttemptId = null;
                await _persistDraftState(requiredForPublish: true);
              },
      );
      if (!mounted) return;
      final publishedPost = result['post'] is Map
          ? Map<String, dynamic>.from(result['post'] as Map)
          : <String, dynamic>{};
      final publishStatus = (publishedPost['publishStatus'] ?? result['publishStatus'] ?? '').toString();
      final route = (result['route'] ?? 'hybrid').toString();
      final reconciliationStatus = (result['reconciliationStatus'] ?? 'succeeded').toString();
      final duplicate = result['duplicate'] == true;
      final succeeded = publishStatus == 'succeeded' || publishedPost['published'] == true;
      final reconciliationPending = route == 'direct' && reconciliationStatus == 'pending';
      final completed = succeeded && !reconciliationPending;
      setState(() {
        _notice = succeeded
            ? route == 'direct'
                ? reconciliationPending
                    ? duplicate
                        ? 'Found the existing direct Blogger post. Main is still reconciling its unified-feed receipt. Resume with the same key to finish reconciliation.'
                        : 'Published directly to Blogger. Main is still reconciling the post into unified feeds. Resume with the same key to finish reconciliation.'
                    : duplicate
                        ? 'Direct Blogger route found the existing publication. No duplicate was created.'
                        : 'Published directly to Blogger after the hybrid route was unavailable.'
                : 'Published and reconciled through the hybrid Blogger route.'
            : 'Blogger is still reconciling this publication. Retry without changing the title or caption.';
        _publishInDoubt = !completed;
        if (completed) {
          _pendingDraft = null;
          _verifiedMedia = null;
          _selectedImages.clear();
          _selectedVideo = null;
          _restoredExpectedMediaCount = 0;
          _draftSessionIdempotencyKey = null;
          _publishIdempotencyKey = null;
          _pendingProviderFailureStatus = null;
          _title.clear();
          _caption.clear();
        }
      });
      if (completed) {
        await _clearDraftStorage();
        await widget.onPublished();
      } else if (succeeded && reconciliationPending) {
        // Blogger is authoritative and has confirmed the post, but Main has not
        // committed the canonical D1/feed receipt yet. Preserve the exact key
        // and composer text so the next resume performs duplicate discovery and
        // receipt reconciliation instead of creating a fresh operation.
        await _persistDraftState();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          if (publishRequestStarted) {
            _publishInDoubt = true;
          }
          if (error is BloggerPublishingException && error.providerStatus != null) {
            _pendingProviderFailureStatus = error.providerStatus;
            _pendingProviderFailureAttemptId = error.providerAttemptId;
          }
        });
        await _persistDraftState();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blogs = widget.blogs;
    return ListView(padding: const EdgeInsets.all(18), children: [
      Text('Publish to Blogger', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      const Text('Every post is stored in the Blogger blog owned by the signed-in Google account. Blogger remains the canonical post and media store.'),
      const SizedBox(height: 8),
      const Text('A single JPEG, PNG or GIF photo up to 3 MB can be delivered directly through your Gmail-authorized Blogger email route. Multi-photo posts, larger/unsupported images and videos use one Blogger editor draft so every item remains attached to the same canonical post. Testagram verifies Blogger storage before publishing.'),
      const SizedBox(height: 18),
      if (blogs.isEmpty) ...[
        const Text('Connect a writable Blogger blog before publishing.'),
        OutlinedButton(onPressed: widget.onRefreshBlogs, child: const Text('Refresh Blogger blogs')),
      ] else DropdownButtonFormField<String>(
        initialValue: _blogId,
        decoration: const InputDecoration(labelText: 'Publishing blog', border: OutlineInputBorder()),
        items: blogs.map((blog) => DropdownMenuItem<String>(
          value: blog['blog_id']?.toString(),
          child: Text((blog['name'] ?? 'Blogger blog').toString(), overflow: TextOverflow.ellipsis),
        )).toList(),
        onChanged: _busy || _publishInDoubt || _pendingDraft != null
            ? null
            : (value) => setState(() {
                _blogId = value;
                _verifiedMedia = null;
                _restoredExpectedMediaCount = 0;
                _selectedImages.clear();
                _selectedVideo = null;
                _draftSessionIdempotencyKey = null;
                _publishIdempotencyKey = null;
                unawaited(_clearDraftStorage());
              }),
      ),
      const SizedBox(height: 14),
      TextField(controller: _title, enabled: !_busy && !_publishInDoubt, onChanged: (_) => unawaited(_persistDraftState()), decoration: const InputDecoration(labelText: 'Post title', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      TextField(controller: _caption, enabled: !_busy && !_publishInDoubt, onChanged: (_) => unawaited(_persistDraftState()), minLines: 4, maxLines: 8, decoration: const InputDecoration(labelText: 'Caption / text', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy || _publishInDoubt || _pendingDraft != null ? null : () => _pickMedia(false),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Add photos'),
          ),
          OutlinedButton.icon(
            onPressed: _busy || _publishInDoubt || _pendingDraft != null ? null : () => _pickMedia(true),
            icon: const Icon(Icons.video_library_outlined),
            label: const Text('Add video'),
          ),
        ],
      ),
      if (_restoredExpectedMediaCount > 0 && _selectedImages.isEmpty && _selectedVideo == null)
        Text('Recovered draft: $_restoredExpectedMediaCount selected media item(s). Synchronize the saved Blogger draft to continue.'),
      if (_hasSelectedMedia && _restoredExpectedMediaCount == 0) ...[
        Text(
          '${_selectedImages.length} photos · ${_selectedVideo == null ? '0' : '1'} video selected',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        for (final photo in _selectedImages)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.image_outlined),
            title: Text(photo.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove photo',
              onPressed: _busy || _publishInDoubt || _pendingDraft != null
                  ? null
                  : () => _removeSelectedPhoto(photo),
              icon: const Icon(Icons.close),
            ),
          ),
        if (_selectedVideo != null)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.movie_outlined),
            title: Text(_selectedVideo!.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove video',
              onPressed: _busy || _publishInDoubt || _pendingDraft != null
                  ? null
                  : _removeSelectedVideo,
              icon: const Icon(Icons.close),
            ),
          ),
        const Text('In the one Blogger draft, insert every selected photo and the selected video. Save once, return to Testagram and synchronize all media before publishing.'),
      ],
      if (_pendingDraft != null) ...[
        const SizedBox(height: 8),
        if (_pendingDraft?['provider'] == 'blogger-mail2blogger')
          if (_verifiedMedia == null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _checkUploadStatus,
              icon: const Icon(Icons.refresh),
              label: const Text('Check Blogger image verification'),
            )
          else
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.verified, color: Colors.green),
              title: Text('Mail2Blogger image verified'),
              subtitle: Text('Blogger-hosted media is ready to publish.'),
            )
        else if ((_pendingDraft?['postId'] ?? '').toString().isEmpty)
          OutlinedButton.icon(
            onPressed: _busy ? null : _checkUploadStatus,
            icon: const Icon(Icons.refresh),
            label: const Text('Check Blogger draft status'),
          )
        else ...[
          OutlinedButton.icon(
            onPressed: _busy || _blogId == null
                ? null
                : () => _openBloggerDraft(_blogId!, (_pendingDraft?['postId'] ?? '').toString()),
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Open Blogger draft'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _syncDraft,
            icon: const Icon(Icons.sync),
            label: const Text('Synchronize Blogger media'),
          ),
        ],
      ] else if (_hasSelectedMedia) ...[
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : _prepareBloggerDraft,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('Prepare Blogger media draft'),
        ),
      ],
      if (_verifiedMedia != null) ...[
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.verified, color: Colors.green),
          title: Text('${_verifiedMedia!.length} Blogger media item(s) verified'),
          subtitle: Text(_verifiedMedia!.map((item) => (item['mime_type'] ?? 'unknown').toString()).join(' · ')),
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _verifiedMedia!.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = _verifiedMedia![index];
              final url = (item['media_url'] ?? '').toString();
              final mime = (item['mime_type'] ?? '').toString().toLowerCase();
              return SizedBox(
                width: 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: mime.startsWith('image/') && url.isNotEmpty
                      ? Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: Color(0xFFE5E7EB),
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const ColoredBox(
                          color: Color(0xFF171923),
                          child: Icon(Icons.play_circle_outline, color: Colors.white, size: 34),
                        ),
                ),
              );
            },
          ),
        ),
      ],
      const SizedBox(height: 18),
      FilledButton(
        onPressed: _busy || blogs.isEmpty ? null : _publish,
        child: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(_publishInDoubt && _publishIdempotencyKey != null
                ? 'Resume / reconcile publication'
                : 'Publish to Blogger'),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
      if (_notice != null) ...[
        const SizedBox(height: 12),
        Text(_notice!),
      ],
    ]);
  }
}

class BloggerNativeVideoPlayer extends StatefulWidget {
  const BloggerNativeVideoPlayer({super.key, required this.url});
  final String url;

  @override
  State<BloggerNativeVideoPlayer> createState() => _BloggerNativeVideoPlayerState();
}

class _BloggerNativeVideoPlayerState extends State<BloggerNativeVideoPlayer>
    with WidgetsBindingObserver {
  late final WebViewController _controller;
  ScrollPosition? _scrollPosition;
  Uri? _uri;
  String? _error;
  bool _controllerReady = false;
  bool _pageLoaded = false;
  bool _appResumed = true;
  bool _visibilityCheckScheduled = false;

  bool _allowed(Uri uri) {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443)) return false;
    final host = uri.host.toLowerCase();
    return host == 'www.blogger.com' ||
        host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'googlevideo.com' ||
        host.endsWith('.googlevideo.com') ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com');
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final uri = Uri.tryParse(widget.url);
    if (uri == null || !_allowed(uri) || uri.host.toLowerCase() != 'www.blogger.com' ||
        uri.path != '/video.g' || (uri.queryParameters['token'] ?? '').length < 8) {
      _error = 'This is not a verified Blogger native video embed.';
      return;
    }
    _uri = uri;
    _controller = WebViewController();
    unawaited(_configureController());
  }

  Future<void> _configureController() async {
    try {
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.setBackgroundColor(Colors.black);
      // Android WebView otherwise blocks provider-initiated muted autoplay
      // even when the active Blogger player iframe permits autoplay.
      if (_controller.platform is AndroidWebViewController) {
        await (_controller.platform as AndroidWebViewController)
            .setMediaPlaybackRequiresUserGesture(false);
      }
      await _controller.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          if (request.url == 'about:blank') return NavigationDecision.navigate;
          final target = Uri.tryParse(request.url);
          return target != null && _allowed(target)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            setState(() => _error = error.description);
          }
        },
      ));
      if (!mounted) return;
      setState(() => _controllerReady = true);
      _scheduleVisibilityCheck();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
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
    if (position != null && position.hasContentDimensions && position.viewportDimension > 0) {
      try {
        final viewport = RenderAbstractViewport.of(object);
        final leading = viewport.getOffsetToReveal(object, 0).offset;
        final trailing = viewport.getOffsetToReveal(object, 1).offset;
        final extent = trailing - leading;
        if (extent <= 0) return false;
        final visibleStart = position.pixels;
        final visibleEnd = visibleStart + position.viewportDimension;
        final overlap = (min(trailing, visibleEnd) - max(leading, visibleStart))
            .clamp(0.0, extent);
        return overlap / extent >= 0.5;
      } catch (_) {
        // Fall through to screen geometry for unusual nested viewports.
      }
    }
    final rect = object.localToGlobal(Offset.zero) & object.size;
    final screen = MediaQuery.sizeOf(context);
    final clipped = rect.intersect(Rect.fromLTWH(0, 0, screen.width, screen.height));
    return !clipped.isEmpty && clipped.height / max(1.0, rect.height) >= 0.5;
  }

  void _syncVisibility() {
    if (!_controllerReady || _uri == null) return;
    final shouldLoad = _appResumed && _isAtLeastHalfVisible();
    if (shouldLoad == _pageLoaded) return;
    _pageLoaded = shouldLoad;
    unawaited(_controller.loadRequest(
      shouldLoad ? _uri! : Uri.parse('about:blank'),
    ).catchError((Object error) {
      if (mounted && shouldLoad) setState(() => _error = error.toString());
    }));
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _scheduleVisibilityCheck();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Container(height: 190, alignment: Alignment.center,
          child: Text(_error!, textAlign: TextAlign.center));
    }
    return SizedBox(height: 230, child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: _controllerReady && _pageLoaded
          ? WebViewWidget(controller: _controller)
          : const ColoredBox(color: Colors.black,
              child: Center(child: Icon(Icons.play_circle_outline, color: Colors.white70, size: 42))),
    ));
  }
}
).hasMatch(publishKey);
      if (blogId.isEmpty ||
          (!hasPendingMediaDraft && !hasPendingPublication) ||
          !widget.blogs.any((blog) => blog['blog_id']?.toString() == blogId)) {
        return;
      }
      if (!mounted) return;
      _title.text = (decoded['title'] ?? '').toString();
      _caption.text = (decoded['caption'] ?? '').toString();
      if (!hasPendingMediaDraft && hasPendingPublication) {
        setState(() {
          _blogId = blogId;
          _publishIdempotencyKey = publishKey;
          _pendingProviderFailureStatus = providerFailureStatus;
          _pendingProviderFailureAttemptId = providerFailureAttemptId.isEmpty ? null : providerFailureAttemptId;
          // A saved operation key means the previous process may have stopped
          // before, during or after the provider write. Keep the exact composer
          // content locked and let Main/D1 plus Blogger duplicate preflight
          // decide whether to resume, reconcile or safely refuse another insert.
          _publishInDoubt = true;
          _notice = 'Recovered a pending Blogger publication. Resume it with the same operation key; do not create a new post.';
        });
        return;
      }
      setState(() {
        _blogId = blogId;
        _restoredExpectedMediaCount = expectedCount;
        _draftSessionIdempotencyKey = sessionKey;
        _publishIdempotencyKey = hasPendingPublication ? publishKey : null;
        _pendingProviderFailureStatus = providerFailureStatus;
        _pendingProviderFailureAttemptId = providerFailureAttemptId.isEmpty ? null : providerFailureAttemptId;
        _publishInDoubt = decoded['publishInDoubt'] == true;
        _pendingDraft = {
          'postId': (decoded['postId'] ?? '').toString(),
          'uploadId': (decoded['uploadId'] ?? '').toString(),
          'provider': (decoded['provider'] ?? '').toString(),
          'uploadStatus': (decoded['uploadStatus'] ?? '').toString(),
          'idempotencyKey': sessionKey,
          'binaryUploaded': false,
        };
        _notice = decoded['provider'] == 'blogger-mail2blogger'
            ? 'Recovered your Gmail-to-Blogger image upload. Check reconciliation status; do not resend while Blogger storage is being confirmed.'
            : 'Recovered your pending Blogger draft and selected media count. Reopen the exact draft, then synchronize to verify it again before publishing.';
      });
    } catch (_) {
      // The user can still continue with a fresh draft if local recovery fails.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingBloggerEditorReturn &&
        !_busy &&
        _pendingDraft != null) {
      _awaitingBloggerEditorReturn = false;
      if (_busy) {
        _syncAfterBusyOperation = true;
        return;
      }
      // Reconcile the exact draft on return. Main still verifies the Blogger
      // post, owner, media URL and provider metadata before it can be published.
      unawaited(_syncDraft());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _caption.dispose();
    super.dispose();
  }

  bool _validBloggerId(String value) =>
      value.length >= 5 &&
      value.length <= 30 &&
      value.runes.every((character) => character >= 48 && character <= 57);

  void _runDeferredResumeSync() {
    if (!_syncAfterBusyOperation || _busy || !mounted || _pendingDraft == null) return;
    _syncAfterBusyOperation = false;
    unawaited(_syncDraft());
  }

  Future<void> _openBloggerDraft(String blogId, String postId) async {
    if (!_validBloggerId(blogId) || !_validBloggerId(postId)) {
      if (mounted) {
        setState(() => _error = 'Blogger returned an invalid draft address.');
      }
      return;
    }
    final uri = Uri.https('www.blogger.com', '/blog/post/edit/$blogId/$postId');
    _awaitingBloggerEditorReturn = true;
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened) _awaitingBloggerEditorReturn = false;
    if (!opened && mounted) {
      setState(() => _error = 'Blogger could not be opened. Open the exact draft in Blogger, then return to synchronize.');
    }
  }

  Future<void> _pickMedia(bool video) async {
    final picker = ImagePicker();
    if (video) {
      final file = await picker.pickVideo(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      unawaited(_clearDraftStorage());
      setState(() {
        _selectedVideo = file;
        _restoredExpectedMediaCount = 0;
        _pendingDraft = null;
        _verifiedMedia = null;
        _publishIdempotencyKey = null;
        _draftSessionIdempotencyKey = null;
        _publishInDoubt = false;
        _error = null;
        _notice = 'Video selected. You can combine it with up to 10 photos in one Blogger post.';
      });
      return;
    }
    final files = await picker.pickMultiImage();
    if (files.isEmpty || !mounted) return;
    final combined = <XFile>[..._selectedImages];
    for (final file in files) {
      if (!combined.any((item) => item.path == file.path && item.name == file.name)) {
        combined.add(file);
      }
    }
    if (combined.length > 10) {
      setState(() => _error = 'A Testagram post can contain up to 10 photos and one video.');
      return;
    }
    unawaited(_clearDraftStorage());
    setState(() {
      _selectedImages
        ..clear()
        ..addAll(combined);
      _restoredExpectedMediaCount = 0;
      _pendingDraft = null;
      _verifiedMedia = null;
      _publishIdempotencyKey = null;
      _draftSessionIdempotencyKey = null;
      _publishInDoubt = false;
      _error = null;
      _notice = '${combined.length} photo(s) selected${_selectedVideo == null ? '' : ' with a video'}. Add every selected item in the same Blogger draft before synchronizing.';
    });
  }

  void _removeSelectedPhoto(XFile file) {
    unawaited(_clearDraftStorage());
    setState(() {
      _selectedImages.remove(file);
      _restoredExpectedMediaCount = 0;
      _pendingDraft = null;
      _verifiedMedia = null;
      _publishIdempotencyKey = null;
      _draftSessionIdempotencyKey = null;
    });
  }

  void _removeSelectedVideo() {
    unawaited(_clearDraftStorage());
    setState(() {
      _selectedVideo = null;
      _restoredExpectedMediaCount = 0;
      _pendingDraft = null;
      _verifiedMedia = null;
      _publishIdempotencyKey = null;
      _draftSessionIdempotencyKey = null;
    });
  }

  Future<void> _prepareBloggerDraft() async {
    final blogId = _blogId;
    final file = _draftSeedFile;
    final type = _hasSelectedMedia ? _draftMediaType : null;
    if (blogId == null || file == null || type == null) {
      setState(() => _error = 'Choose a connected Blogger blog and at least one photo or video.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      _draftSessionIdempotencyKey ??= widget.api.newIdempotencyKey();
      await _persistDraftState();
      final sessionKey = _draftSessionIdempotencyKey!;
      final mime = MainBloggerApi.mimeTypeForFile(file);
      if (type == 'image') {
        final images = _selectedImages.isNotEmpty
            ? _selectedImages
            : <XFile>[file];
        for (final image in images) {
          final imageMime = MainBloggerApi.mimeTypeForFile(image);
          if (!MainBloggerApi.supportsBloggerEditorImage(
            await image.length(),
            imageMime,
          )) {
            throw const BloggerPublishingException(
              'Each Blogger image must be JPEG, PNG, GIF, WebP or AVIF and no larger than 15 MB.',
            );
          }
        }
      }
      final directMail2Blogger = _selectedImages.length == 1 &&
          _selectedVideo == null &&
          type == 'image' &&
          MainBloggerApi.supportsDirectMail2BloggerImage(
            await file.length(),
            mime,
          );
      Map<String, dynamic> result;
      if (directMail2Blogger) {
        try {
          result = await widget.api.uploadImage(
            blogId: blogId,
            file: file,
            altText: _caption.text.trim(),
            idempotencyKey: sessionKey,
          );
        } on BloggerPublishingException catch (error) {
          if (error.statusCode != 412 && error.statusCode != 415) rethrow;
          result = await widget.api.prepareBloggerEditorUpload(
            blogId: blogId,
            file: file,
            mediaType: type,
            idempotencyKey: sessionKey,
          );
        }
      } else {
        result = await widget.api.prepareBloggerEditorUpload(
          blogId: blogId,
          file: file,
          mediaType: type,
          idempotencyKey: sessionKey,
        );
      }
      if (!mounted) return;
      final mail2Blogger = result['provider'] == 'blogger-mail2blogger';
      setState(() {
        _pendingDraft = result;
        _notice = mail2Blogger
            ? 'Image sent through Gmail to your own Blogger blog. Gmail acceptance is not Blogger storage confirmation: check status until Testagram verifies the exact Blogger-hosted image before publishing.'
            : 'Blogger created a draft in your own blog. In Blogger, choose Insert image or Insert video, add every selected file, save the draft, then return here to synchronize and verify the Blogger-hosted media.';
      });
      await _persistDraftState();
      final postId = (result['postId'] ?? '').toString();
      if (!mail2Blogger && postId.isNotEmpty) {
        await _openBloggerDraft(blogId, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
      _runDeferredResumeSync();
    }
  }

  Future<void> _checkUploadStatus() async {
    final key = (_pendingDraft?['idempotencyKey'] ?? _draftSessionIdempotencyKey ?? '').toString();
    if (key.isEmpty) {
      setState(() => _error = 'The Blogger upload has no reconciliation key. Start a new media draft.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final status = await widget.api.getUploadStatus(key);
      if (!mounted) return;
      final rawMedia = status['media'];
      final media = rawMedia is Map ? Map<String, dynamic>.from(rawMedia) : null;
      final verifiedMailImage = media != null &&
          (media['id'] ?? '').toString().isNotEmpty &&
          (media['blog_id'] ?? '').toString() == _blogId &&
          (media['media_url'] ?? '').toString().startsWith('https://') &&
          (media['mime_type'] ?? '').toString().toLowerCase().startsWith('image/');
      final mail2Blogger = _pendingDraft?['provider'] == 'blogger-mail2blogger' || verifiedMailImage;
      setState(() {
        _pendingDraft = {...?_pendingDraft, ...status, 'provider': mail2Blogger ? 'blogger-mail2blogger' : (_pendingDraft?['provider'] ?? 'blogger'), 'idempotencyKey': key};
        if (verifiedMailImage) _verifiedMedia = [media];
        _notice = verifiedMailImage
            ? 'Blogger verified and registered your image. It is ready to publish from this same canonical Blogger draft.'
            : mail2Blogger
                ? 'Gmail delivery is not proof of Blogger storage. Testagram is still reconciling the exact draft and hosted image; check again shortly.'
                : (status['postId'] ?? '').toString().isNotEmpty
                    ? 'Blogger draft found. Add every selected photo/video in Blogger, save as a draft, then synchronize it here.'
                    : 'Blogger is still reconciling the draft. Wait a moment and check again.';
      });
      await _persistDraftState();
      final postId = (status['postId'] ?? '').toString();
      if (!mail2Blogger && postId.isNotEmpty && _blogId != null) {
        await _openBloggerDraft(_blogId!, postId);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
      _runDeferredResumeSync();
    }
  }

  Future<void> _syncDraft() async {
    final draft = _pendingDraft;
    final blogId = _blogId;
    final postId = (draft?['postId'] ?? '').toString();
    if (draft == null || blogId == null || !_validBloggerId(postId)) {
      setState(() => _error = 'Create a Blogger media draft first.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.syncBloggerDraft(
        blogId: blogId,
        postId: postId,
        status: 'DRAFT',
      );
      final media = response['media'];
      final images = media is Map && media['registeredImages'] is List
          ? (media['registeredImages'] as List).whereType<Map>().toList()
          : <Map>[];
      final videos = media is Map && media['registeredVideos'] is List
          ? (media['registeredVideos'] as List).whereType<Map>().toList()
          : <Map>[];
      final all = [...images, ...videos];
      if (all.isEmpty) {
        throw const BloggerPublishingException('Blogger has not returned a verified photo or video yet. Check that you saved the media in the correct draft.');
      }
      final verified = all.map((item) => Map<String, dynamic>.from(item)).toList();
      if (verified.length < _expectedMediaCount) {
        throw BloggerPublishingException(
          'Blogger verified ${verified.length} of $_expectedMediaCount selected media items. Add every selected photo/video to this same draft, save it, then synchronize again.',
        );
      }
      if (!mounted) return;
      _awaitingBloggerEditorReturn = false;
      setState(() {
        _verifiedMedia = verified;
        _notice = 'Blogger verified ${verified.length} media item(s). Your photo carousel and video are ready to publish.';
      });
      await _persistDraftState();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  Future<void> _publish() async {
    final blogId = _blogId;
    final title = _title.text.trim();
    final caption = _caption.text.trim();
    if (_hasSelectedMedia && _verifiedMedia == null) {
      setState(() => _error = 'Complete the Blogger editor upload and synchronize every selected photo/video before publishing.');
      return;
    }
    if (blogId == null || title.isEmpty || caption.isEmpty) {
      setState(() => _error = 'Choose a Blogger blog and enter both a title and caption.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    var publishRequestStarted = false;
    try {
      final assets = _verifiedMedia ?? const <Map<String, dynamic>>[];
      final escapedCaption = _escapeHtml(caption).replaceAll(String.fromCharCode(10), '<br>');
      var html = '<p>$escapedCaption</p>';
      String? sourceAssetId;
      for (final asset in assets) {
        final url = (asset['media_url'] ?? '').toString();
        final mime = (asset['mime_type'] ?? '').toString().toLowerCase();
        final assetId = (asset['id'] ?? '').toString();
        if (url.isEmpty || assetId.isEmpty) {
          throw const BloggerPublishingException('A verified Blogger media record is incomplete.');
        }
        sourceAssetId ??= assetId;
        final safeUrl = _escapeHtml(url);
        if (mime.startsWith('image/')) {
          html += '<p><img src="$safeUrl" alt="" loading="lazy" /></p>';
        } else if (mime.contains('google-apps') || url.contains('/video.g?')) {
          html += '<iframe src="$safeUrl" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>';
        } else if (mime.startsWith('video/')) {
          html += '<video controls playsinline src="$safeUrl"></video>';
        } else {
          throw const BloggerPublishingException('Blogger returned an unsupported media type.');
        }
      }
      _publishIdempotencyKey ??= widget.api.newIdempotencyKey();
      await _persistDraftState(requiredForPublish: true);
      publishRequestStarted = true;
      final result = await widget.api.publishBloggerPost(
        blogId: blogId,
        title: title,
        content: html,
        sourceMediaAssetId: sourceAssetId,
        idempotencyKey: _publishIdempotencyKey,
        pendingProviderFailureStatus: _pendingProviderFailureStatus,
        pendingProviderFailureAttemptId: _pendingProviderFailureAttemptId,
        onProviderFailureReceiptRecovered: _pendingProviderFailureStatus == null
            ? null
            : () async {
                _pendingProviderFailureStatus = null;
          _pendingProviderFailureAttemptId = null;
                _pendingProviderFailureAttemptId = null;
                await _persistDraftState(requiredForPublish: true);
              },
      );
      if (!mounted) return;
      final publishedPost = result['post'] is Map
          ? Map<String, dynamic>.from(result['post'] as Map)
          : <String, dynamic>{};
      final publishStatus = (publishedPost['publishStatus'] ?? result['publishStatus'] ?? '').toString();
      final route = (result['route'] ?? 'hybrid').toString();
      final reconciliationStatus = (result['reconciliationStatus'] ?? 'succeeded').toString();
      final duplicate = result['duplicate'] == true;
      final succeeded = publishStatus == 'succeeded' || publishedPost['published'] == true;
      final reconciliationPending = route == 'direct' && reconciliationStatus == 'pending';
      final completed = succeeded && !reconciliationPending;
      setState(() {
        _notice = succeeded
            ? route == 'direct'
                ? reconciliationPending
                    ? duplicate
                        ? 'Found the existing direct Blogger post. Main is still reconciling its unified-feed receipt. Resume with the same key to finish reconciliation.'
                        : 'Published directly to Blogger. Main is still reconciling the post into unified feeds. Resume with the same key to finish reconciliation.'
                    : duplicate
                        ? 'Direct Blogger route found the existing publication. No duplicate was created.'
                        : 'Published directly to Blogger after the hybrid route was unavailable.'
                : 'Published and reconciled through the hybrid Blogger route.'
            : 'Blogger is still reconciling this publication. Retry without changing the title or caption.';
        _publishInDoubt = !completed;
        if (completed) {
          _pendingDraft = null;
          _verifiedMedia = null;
          _selectedImages.clear();
          _selectedVideo = null;
          _restoredExpectedMediaCount = 0;
          _draftSessionIdempotencyKey = null;
          _publishIdempotencyKey = null;
          _pendingProviderFailureStatus = null;
          _title.clear();
          _caption.clear();
        }
      });
      if (completed) {
        await _clearDraftStorage();
        await widget.onPublished();
      } else if (succeeded && reconciliationPending) {
        // Blogger is authoritative and has confirmed the post, but Main has not
        // committed the canonical D1/feed receipt yet. Preserve the exact key
        // and composer text so the next resume performs duplicate discovery and
        // receipt reconciliation instead of creating a fresh operation.
        await _persistDraftState();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          if (publishRequestStarted) {
            _publishInDoubt = true;
          }
          if (error is BloggerPublishingException && error.providerStatus != null) {
            _pendingProviderFailureStatus = error.providerStatus;
            _pendingProviderFailureAttemptId = error.providerAttemptId;
          }
        });
        await _persistDraftState();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blogs = widget.blogs;
    return ListView(padding: const EdgeInsets.all(18), children: [
      Text('Publish to Blogger', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      const Text('Every post is stored in the Blogger blog owned by the signed-in Google account. Blogger remains the canonical post and media store.'),
      const SizedBox(height: 8),
      const Text('A single JPEG, PNG or GIF photo up to 3 MB can be delivered directly through your Gmail-authorized Blogger email route. Multi-photo posts, larger/unsupported images and videos use one Blogger editor draft so every item remains attached to the same canonical post. Testagram verifies Blogger storage before publishing.'),
      const SizedBox(height: 18),
      if (blogs.isEmpty) ...[
        const Text('Connect a writable Blogger blog before publishing.'),
        OutlinedButton(onPressed: widget.onRefreshBlogs, child: const Text('Refresh Blogger blogs')),
      ] else DropdownButtonFormField<String>(
        initialValue: _blogId,
        decoration: const InputDecoration(labelText: 'Publishing blog', border: OutlineInputBorder()),
        items: blogs.map((blog) => DropdownMenuItem<String>(
          value: blog['blog_id']?.toString(),
          child: Text((blog['name'] ?? 'Blogger blog').toString(), overflow: TextOverflow.ellipsis),
        )).toList(),
        onChanged: _busy || _publishInDoubt || _pendingDraft != null
            ? null
            : (value) => setState(() {
                _blogId = value;
                _verifiedMedia = null;
                _restoredExpectedMediaCount = 0;
                _selectedImages.clear();
                _selectedVideo = null;
                _draftSessionIdempotencyKey = null;
                _publishIdempotencyKey = null;
                unawaited(_clearDraftStorage());
              }),
      ),
      const SizedBox(height: 14),
      TextField(controller: _title, enabled: !_busy && !_publishInDoubt, onChanged: (_) => unawaited(_persistDraftState()), decoration: const InputDecoration(labelText: 'Post title', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      TextField(controller: _caption, enabled: !_busy && !_publishInDoubt, onChanged: (_) => unawaited(_persistDraftState()), minLines: 4, maxLines: 8, decoration: const InputDecoration(labelText: 'Caption / text', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy || _publishInDoubt || _pendingDraft != null ? null : () => _pickMedia(false),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Add photos'),
          ),
          OutlinedButton.icon(
            onPressed: _busy || _publishInDoubt || _pendingDraft != null ? null : () => _pickMedia(true),
            icon: const Icon(Icons.video_library_outlined),
            label: const Text('Add video'),
          ),
        ],
      ),
      if (_restoredExpectedMediaCount > 0 && _selectedImages.isEmpty && _selectedVideo == null)
        Text('Recovered draft: $_restoredExpectedMediaCount selected media item(s). Synchronize the saved Blogger draft to continue.'),
      if (_hasSelectedMedia && _restoredExpectedMediaCount == 0) ...[
        Text(
          '${_selectedImages.length} photos · ${_selectedVideo == null ? '0' : '1'} video selected',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        for (final photo in _selectedImages)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.image_outlined),
            title: Text(photo.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove photo',
              onPressed: _busy || _publishInDoubt || _pendingDraft != null
                  ? null
                  : () => _removeSelectedPhoto(photo),
              icon: const Icon(Icons.close),
            ),
          ),
        if (_selectedVideo != null)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.movie_outlined),
            title: Text(_selectedVideo!.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: 'Remove video',
              onPressed: _busy || _publishInDoubt || _pendingDraft != null
                  ? null
                  : _removeSelectedVideo,
              icon: const Icon(Icons.close),
            ),
          ),
        const Text('In the one Blogger draft, insert every selected photo and the selected video. Save once, return to Testagram and synchronize all media before publishing.'),
      ],
      if (_pendingDraft != null) ...[
        const SizedBox(height: 8),
        if (_pendingDraft?['provider'] == 'blogger-mail2blogger')
          if (_verifiedMedia == null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _checkUploadStatus,
              icon: const Icon(Icons.refresh),
              label: const Text('Check Blogger image verification'),
            )
          else
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.verified, color: Colors.green),
              title: Text('Mail2Blogger image verified'),
              subtitle: Text('Blogger-hosted media is ready to publish.'),
            )
        else if ((_pendingDraft?['postId'] ?? '').toString().isEmpty)
          OutlinedButton.icon(
            onPressed: _busy ? null : _checkUploadStatus,
            icon: const Icon(Icons.refresh),
            label: const Text('Check Blogger draft status'),
          )
        else ...[
          OutlinedButton.icon(
            onPressed: _busy || _blogId == null
                ? null
                : () => _openBloggerDraft(_blogId!, (_pendingDraft?['postId'] ?? '').toString()),
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Open Blogger draft'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _syncDraft,
            icon: const Icon(Icons.sync),
            label: const Text('Synchronize Blogger media'),
          ),
        ],
      ] else if (_hasSelectedMedia) ...[
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : _prepareBloggerDraft,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('Prepare Blogger media draft'),
        ),
      ],
      if (_verifiedMedia != null) ...[
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.verified, color: Colors.green),
          title: Text('${_verifiedMedia!.length} Blogger media item(s) verified'),
          subtitle: Text(_verifiedMedia!.map((item) => (item['mime_type'] ?? 'unknown').toString()).join(' · ')),
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _verifiedMedia!.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = _verifiedMedia![index];
              final url = (item['media_url'] ?? '').toString();
              final mime = (item['mime_type'] ?? '').toString().toLowerCase();
              return SizedBox(
                width: 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: mime.startsWith('image/') && url.isNotEmpty
                      ? Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: Color(0xFFE5E7EB),
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const ColoredBox(
                          color: Color(0xFF171923),
                          child: Icon(Icons.play_circle_outline, color: Colors.white, size: 34),
                        ),
                ),
              );
            },
          ),
        ),
      ],
      const SizedBox(height: 18),
      FilledButton(
        onPressed: _busy || blogs.isEmpty ? null : _publish,
        child: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(_publishInDoubt && _publishIdempotencyKey != null
                ? 'Resume / reconcile publication'
                : 'Publish to Blogger'),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
      if (_notice != null) ...[
        const SizedBox(height: 12),
        Text(_notice!),
      ],
    ]);
  }
}

class BloggerNativeVideoPlayer extends StatefulWidget {
  const BloggerNativeVideoPlayer({super.key, required this.url});
  final String url;

  @override
  State<BloggerNativeVideoPlayer> createState() => _BloggerNativeVideoPlayerState();
}

class _BloggerNativeVideoPlayerState extends State<BloggerNativeVideoPlayer>
    with WidgetsBindingObserver {
  late final WebViewController _controller;
  ScrollPosition? _scrollPosition;
  Uri? _uri;
  String? _error;
  bool _controllerReady = false;
  bool _pageLoaded = false;
  bool _appResumed = true;
  bool _visibilityCheckScheduled = false;

  bool _allowed(Uri uri) {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443)) return false;
    final host = uri.host.toLowerCase();
    return host == 'www.blogger.com' ||
        host == 'blogger.googleusercontent.com' ||
        host.endsWith('.blogger.googleusercontent.com') ||
        host == 'googlevideo.com' ||
        host.endsWith('.googlevideo.com') ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com');
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final uri = Uri.tryParse(widget.url);
    if (uri == null || !_allowed(uri) || uri.host.toLowerCase() != 'www.blogger.com' ||
        uri.path != '/video.g' || (uri.queryParameters['token'] ?? '').length < 8) {
      _error = 'This is not a verified Blogger native video embed.';
      return;
    }
    _uri = uri;
    _controller = WebViewController();
    unawaited(_configureController());
  }

  Future<void> _configureController() async {
    try {
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.setBackgroundColor(Colors.black);
      // Android WebView otherwise blocks provider-initiated muted autoplay
      // even when the active Blogger player iframe permits autoplay.
      if (_controller.platform is AndroidWebViewController) {
        await (_controller.platform as AndroidWebViewController)
            .setMediaPlaybackRequiresUserGesture(false);
      }
      await _controller.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          if (request.url == 'about:blank') return NavigationDecision.navigate;
          final target = Uri.tryParse(request.url);
          return target != null && _allowed(target)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            setState(() => _error = error.description);
          }
        },
      ));
      if (!mounted) return;
      setState(() => _controllerReady = true);
      _scheduleVisibilityCheck();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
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
    if (position != null && position.hasContentDimensions && position.viewportDimension > 0) {
      try {
        final viewport = RenderAbstractViewport.of(object);
        final leading = viewport.getOffsetToReveal(object, 0).offset;
        final trailing = viewport.getOffsetToReveal(object, 1).offset;
        final extent = trailing - leading;
        if (extent <= 0) return false;
        final visibleStart = position.pixels;
        final visibleEnd = visibleStart + position.viewportDimension;
        final overlap = (min(trailing, visibleEnd) - max(leading, visibleStart))
            .clamp(0.0, extent);
        return overlap / extent >= 0.5;
      } catch (_) {
        // Fall through to screen geometry for unusual nested viewports.
      }
    }
    final rect = object.localToGlobal(Offset.zero) & object.size;
    final screen = MediaQuery.sizeOf(context);
    final clipped = rect.intersect(Rect.fromLTWH(0, 0, screen.width, screen.height));
    return !clipped.isEmpty && clipped.height / max(1.0, rect.height) >= 0.5;
  }

  void _syncVisibility() {
    if (!_controllerReady || _uri == null) return;
    final shouldLoad = _appResumed && _isAtLeastHalfVisible();
    if (shouldLoad == _pageLoaded) return;
    _pageLoaded = shouldLoad;
    unawaited(_controller.loadRequest(
      shouldLoad ? _uri! : Uri.parse('about:blank'),
    ).catchError((Object error) {
      if (mounted && shouldLoad) setState(() => _error = error.toString());
    }));
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _scheduleVisibilityCheck();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Container(height: 190, alignment: Alignment.center,
          child: Text(_error!, textAlign: TextAlign.center));
    }
    return SizedBox(height: 230, child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: _controllerReady && _pageLoaded
          ? WebViewWidget(controller: _controller)
          : const ColoredBox(color: Colors.black,
              child: Center(child: Icon(Icons.play_circle_outline, color: Colors.white70, size: 42))),
    ));
  }
}
