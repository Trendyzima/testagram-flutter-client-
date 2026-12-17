// LEGACY MIGRATION ONLY: MainShell routes creator video links to the unified Blogger video feed.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/app_config.dart';
import '../../core/backend_api.dart';
import 'video_feed_screen.dart';

class CreatorVideoChannelScreen extends StatefulWidget {
  const CreatorVideoChannelScreen({
    super.key,
    required this.api,
    required this.channelId,
  });

  final BackendApi api;
  final String channelId;

  @override
  State<CreatorVideoChannelScreen> createState() => _CreatorVideoChannelScreenState();
}

class _CreatorVideoChannelScreenState extends State<CreatorVideoChannelScreen> {
  Map<String, dynamic>? _channel;
  bool _loading = true;
  bool _subscribed = false;
  bool _subscriptionBusy = false;
  String? _error;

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
      final channel = await widget.api.getPublicVideoChannel(widget.channelId);
      if (!mounted) return;
      setState(() => _channel = channel);
      try {
        final subscriptions = await widget.api.getCreatorVideoChannelSubscriptions();
        if (mounted) setState(() => _subscribed = subscriptions.contains(widget.channelId));
      } catch (_) {
        // Public channel detail remains available to signed-out viewers.
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _copyChannelLink() async {
    final site = Uri.parse(AppConfig.siteUrl);
    final link = site.replace(
      path: '/channel/${Uri.encodeComponent(widget.channelId)}',
      query: '',
      fragment: '',
    ).toString();
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Creator channel link copied.')),
    );
  }

  Future<void> _toggleSubscription() async {
    if (_subscriptionBusy || _channel == null) return;
    final wasSubscribed = _subscribed;
    setState(() => _subscriptionBusy = true);
    try {
      if (wasSubscribed) {
        await widget.api.unsubscribeFromCreatorVideoChannel(widget.channelId);
      } else {
        await widget.api.subscribeToCreatorVideoChannel(widget.channelId);
      }
      if (!mounted) return;
      setState(() {
        _subscribed = !wasSubscribed;
        final currentChannel = _channel;
        if (currentChannel != null) {
          final current = (currentChannel['subscriber_count'] as num?)?.toInt() ?? 0;
          final next = current + (wasSubscribed ? -1 : 1);
          currentChannel['subscriber_count'] = next < 0 ? 0 : next;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(wasSubscribed ? 'Unsubscribed from channel.' : 'Subscribed to channel.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _subscriptionBusy = false);
    }
  }

  List<Map<String, dynamic>> get _videos {
    final raw = _channel?['videos'];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final channel = _channel;
    return Scaffold(
      appBar: AppBar(
        title: Text(channel?['name']?.toString() ?? 'Creator channel'),
        actions: [
          IconButton(
            tooltip: 'Copy channel link',
            onPressed: _copyChannelLink,
            icon: const Icon(Icons.share_rounded),
          ),
          IconButton(
            tooltip: 'Refresh channel',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading && channel == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && channel == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : channel == null
                  ? const Center(child: Text('This creator channel is unavailable.'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    channel['name']?.toString() ?? 'Creator channel',
                                    style: Theme.of(context).textTheme.headlineSmall,
                                  ),
                                  if ((channel['handle'] ?? '').toString().isNotEmpty)
                                    Text(
                                      '@${channel['handle']}',
                                      style: Theme.of(context).textTheme.bodyMedium,
                                    ),
                                  if ((channel['description'] ?? '').toString().isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    Text(channel['description'].toString()),
                                  ],
                                  const SizedBox(height: 14),
                                  Row(
                                    children: [
                                      _ChannelMetric(
                                        icon: Icons.people_outline,
                                        value: _count(channel['subscriber_count']),
                                        label: 'Subscribers',
                                      ),
                                      const SizedBox(width: 24),
                                      _ChannelMetric(
                                        icon: Icons.video_library_outlined,
                                        value: _count(channel['video_count']),
                                        label: 'Videos',
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  FilledButton.icon(
                                    onPressed: _subscriptionBusy ? null : _toggleSubscription,
                                    icon: Icon(_subscribed ? Icons.check_rounded : Icons.add_rounded),
                                    label: Text(_subscriptionBusy
                                        ? 'Please wait'
                                        : _subscribed ? 'Subscribed' : 'Subscribe'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text('Public videos', style: Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: 8),
                          if (_error != null) Text(_error!),
                          if (_videos.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 28),
                              child: Center(child: Text('This channel has no public videos yet.')),
                            )
                          else
                            ..._videos.asMap().entries.map((entry) {
                              final index = entry.key;
                              final video = entry.value;
                              return Card(
                                child: ListTile(
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => VideoFeedScreen(
                                        api: widget.api,
                                        videoApiBaseUri: null,
                                        initialVideos: _videos,
                                        initialIndex: index,
                                      ),
                                    ),
                                  ),
                                  leading: const CircleAvatar(
                                    child: Icon(Icons.play_arrow_rounded),
                                  ),
                                  title: Text(video['title']?.toString() ?? 'Untitled video'),
                                  subtitle: Text(
                                    '${_duration(video['duration_ms'])}  •  ${_count(video['views'])} views  •  ${_count(video['likes'])} likes',
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
    );
  }

  static String _count(dynamic raw) {
    final value = (raw as num?)?.toInt() ?? 0;
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return '$value';
  }

  static String _duration(dynamic raw) {
    final seconds = ((raw as num?)?.toInt() ?? 0) ~/ 1000;
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

class _ChannelMetric extends StatelessWidget {
  const _ChannelMetric({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 6),
          Text('$value $label'),
        ],
      );
}
