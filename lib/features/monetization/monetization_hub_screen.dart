import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import '../wallet/wallet_screen.dart';
import '../wallet/transfer_idempotency.dart';
import 'creator_tip_screen.dart';

class MonetizationHubScreen extends StatelessWidget {
  const MonetizationHubScreen({
    super.key,
    required this.api,
    this.creatorTipAttemptStore,
  });

  final BackendApi api;
  final WalletTransferAttemptStore? creatorTipAttemptStore;

  static const _features = <_MonetizationFeature>[
    _MonetizationFeature(
      title: 'Ad campaigns',
      subtitle: 'Create campaigns, manage budgets and review delivery',
      icon: Icons.campaign_outlined,
      detail:
          'Campaign creation, audience controls, budget reservation, ad review and delivery reporting need authenticated Backend contracts.',
    ),
    _MonetizationFeature(
      title: 'Creator earnings',
      subtitle: 'Revenue statements and creator analytics',
      icon: Icons.insights_outlined,
      detail:
          'Creator earnings need a reconciled revenue ledger, source attribution, statement history and owner-scoped analytics.',
    ),
    _MonetizationFeature(
      title: 'Premium membership',
      subtitle: 'Membership plans and account entitlements',
      icon: Icons.workspace_premium_outlined,
      detail:
          'Premium access needs a verified entitlement source, billing lifecycle, renewal and cancellation handling.',
    ),
    _MonetizationFeature(
      title: 'Subscriptions',
      subtitle: 'Support creators with recurring memberships',
      icon: Icons.subscriptions_outlined,
      detail:
          'Creator subscriptions need plan management, recurring payment state, subscriber access checks and cancellation/refund rules.',
    ),
    _MonetizationFeature(
      title: 'Promotions and boosts',
      subtitle: 'Promote eligible posts with transparent budgets',
      icon: Icons.rocket_launch_outlined,
      detail:
          'Promotions need eligibility and moderation checks, budget holds, delivery limits, spend reconciliation and performance reporting.',
    ),
    _MonetizationFeature(
      title: 'Payouts',
      subtitle: 'Manage verified payout destinations and withdrawals',
      icon: Icons.account_balance_outlined,
      detail:
          'Payouts need verified payee ownership, risk review, approval controls, immutable ledger entries and provider reconciliation.',
    ),
    _MonetizationFeature(
      title: 'Gifts and tips',
      subtitle: 'Send one-time KES tips to creators from your wallet',
      icon: Icons.card_giftcard_outlined,
      detail:
          'One-time KES wallet tips use recipient resolution, explicit confirmation and idempotent ledger transfers. Recipient opt-in, fee disclosure, refunds and live financial acceptance remain outstanding.',
    ),
  ];

  void _openWallet(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WalletScreen(api: api),
      ),
    );
  }

  void _openFeature(BuildContext context, _MonetizationFeature feature) {
    if (feature.title == 'Gifts and tips') {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CreatorTipScreen(
            api: api,
            attemptStore: creatorTipAttemptStore,
          ),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _MonetizationFeatureScreen(feature: feature),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Monetization')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              Text(
                'Your money and creator tools',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                'Manage your Testagram wallet and explore creator revenue tools. Each service is shown with its real integration status.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              CreatorAnalyticsSummaryCard(api: api),
              const SizedBox(height: 12),
              CreatorEarningsSummaryCard(api: api),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.account_balance_wallet_outlined),
                  ),
                  title: const Text('Wallet'),
                  subtitle: const Text(
                    'Balance, M-Pesa top-ups, transfers and transaction history',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _openWallet(context),
                ),
              ),
              const SizedBox(height: 18),
              Text('Creator and monetization tools',
                  style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              for (final feature in _features)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(child: Icon(feature.icon)),
                    title: Text(feature.title),
                    subtitle: Text(feature.subtitle),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openFeature(context, feature),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                'Unavailable tools are deliberately gated. Testagram will not display invented earnings, campaign results, subscriber counts or payout balances.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MonetizationFeature {
  const _MonetizationFeature({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.detail,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final String detail;
}

class _MonetizationFeatureScreen extends StatelessWidget {
  const _MonetizationFeatureScreen({required this.feature});

  final _MonetizationFeature feature;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(feature.title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_clock_outlined,
                  size: 48,
                  color: theme.colorScheme.secondary,
                ),
                const SizedBox(height: 16),
                Text('Backend integration required',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center),
                const SizedBox(height: 10),
                Text(feature.detail, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                Text(
                  'This page is reserved and navigable, but the workflow is not enabled. No payment, entitlement or earnings action has been simulated.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}



class CreatorAnalyticsSummaryCard extends StatefulWidget {
  const CreatorAnalyticsSummaryCard({super.key, required this.api});
  final BackendApi api;

  @override
  State<CreatorAnalyticsSummaryCard> createState() =>
      _CreatorAnalyticsSummaryCardState();
}

class _CreatorAnalyticsSummaryCardState
    extends State<CreatorAnalyticsSummaryCard> {
  Map<String, dynamic>? _analytics;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final value = await widget.api.getCreatorAnalytics();
      if (!mounted) return;
      final rawTotals = value['totals'];
      setState(() {
        _analytics = {
          ...value,
          'totals': rawTotals is Map
              ? Map<String, dynamic>.from(rawTotals)
              : <String, dynamic>{},
        };
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  int _number(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  Widget _metric(String label, Object? raw, IconData icon) {
    final value = _number(raw);
    return SizedBox(
      width: 142,
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.secondary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value.toString(),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(label, style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totals = _analytics?['totals'] is Map
        ? _analytics!['totals'] as Map<String, dynamic>
        : <String, dynamic>{};
    final topPosts = _analytics?['topPosts'] is List
        ? (_analytics!['topPosts'] as List)
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .take(5)
            .toList()
        : <Map<String, dynamic>>[];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: _loading
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(),
                ),
              )
            : _error != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Creator activity', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(_error!, style: theme.textTheme.bodySmall),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Creator activity', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        'Measured activity on your connected Blogger-owned posts.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 12,
                        runSpacing: 14,
                        children: [
                          _metric('Posts', totals['posts'], Icons.article_outlined),
                          _metric('Followers', totals['followers'], Icons.people_outline),
                          _metric('Following', totals['following'], Icons.person_add_alt_outlined),
                          _metric('Views', totals['views'], Icons.visibility_outlined),
                          _metric('Likes', totals['likes'], Icons.favorite_border),
                          _metric('Reposts', totals['reposts'], Icons.repeat),
                          _metric('Replies', totals['comments'], Icons.chat_bubble_outline),
                          _metric('Bookmarks', totals['bookmarks'], Icons.bookmark_border),
                        ],
                      ),
                      if (topPosts.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('Top posts', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        for (final post in topPosts)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              (post['title'] ?? 'Untitled post').toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${_number(post['views'])} views · ${_number(post['likes'])} likes · ${_number(post['reposts'])} reposts',
                            ),
                          ),
                      ],
                      const SizedBox(height: 4),
                      TextButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh activity'),
                      ),
                    ],
                  ),
      ),
    );
  }
}


class CreatorEarningsSummaryCard extends StatefulWidget {
  const CreatorEarningsSummaryCard({super.key, required this.api});
  final BackendApi api;

  @override
  State<CreatorEarningsSummaryCard> createState() =>
      _CreatorEarningsSummaryCardState();
}

class _CreatorEarningsSummaryCardState
    extends State<CreatorEarningsSummaryCard> {
  Map<String, dynamic>? _summary;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await widget.api.getCreatorEarningsSummary();
      if (!mounted) return;
      setState(() {
        _summary = value;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  String _kes(Object? raw) {
    final minor = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
    final shillings = minor ~/ 100;
    final cents = (minor % 100).abs().toString().padLeft(2, '0');
    final grouped = shillings.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return 'KES $grouped.$cents';
  }

  Widget _amount(String label, Object? value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelSmall),
      const SizedBox(height: 4),
      Text(_kes(value), style: Theme.of(context).textTheme.titleMedium),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: _loading
            ? const Center(child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(),
              ))
            : _error != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Creator wallet', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(_error!, style: theme.textTheme.bodySmall),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(onPressed: _load, child: const Text('Retry')),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.account_balance_wallet_outlined),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text('Creator wallet', style: theme.textTheme.titleMedium),
                          ),
                          const Chip(label: Text('KES')),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 22,
                        runSpacing: 16,
                        children: [
                          _amount('Available', _summary?['availableMinor']),
                          _amount('Reserved', _summary?['reservedMinor']),
                          _amount('Pending', _summary?['pendingMinor']),
                          _amount('Lifetime earned', _summary?['lifetimeEarnedMinor']),
                          _amount('Lifetime withdrawn', _summary?['lifetimePaidMinor']),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Advertising: not live yet · Withdrawals: not enabled',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
      ),
    );
  }
}
