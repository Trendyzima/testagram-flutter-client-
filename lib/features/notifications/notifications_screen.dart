import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import '../posts/post_detail_screen.dart';
import '../wallet/wallet_transaction_detail_screen.dart';
import '../../core/widgets/testagram_app_bar.dart';
import '../../core/widgets/testagram_state_view.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.api});
  final BackendApi api;
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _scroll = ScrollController();
  final List<Map<String, dynamic>> _items = [];
  bool _loading = false, _hasMore = true;
  int _loadGeneration = 0;
  int _activeLoads = 0;
  String? _cursor, _error;
  String _category = 'all';
  bool _unreadOnly = false;
  int _unreadCount = 0;
  Map<String, int> _categoryUnreadCounts = {};
  final Set<String> _marking = {};
  StreamSubscription<Map<String, dynamic>>? _realtimeSubscription;
  String? _streamCursor;
  bool _reconnectScheduled = false;
  Duration _reconnectDelay = const Duration(seconds: 5);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load(reset: true);
    _connectRealtime();
  }

  void _connectRealtime() {
    if (!mounted) return;
    _realtimeSubscription?.cancel();
    _realtimeSubscription = widget.api
        .streamNotifications(lastEventId: _streamCursor)
        .listen((event) {
          final cursor = event['stream_cursor'];
          if (cursor is String && cursor.isNotEmpty) _streamCursor = cursor;
          _reconnectDelay = const Duration(seconds: 5);
          if (mounted) _load(reset: true);
        }, onError: (Object error) {
          if (error is BackendApiException && error.retryAfter != null) {
            _reconnectDelay = error.retryAfter!;
          } else {
            _reconnectDelay = const Duration(seconds: 15);
          }
        }, onDone: () {
          if (!mounted || _reconnectScheduled) return;
          _reconnectScheduled = true;
          Future<void>.delayed(_reconnectDelay, () {
            _reconnectScheduled = false;
            if (mounted) _connectRealtime();
          });
        });
  }

  @override
  void dispose() {
    _realtimeSubscription?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Map<String, dynamic> _data(Map<String, dynamic> payload) {
    final raw = payload['data'];
    return raw is Map ? Map<String, dynamic>.from(raw) : payload;
  }

  void _onScroll() {
    if (_scroll.hasClients && !_loading && _hasMore && _scroll.position.extentAfter < 500) {
      _load();
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (!reset && (_loading || !_hasMore)) return;
    final generation = reset ? ++_loadGeneration : _loadGeneration;
    final pageCursor = reset ? null : _cursor;
    final requestedCategory = _category;
    setState(() {
      _activeLoads++;
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _cursor = null;
        _hasMore = true;
      }
    });
    try {
      final data = _data(await widget.api.listNotifications(
        limit: 30,
        cursor: pageCursor,
        category: requestedCategory,
        unreadOnly: _unreadOnly,
      ));
      final raw = data['items'];
      final rows = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted && generation == _loadGeneration && requestedCategory == _category) {
        setState(() {
          _unreadCount = (data['unread_count'] as num?)?.toInt() ?? _unreadCount;
          final rawCounts = data['category_unread_counts'];
          if (rawCounts is Map) {
            _categoryUnreadCounts = rawCounts.map((key, value) => MapEntry(key.toString(), (value as num?)?.toInt() ?? 0));
          }
          final ids = _items.map((e) => (e['id'] ?? '').toString()).toSet();
          _items.addAll(rows.where((e) => !ids.contains((e['id'] ?? '').toString())));
          _cursor = (data['next_cursor'] ?? '').toString();
          _hasMore = _cursor!.isNotEmpty;
        });
      }
    } catch (e) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() {
          _activeLoads--;
          _loading = _activeLoads > 0;
        });
      }
    }
  }

  IconData _notificationIcon(String kind) {
    final normalized = kind.toLowerCase();
    if (normalized.contains('follow')) return Icons.person_add_alt_1_rounded;
    if (normalized.contains('mention')) return Icons.alternate_email_rounded;
    if (normalized.contains('reply') || normalized.contains('comment')) return Icons.mode_comment_outlined;
    if (normalized.contains('like') || normalized.contains('reaction')) return Icons.favorite_border_rounded;
    if (normalized.contains('repost') || normalized.contains('share')) return Icons.repeat_rounded;
    if (normalized.contains('wallet') || normalized.contains('deposit') || normalized.contains('transfer') || normalized.contains('topup')) return Icons.account_balance_wallet_outlined;
    if (normalized.contains('marketplace') || normalized.contains('commerce') || normalized.contains('order') || normalized.contains('delivery') || normalized.contains('refund') || normalized.contains('seller')) return Icons.storefront_outlined;
    if (normalized.contains('answer')) return Icons.lightbulb_outline_rounded;
    if (normalized.contains('moderation') || normalized.contains('security')) return Icons.shield_outlined;
    return Icons.notifications_none_rounded;
  }

  String _walletNotificationTitle(String kind, String amount) {
    final suffix = amount.isEmpty ? '' : ' · KES $amount';
    switch (kind) {
      case 'wallet.transfer.sent':
        return 'Wallet transfer sent$suffix';
      case 'wallet.transfer.received':
        return 'You received a wallet transfer$suffix';
      case 'wallet.tip.sent':
        return 'Tip sent$suffix';
      case 'wallet.tip.received':
        return 'You received a tip$suffix';
      case 'wallet.superchat.sent':
        return 'Super Chat sent$suffix';
      case 'wallet.superchat.received':
        return 'You received a Super Chat$suffix';
      case 'wallet.deposit.completed':
        return 'M-Pesa deposit completed$suffix';
      case 'wallet.deposit.failed':
        return 'M-Pesa deposit failed';
      case 'wallet.withdrawal.completed':
        return 'Wallet withdrawal completed$suffix';
      case 'wallet.withdrawal.failed':
        return 'Wallet withdrawal failed';
      default:
        return 'Wallet activity$suffix';
    }
  }

  String _commerceNotificationTitle(String kind, Map<String, dynamic> payload) {
    final reference = (payload['order_number'] ?? payload['order_id'] ?? '').toString();
    final suffix = reference.isEmpty ? '' : ' · $reference';
    switch (kind) {
      case 'marketplace.order.placed':
      case 'commerce.order.placed':
      case 'order.placed':
        return 'A new marketplace order was placed$suffix';
      case 'marketplace.order.paid':
      case 'commerce.order.paid':
      case 'order.paid':
        return 'Marketplace order payment confirmed$suffix';
      case 'marketplace.order.shipped':
      case 'commerce.order.shipped':
      case 'delivery.dispatched':
        return 'Marketplace order dispatched$suffix';
      case 'marketplace.order.delivered':
      case 'commerce.order.delivered':
      case 'delivery.delivered':
        return 'Marketplace order delivered$suffix';
      case 'marketplace.refund.requested':
      case 'commerce.refund.requested':
      case 'refund.requested':
        return 'A marketplace refund was requested$suffix';
      case 'marketplace.refund.completed':
      case 'commerce.refund.completed':
      case 'refund.completed':
        return 'Marketplace refund completed$suffix';
      case 'seller.verification.approved':
        return 'Your seller account is verified';
      case 'seller.verification.rejected':
        return 'Seller verification needs attention';
      default:
        return 'Marketplace update$suffix';
    }
  }

  Future<void> _openNotification(Map<String, dynamic> item) async {
    await _markRead(item);
    if (!mounted) return;
    final kind = (item['kind'] ?? '').toString().toLowerCase();
    final postId = (item['post_id'] ?? '').toString();
    if (kind == 'social.moderation.review.approved' ||
        kind == 'social.moderation.review.rejected') {
      final approved = kind.endsWith('.approved');
      if (!approved && mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Post review update'),
            content: const Text(
              'Your submission was reviewed and was not approved for publication. You can edit your content and submit a new post that follows Testagram community rules.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      } else if (approved && postId.isNotEmpty && mounted) {
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => PostDetailScreen(api: widget.api, postId: postId),
        ));
      }
      return;
    }
    if (kind.startsWith('wallet.')) {
      final rawPayload = item['payload'];
      final payload = rawPayload is Map
          ? Map<String, dynamic>.from(rawPayload)
          : <String, dynamic>{};
      final reference = (payload['transfer_id'] ??
              payload['topup_id'] ??
              payload['withdrawal_id'] ??
              payload['transaction_id'] ??
              item['entity_id'] ??
              '')
          .toString();
      if (reference.isNotEmpty) {
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => WalletTransactionDetailScreen(
            api: widget.api,
            transactionReference: reference,
          ),
        ));
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This wallet notification has no transaction reference.')),
        );
      }
      return;
    }
    // Any non-wallet notification carrying a post reference should open the
    // referenced post. This covers replies, comments, likes, reposts and future
    // post-linked notification kinds without hard-coding every event name.
    if (postId.isNotEmpty) {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PostDetailScreen(api: widget.api, postId: postId),
      ));
    }
  }

  Future<void> _markRead(Map<String, dynamic> item) async {
    final id = (item['id'] ?? '').toString();
    if (id.isEmpty || item['read_at'] != null || _marking.contains(id)) return;
    setState(() => _marking.add(id));
    try {
      await widget.api.markNotificationRead(id);
      if (mounted) {
        setState(() {
          item['read_at'] = DateTime.now().toUtc().toIso8601String();
          if (_unreadCount > 0) _unreadCount--;
          final category = (item['category'] ?? 'system').toString();
          if ((_categoryUnreadCounts[category] ?? 0) > 0) {
            _categoryUnreadCounts[category] = _categoryUnreadCounts[category]! - 1;
          }
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _marking.remove(id));
    }
  }

  void _toggleUnreadOnly(bool value) {
    if (_unreadOnly == value) return;
    setState(() {
      _unreadOnly = value;
      _cursor = null;
      _hasMore = true;
    });
    _load(reset: true);
  }

  void _selectCategory(String category) {
    if (_category == category) return;
    setState(() {
      _category = category;
      _cursor = null;
      _hasMore = true;
    });
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: TestagramAppBar(
      title: _unreadCount > 0 ? 'Notifications · $_unreadCount' : 'Notifications',
      actions: [
        IconButton(
          onPressed: _loading ? null : () => _load(reset: true),
          icon: const Icon(Icons.refresh_rounded),
          tooltip: 'Refresh notifications',
        ),
      ],
    ),
    body: Column(
      children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: Text('Unread${_unreadCount > 0 ? ' · $_unreadCount' : ''}'),
                  selected: _unreadOnly,
                  onSelected: _toggleUnreadOnly,
                ),
              ),
              for (final option in const [
                ('all', 'All'), ('mentions', 'Mentions'), ('likes', 'Likes'),
                ('follows', 'Follows'), ('replies', 'Replies'), ('reposts', 'Reposts'),
                ('messages', 'Messages'), ('wallet', 'Wallet'), ('commerce', 'Orders & marketplace'), ('system', 'System'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(option.$1 == 'all'
                        ? '${option.$2}${_unreadCount > 0 ? ' · $_unreadCount' : ''}'
                        : '${option.$2}${(_categoryUnreadCounts[option.$1] ?? 0) > 0 ? ' · ${_categoryUnreadCounts[option.$1]}' : ''}'),
                    selected: _category == option.$1,
                    onSelected: (_) => _selectCategory(option.$1),
                  ),
                ),
            ],
          ),
        ),
        Expanded(child: RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: _loading && _items.isEmpty
        ? ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            TestagramStateView(
              icon: Icons.notifications_none_rounded,
              title: 'Loading notifications',
              message: 'Checking for new activity.',
              loading: true,
            ),
          ],
        )
        : _error != null && _items.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                TestagramStateView(
                  icon: Icons.cloud_off_outlined,
                  title: 'Notifications could not load',
                  message: _error!,
                  actionLabel: 'Retry',
                  onAction: () => _load(reset: true),
                ),
              ],
            )
          : _items.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  TestagramStateView(
                    icon: Icons.notifications_none_rounded,
                    title: 'You are all caught up',
                    message: 'New replies, follows and other activity will appear here.',
                  ),
                ],
              )
            : ListView.separated(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _items.length + (_loading || _hasMore ? 1 : 0),
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  if (index == _items.length) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(child: _loading ? const CircularProgressIndicator() : TextButton(onPressed: _load, child: const Text('Load more'))),
                    );
                  }
                  final item = _items[index];
                  final actor = item['actor'];
                  final actorName = actor is Map ? (actor['display_name'] ?? actor['username'] ?? 'Someone') : 'Testagram';
                  final rawKind = (item['kind'] ?? 'activity').toString().toLowerCase();
                  final kind = rawKind.replaceAll('_', ' ');
                  final rawPayload = item['payload'];
                  final payload = rawPayload is Map
                      ? Map<String, dynamic>.from(rawPayload)
                      : <String, dynamic>{};
                  final walletAmount = (payload['amount_kes'] ??
                          payload['amount'] ??
                          '')
                      .toString();
                  final title = rawKind == 'social.moderation.review.approved'
                      ? 'Your post was approved and published'
                      : rawKind == 'social.moderation.review.rejected'
                          ? 'Your post was not approved for publication'
                          : rawKind == 'mention'
                              ? '$actorName mentioned you in a post'
                              : rawKind.startsWith('wallet.')
                          ? _walletNotificationTitle(rawKind, walletAmount)
                          : rawKind == 'social.reactions.aggregated'
                              ? 'People reacted to your post'
                              : (rawKind.startsWith('marketplace.') || rawKind.startsWith('commerce.') || rawKind.startsWith('order.') || rawKind.startsWith('delivery.') || rawKind.startsWith('refund.') || rawKind.startsWith('seller.'))
                                  ? _commerceNotificationTitle(rawKind, payload)
                                  : '$actorName $kind';
                  final unread = item['read_at'] == null;
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: unread ? Theme.of(context).colorScheme.primaryContainer : null,
                      child: Icon(_notificationIcon((item['kind'] ?? '').toString())),
                    ),
                    title: Text(title),
                    subtitle: Text((item['created_at'] ?? '').toString()),
                    trailing: unread
                      ? _marking.contains((item['id'] ?? '').toString())
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : IconButton(
                            tooltip: 'Mark as read',
                            onPressed: () => _markRead(item),
                            icon: const Icon(Icons.done_all_rounded),
                          )
                      : null,
                    onTap: () => _openNotification(item),
                  );
                },
              ),
    )),
      ],
    ),
  );
}
