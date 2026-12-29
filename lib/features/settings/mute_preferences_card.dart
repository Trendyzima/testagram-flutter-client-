import 'package:material_ui/material_ui.dart';

import '../../core/main_blogger_api.dart';

class MutePreferencesCard extends StatefulWidget {
  const MutePreferencesCard({
    super.key,
    required this.api,
    required this.currentUserId,
  });

  final MainBloggerApi api;
  final String currentUserId;

  @override
  State<MutePreferencesCard> createState() => _MutePreferencesCardState();
}

class _MutePreferencesCardState extends State<MutePreferencesCard> {
  final _memberSearch = TextEditingController();
  final _keywordDraft = TextEditingController();
  List<Map<String, dynamic>> _mutedUsers = const [];
  List<Map<String, dynamic>> _searchResults = const [];
  List<String> _keywords = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _memberSearch.dispose();
    _keywordDraft.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = await widget.api.getMutePreferences();
      final users = response['users'];
      final keywords = response['keywords'];
      if (!mounted) return;
      setState(() {
        _mutedUsers = users is List
            ? users.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
            : [];
        _keywords = keywords is List
            ? keywords.whereType<Map>()
                .map((item) => (item['keyword'] ?? '').toString().trim())
                .where((value) => value.isNotEmpty).toSet().toList()
            : [];
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _search() async {
    final query = _memberSearch.text.trim();
    if (query.length < 2 || _busy) return;
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final response = await widget.api.searchMembers(query);
      final raw = response['members'];
      final existing = _mutedUsers.map((user) => (user['id'] ?? '').toString()).toSet();
      final results = raw is List
          ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
              .where((item) {
                final id = (item['id'] ?? '').toString();
                return id.isNotEmpty && id != widget.currentUserId && !existing.contains(id);
              }).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _searchResults = results);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeMember(Map<String, dynamic> member, bool muted) async {
    final id = (member['id'] ?? '').toString();
    if (id.isEmpty || _busy) return;
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      await widget.api.setMutedMember(userId: id, muted: muted);
      if (!mounted) return;
      setState(() {
        if (muted) {
          _mutedUsers = [
            ..._mutedUsers,
            {
              'id': id,
              'display_name': member['display_name'] ?? member['displayName'] ?? 'Member',
              'avatar_url': member['avatar_url'] ?? member['avatarUrl'],
              'username': member['username'],
              'profile_url': member['profile_url'] ?? member['profileUrl'],
            },
          ];
          _notice = 'Account muted. Their posts are hidden from eligible feeds.';
        } else {
          _mutedUsers = _mutedUsers.where((item) => item['id'] != id).toList();
          _notice = 'Account unmuted.';
        }
        _searchResults = _searchResults.where((item) => item['id'] != id).toList();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveKeyword({required bool muted, String? value}) async {
    final keyword = (value ?? _keywordDraft.text).trim().toLowerCase();
    if (keyword.length < 2 || keyword.length > 80 || _busy) return;
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      await widget.api.setMutedKeyword(keyword: keyword, muted: muted);
      if (!mounted) return;
      setState(() {
        if (muted) {
          _keywords = {..._keywords, keyword}.toList()..sort();
          _keywordDraft.clear();
          _notice = 'Keyword muted across eligible feeds and discovery.';
        } else {
          _keywords = _keywords.where((item) => item != keyword).toList();
          _notice = 'Keyword mute removed.';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _memberTile(Map<String, dynamic> member, {required bool muted}) {
    final name = (member['display_name'] ?? member['displayName'] ?? 'Member').toString();
    final username = (member['username'] ?? '').toString();
    final avatar = (member['avatar_url'] ?? member['avatarUrl'] ?? '').toString();
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 18,
        backgroundImage: avatar.startsWith('https://') ? NetworkImage(avatar) : null,
        child: avatar.startsWith('https://') ? null : const Icon(Icons.person_outline, size: 18),
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: username.isEmpty ? null : Text('@' + username),
      trailing: TextButton(
        onPressed: _busy ? null : () => _changeMember(member, !muted),
        child: Text(muted ? 'Unmute' : 'Mute'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.volume_off_rounded),
              const SizedBox(width: 8),
              Expanded(child: Text('Muted accounts & keywords', style: theme.textTheme.titleMedium)),
              IconButton(
                tooltip: 'Refresh mute preferences',
                onPressed: _loading || _busy ? null : _load,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ]),
            const Text('Mutes are private. They do not notify the other member or change who you follow.'),
            const SizedBox(height: 12),
            TextField(
              controller: _memberSearch,
              minLines: 1,
              maxLines: 1,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: 'Find a member to mute',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Search members',
                  onPressed: _busy ? null : _search,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _search(),
            ),
            if (_searchResults.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Search results', style: theme.textTheme.labelLarge),
              for (final member in _searchResults) _memberTile(member, muted: false),
            ],
            const Divider(height: 24),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text('Muted members (' + _mutedUsers.length.toString() + ')'),
              initiallyExpanded: false,
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (!_loading && _mutedUsers.isEmpty)
                  const ListTile(contentPadding: EdgeInsets.zero, title: Text('No muted members.')),
                for (final member in _mutedUsers) _memberTile(member, muted: true),
              ],
            ),
            const Divider(height: 24),
            Text('Muted words and phrases', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            TextField(
              controller: _keywordDraft,
              maxLength: 80,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Add a word or phrase',
                helperText: '2–80 characters. Matching content is filtered from eligible feeds.',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _saveKeyword(muted: true),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: _busy || _keywordDraft.text.trim().length < 2
                    ? null
                    : () => _saveKeyword(muted: true),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Mute keyword'),
              ),
            ),
            if (_keywords.isEmpty && !_loading)
              const Text('No muted words or phrases.'),
            if (_keywords.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final keyword in _keywords)
                    InputChip(
                      label: Text(keyword),
                      onDeleted: _busy ? null : () => _saveKeyword(muted: false, value: keyword),
                    ),
                ],
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ),
            if (_notice != null) Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_notice!, style: TextStyle(color: theme.colorScheme.primary)),
            ),
          ],
        ),
      ),
    );
  }
}
