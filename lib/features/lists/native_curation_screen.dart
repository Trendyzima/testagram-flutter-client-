import 'package:material_ui/material_ui.dart';

import '../../core/main_blogger_api.dart';

class NativeCurationScreen extends StatefulWidget {
  const NativeCurationScreen({super.key, required this.api});
  final MainBloggerApi api;

  @override
  State<NativeCurationScreen> createState() => _NativeCurationScreenState();
}

class _NativeCurationScreenState extends State<NativeCurationScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _lists = const [];
  List<Map<String, dynamic>> _packs = const [];
  List<Map<String, dynamic>> _feeds = const [];
  String _search = '';
  final Set<String> _expandedLists = <String>{};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _rows(dynamic value) => value is List
      ? value.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
      : <Map<String, dynamic>>[];

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = await widget.api.getCuration();
      Map<String, dynamic> feedResponse = <String, dynamic>{};
      try {
        feedResponse = await widget.api.getCustomFeeds();
      } catch (_) {
        // Lists and starter packs remain usable if optional feed discovery is unavailable.
      }
      if (!mounted) return;
      setState(() {
        _lists = _rows(response['lists']);
        _packs = _rows(response['packs']);
        _feeds = _rows(feedResponse['feeds']);
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _error = error.toString(); _loading = false; });
    }
  }

  Future<void> _createList() async {
    final name = TextEditingController();
    final description = TextEditingController();
    var visibility = 'private';
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Create a people list'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, autofocus: true, maxLength: 60, onChanged: (_) => setDialogState(() {}),
                decoration: const InputDecoration(labelText: 'List name', hintText: 'e.g. East African tech voices')),
              const SizedBox(height: 10),
              TextField(controller: description, maxLength: 240, maxLines: 3,
                decoration: const InputDecoration(labelText: 'What connects these people?')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: visibility,
                decoration: const InputDecoration(labelText: 'Visibility'),
                items: const [
                  DropdownMenuItem(value: 'private', child: Text('Private · only me')),
                  DropdownMenuItem(value: 'public', child: Text('Public · discoverable')),
                ],
                onChanged: (value) { if (value != null) setDialogState(() => visibility = value); },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: name.text.trim().length < 2 ? null : () => Navigator.pop(dialogContext, true),
              child: const Text('Create list'),
            ),
          ],
        ),
      ),
    );
    if (created != true) { name.dispose(); description.dispose(); return; }
    setState(() => _busy = true);
    try {
      await widget.api.createCurationList(name: name.text, description: description.text, visibility: visibility);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your list is ready.')));
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not create list: $error')));
    } finally {
      name.dispose(); description.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manageMembers(Map<String, dynamic> list) async {
    final listId = (list['id'] ?? '').toString();
    if (listId.isEmpty || list['is_owner'] != 1) return;
    final query = TextEditingController();
    var results = <Map<String, dynamic>>[];
    var searching = false;
    var dialogBusy = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> search() async {
            if (query.text.trim().length < 2 || searching) return;
            setDialogState(() => searching = true);
            try {
              final response = await widget.api.searchMembers(query.text.trim());
              if (!dialogContext.mounted) return;
              final raw = response['members'];
              setDialogState(() {
                results = _rows(raw).take(15).toList();
                searching = false;
              });
            } catch (error) {
              if (dialogContext.mounted) {
                setDialogState(() => searching = false);
                ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('Member search failed: $error')));
              }
            }
          }

          Future<void> add(Map<String, dynamic> member) async {
            if (dialogBusy) return;
            setDialogState(() => dialogBusy = true);
            try {
              await widget.api.setCurationListMember(
                listId: listId,
                userId: (member['id'] ?? '').toString(),
                included: true,
              );
              await _load();
              if (!dialogContext.mounted) return;
              setDialogState(() {
                final id = (member['id'] ?? '').toString();
                results.removeWhere((item) => (item['id'] ?? '').toString() == id);
                dialogBusy = false;
              });
            } catch (error) {
              if (dialogContext.mounted) {
                setDialogState(() => dialogBusy = false);
                ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('Could not add member: $error')));
              }
            }
          }

          return AlertDialog(
            title: Text('Add people to ${list['name'] ?? 'your list'}'),
            content: SizedBox(
              width: 420,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  controller: query,
                  decoration: InputDecoration(
                    labelText: 'Search members',
                    suffixIcon: IconButton(
                      tooltip: 'Search',
                      onPressed: searching ? null : search,
                      icon: searching ? const CircularProgressIndicator() : const Icon(Icons.search),
                    ),
                  ),
                  onSubmitted: (_) => search(),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final member in results)
                        ListTile(
                          title: Text((member['display_name'] ?? 'Testagram member').toString()),
                          subtitle: Text('@${member['username'] ?? 'member'}'),
                          trailing: IconButton(
                            tooltip: 'Add to list',
                            onPressed: dialogBusy ? null : () => add(member),
                            icon: const Icon(Icons.person_add_alt_1),
                          ),
                        ),
                    ],
                  ),
                ),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Done'))],
          );
        },
      ),
    );
    query.dispose();
  }

  Future<void> _removeMember(String listId, String userId) async {
    setState(() => _busy = true);
    try {
      await widget.api.setCurationListMember(listId: listId, userId: userId, included: false);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not remove member: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteList(Map<String, dynamic> list) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this list?'),
        content: const Text('Members will not be unfollowed. Only this curated list is deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteCurationList((list['id'] ?? '').toString());
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete list: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _followPack(Map<String, dynamic> pack) async {
    setState(() => _busy = true);
    try {
      final response = await widget.api.followCurationStarterPack((pack['id'] ?? '').toString());
      final followed = response['followed'] ?? 0;
      final feeds = response['followedFeeds'] ?? 0;
      final already = response['alreadyFollowing'] ?? 0;
      final alreadyFeeds = response['alreadyFollowingFeeds'] ?? 0;
      final skipped = response['skipped'] ?? 0;
      if (!mounted) return;
      final summary = StringBuffer('Followed $followed new people and $feeds new feeds');
      if (already > 0) summary.write(' · already following $already people');
      if (alreadyFeeds > 0) summary.write(' · already following $alreadyFeeds feeds');
      if (skipped > 0) summary.write(' · $skipped private or unavailable accounts skipped');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$summary.')));
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not follow starter pack: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deletePack(Map<String, dynamic> pack) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this starter pack?'),
        content: const Text('Existing follows are independent and will not be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteCurationStarterPack((pack['id'] ?? '').toString());
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete starter pack: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createPack() async {
    final name = TextEditingController();
    final description = TextEditingController();
    final search = TextEditingController();
    final selected = <Map<String, dynamic>>[];
    final selectedFeedIds = <String>[];
    var visibility = 'public';
    var results = <Map<String, dynamic>>[];
    var searching = false;
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> findMembers() async {
            if (search.text.trim().length < 2 || searching) return;
            setDialogState(() => searching = true);
            try {
              final response = await widget.api.searchMembers(search.text.trim());
              if (!dialogContext.mounted) return;
              setDialogState(() {
                results = _rows(response['members']).take(15).toList();
                searching = false;
              });
            } catch (error) {
              if (dialogContext.mounted) {
                setDialogState(() => searching = false);
                ScaffoldMessenger.of(dialogContext).showSnackBar(SnackBar(content: Text('Member search failed: $error')));
              }
            }
          }

          return AlertDialog(
            title: const Text('Build a starter pack'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(controller: name, autofocus: true, maxLength: 60, onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(labelText: 'Pack name', hintText: 'e.g. Kenya’s next builders')),
                  const SizedBox(height: 8),
                  TextField(controller: description, maxLength: 240, maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Why follow these people?')),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: visibility,
                    decoration: const InputDecoration(labelText: 'Visibility'),
                    items: const [
                      DropdownMenuItem(value: 'public', child: Text('Public · share with everyone')),
                      DropdownMenuItem(value: 'private', child: Text('Private · only me')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setDialogState(() {
                        visibility = value;
                        if (value == 'public') {
                          selectedFeedIds.removeWhere((id) =>
                              _feeds.firstWhere(
                                (feed) => feed['id'] == id,
                                orElse: () => <String, dynamic>{},
                              )['visibility'] != 'public');
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: search,
                    decoration: InputDecoration(
                      labelText: 'Find members to include',
                      suffixIcon: IconButton(
                        onPressed: searching ? null : findMembers,
                        icon: searching ? const CircularProgressIndicator() : const Icon(Icons.search),
                      ),
                    ),
                    onSubmitted: (_) => findMembers(),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final member in selected)
                        InputChip(
                          label: Text((member['display_name'] ?? 'Member').toString()),
                          onDeleted: () => setDialogState(() => selected.remove(member)),
                        ),
                    ],
                  ),
                  for (final member in results)
                    ListTile(
                      dense: true,
                      title: Text((member['display_name'] ?? 'Member').toString()),
                      subtitle: Text('@${member['username'] ?? 'member'}'),
                      trailing: IconButton(
                        tooltip: 'Select member',
                        onPressed: selected.any((item) => item['id'] == member['id'])
                            ? null
                            : () => setDialogState(() => selected.add(member)),
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Recommend up to 3 custom feeds', style: Theme.of(context).textTheme.titleSmall),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Public packs can include public feeds. Private packs can also include feeds you own.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  if (_feeds.where((feed) => feed['visibility'] == 'public' || (visibility == 'private' && feed['is_owner'] == 1)).isEmpty)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('No eligible custom feeds yet. You can create a starter pack with people only.'),
                    ),
                  for (final feed in _feeds.where((feed) => feed['visibility'] == 'public' || (visibility == 'private' && feed['is_owner'] == 1)))
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: selectedFeedIds.contains((feed['id'] ?? '').toString()),
                      title: Text((feed['name'] ?? 'Custom feed').toString()),
                      subtitle: Text((feed['description'] ?? 'Community discovery feed').toString()),
                      onChanged: selectedFeedIds.length >= 3 && !selectedFeedIds.contains((feed['id'] ?? '').toString())
                          ? null
                          : (checked) => setDialogState(() {
                              final id = (feed['id'] ?? '').toString();
                              if (checked == true && selectedFeedIds.length < 3) {
                                selectedFeedIds.add(id);
                              } else {
                                selectedFeedIds.remove(id);
                              }
                            }),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('${selectedFeedIds.length}/3 feeds selected', style: Theme.of(context).textTheme.labelSmall),
                  ),
                  const SizedBox(height: 8),
                  if (selected.length < 2)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Choose at least two available members.', style: TextStyle(fontSize: 12)),
                    ),
                ]),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: name.text.trim().length < 3 || selected.length < 2
                    ? null
                    : () => Navigator.pop(dialogContext, true),
                child: const Text('Create pack'),
              ),
            ],
          );
        },
      ),
    );
    if (created != true) { name.dispose(); description.dispose(); search.dispose(); return; }
    setState(() => _busy = true);
    try {
      await widget.api.createCurationStarterPack(
        name: name.text,
        description: description.text,
        visibility: visibility,
        memberIds: selected.map((item) => (item['id'] ?? '').toString()).where((id) => id.isNotEmpty).toList(),
        feedIds: selectedFeedIds,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your starter pack is ready to share.')));
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not create starter pack: $error')));
    } finally {
      name.dispose(); description.dispose(); search.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.trim().toLowerCase();
    final visibleLists = _lists.where((list) {
      final value = '${list['name'] ?? ''} ${list['description'] ?? ''} ${list['owner_name'] ?? ''}'.toLowerCase();
      return query.isEmpty || value.contains(query);
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lists & starter packs'),
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: 'Lists · ${_lists.length}'),
            Tab(text: 'Starter packs · ${_packs.length}'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.cloud_off_outlined, size: 42),
                    const SizedBox(height: 10),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 10),
                    FilledButton(onPressed: _load, child: const Text('Retry')),
                  ]),
                ))
              : TabBarView(
                  controller: _tabs,
                  children: [
                    RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        children: [
                          TextField(
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              labelText: 'Search curated lists',
                            ),
                            onChanged: (value) => setState(() => _search = value),
                          ),
                          const SizedBox(height: 12),
                          Row(children: [
                            Expanded(child: Text('Your focused circles', style: Theme.of(context).textTheme.titleMedium)),
                            FilledButton.tonalIcon(
                              onPressed: _busy ? null : _createList,
                              icon: const Icon(Icons.add),
                              label: const Text('New list'),
                            ),
                          ]),
                          const SizedBox(height: 8),
                          if (visibleLists.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(28),
                              child: Center(child: Text('No lists yet. Create a private circle or publish a list for discovery.')),
                            ),
                          for (final list in visibleLists)
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(children: [
                                    Expanded(child: Text((list['name'] ?? 'Untitled list').toString(), style: Theme.of(context).textTheme.titleMedium)),
                                    Text('${list['member_count'] ?? 0} members', style: Theme.of(context).textTheme.labelSmall),
                                    PopupMenuButton<String>(
                                      enabled: list['is_owner'] == 1 && !_busy,
                                      onSelected: (value) {
                                        if (value == 'manage') _manageMembers(list);
                                        if (value == 'delete') _deleteList(list);
                                      },
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(value: 'manage', child: Text('Add people')),
                                        PopupMenuItem(value: 'delete', child: Text('Delete list')),
                                      ],
                                    ),
                                  ]),
                                  if ((list['description'] ?? '').toString().isNotEmpty)
                                    Text((list['description'] ?? '').toString()),
                                  const SizedBox(height: 8),
                                  Wrap(spacing: 6, runSpacing: 6, children: [
                                    for (final member in _rows(list['members']).take(8))
                                      Chip(label: Text((member['display_name'] ?? 'Member').toString())),
                                  ]),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: () => setState(() {
                                        if (!_expandedLists.add((list['id'] ?? '').toString())) {
                                          _expandedLists.remove((list['id'] ?? '').toString());
                                        }
                                      }),
                                      icon: Icon(_expandedLists.contains((list['id'] ?? '').toString()) ? Icons.expand_less : Icons.expand_more),
                                      label: Text(_expandedLists.contains((list['id'] ?? '').toString()) ? 'Hide members' : 'Manage members'),
                                    ),
                                  ),
                                  if (_expandedLists.contains((list['id'] ?? '').toString()))
                                    for (final member in _rows(list['members']))
                                      ListTile(
                                        dense: true,
                                        title: Text((member['display_name'] ?? 'Member').toString()),
                                        subtitle: Text('@${member['username'] ?? 'member'}'),
                                        trailing: list['is_owner'] == 1
                                            ? IconButton(
                                                tooltip: 'Remove from list',
                                                onPressed: _busy ? null : () => _removeMember((list['id'] ?? '').toString(), (member['id'] ?? '').toString()),
                                                icon: const Icon(Icons.person_remove_alt_1),
                                              )
                                            : null,
                                      ),
                                ]),
                              ),
                            ),
                        ],
                      ),
                    ),
                    RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        children: [
                          Row(children: [
                            Expanded(child: Text('Starter packs', style: Theme.of(context).textTheme.titleMedium)),
                            FilledButton.tonalIcon(
                              onPressed: _busy ? null : _createPack,
                              icon: const Icon(Icons.add),
                              label: const Text('Build pack'),
                            ),
                          ]),
                          const SizedBox(height: 8),
                          if (_packs.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(28),
                              child: Center(child: Text('No public starter packs yet. Build the first one for your community.')),
                            ),
                          for (final pack in _packs)
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(children: [
                                    Expanded(child: Text((pack['name'] ?? 'Starter pack').toString(), style: Theme.of(context).textTheme.titleMedium)),
                                    if (pack['is_owner'] == 1)
                                      PopupMenuButton<String>(
                                        enabled: !_busy,
                                        onSelected: (value) { if (value == 'delete') _deletePack(pack); },
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(value: 'delete', child: Text('Delete starter pack')),
                                        ],
                                      ),
                                  ]),
                                  if ((pack['description'] ?? '').toString().isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text((pack['description'] ?? '').toString()),
                                    ),
                                  const SizedBox(height: 8),
                                  Text('By ${pack['owner_name'] ?? 'Testagram member'} · ${pack['member_count'] ?? 0} people · ${pack['feed_count'] ?? 0} feeds'),
                                  const SizedBox(height: 8),
                                  Wrap(spacing: 6, runSpacing: 6, children: [
                                    for (final member in _rows(pack['members']).take(8))
                                      Chip(label: Text((member['display_name'] ?? 'Member').toString())),
                                  ]),
                                  if (_rows(pack['feeds']).isNotEmpty)
                                    Text('Feeds: ${_rows(pack['feeds']).map((item) => item['name']).join(' · ')}'),
                                  if (pack['is_owner'] != 1)
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: FilledButton.tonal(
                                        onPressed: _busy ? null : () => _followPack(pack),
                                        child: const Text('Follow people + feeds'),
                                      ),
                                    ),
                                ]),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
      floatingActionButton: null,
    );
  }
}
