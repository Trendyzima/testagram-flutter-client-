import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import '../../core/main_api_client.dart';
import '../../core/widgets/testagram_app_bar.dart';
import '../../core/widgets/testagram_state_view.dart';
import 'conversation_screen.dart';

class DirectMessagesScreen extends StatefulWidget {
  const DirectMessagesScreen({super.key, required this.api, this.mainApiClient});
  final BackendApi api;
  final MainApiClient? mainApiClient;

  @override
  State<DirectMessagesScreen> createState() => _DirectMessagesScreenState();
}

class _DirectMessagesScreenState extends State<DirectMessagesScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  late final MainApiClient _mainApi;
  bool _ownsMainApi = false;
  String? _error;

  Map<String, dynamic> _data(Map<String, dynamic> response) {
    final value = response['data'];
    return value is Map ? Map<String, dynamic>.from(value) : response;
  }

  List<Map<String, dynamic>> _rows(Map<String, dynamic> response) {
    final data = _data(response);
    final raw = data['items'];
    return raw is List
        ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
  }

  @override
  void initState() {
    super.initState();
    _mainApi = widget.mainApiClient ?? MainApiClient(api: widget.api);
    _ownsMainApi = widget.mainApiClient == null;
    _load();
  }

  @override
  void dispose() {
    if (_ownsMainApi) _mainApi.close();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final result = await _mainApi.listConversations();
      if (mounted) setState(() => _items = _rows(result));
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _conversationTitle(Map<String, dynamic> item) {
    final title = (item['title'] ?? '').toString().trim();
    if (title.isNotEmpty) return title;
    // The Backend supplies other_members specifically for display so the
    // signed-in user is not accidentally listed as their own chat partner.
    final otherMembers = item['other_members'];
    final displayMembers = otherMembers is List ? otherMembers : item['members'];
    if (displayMembers is List) {
      final names = displayMembers.whereType<Map>().map((m) =>
        (m['display_name'] ?? m['username'] ?? '').toString().trim()
      ).where((v) => v.isNotEmpty).toList();
      if (names.isNotEmpty) return names.join(', ');
    }
    return item['kind'] == 'group' ? 'Group conversation' : 'Direct message';
  }

  String _activityLabel(Map<String, dynamic> item) {
    final latest = item['latest_message'];
    final raw = (latest is Map ? latest['created_at'] : null) ??
        item['updated_at'] ?? '';
    final timestamp = DateTime.tryParse(raw.toString());
    if (timestamp == null) return '';
    final local = timestamp.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return 'Updated $hour:$minute';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: TestagramAppBar(
      title: 'Messages',
      actions: [
        IconButton(tooltip: 'Secure messaging is not available yet', onPressed: null, icon: const Icon(Icons.lock_outline)),
        IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _load,
      child: _loading && _items.isEmpty
        ? ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const [
              TestagramStateView(
                icon: Icons.forum_outlined,
                title: 'Loading conversations',
                message: 'Checking your private inbox.',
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
                  title: 'Inbox could not load',
                  message: _error!,
                  actionLabel: 'Retry',
                  onAction: _load,
                ),
              ],
            )
          : _items.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  TestagramStateView(
                    icon: Icons.forum_outlined,
                    title: 'Your inbox starts here',
                    message: 'Existing conversations are shown read-only. New conversations and secure sending remain paused until verified device keys and end-to-end encryption are available.',
                  ),
                ],
              )
            : ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _items.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  final unread = int.tryParse((item['unread_count'] ?? 0).toString()) ?? 0;
                  final activity = _activityLabel(item);
                  return ListTile(
                    leading: CircleAvatar(child: Icon(item['kind'] == 'group' ? Icons.groups_outlined : Icons.person_outline)),
                    title: Text(_conversationTitle(item), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      'Open conversation${activity.isEmpty ? '' : ' · $activity'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: unread > 0 ? CircleAvatar(radius: 12, child: Text('$unread', style: const TextStyle(fontSize: 11))) : const Icon(Icons.chevron_right),
                    onTap: () async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => ConversationScreen(
                          api: widget.api,
                          mainApiClient: _mainApi,
                          conversationId: (item['id'] ?? '').toString(),
                          title: _conversationTitle(item),
                        ),
                      ));
                      if (mounted) _load();
                    },
                  );
                },
              ),
    ),
  );
}
