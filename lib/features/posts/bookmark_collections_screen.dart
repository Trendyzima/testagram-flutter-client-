import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';

class BookmarkCollectionsScreen extends StatefulWidget {
  const BookmarkCollectionsScreen({super.key, required this.api});

  final BackendApi api;

  @override
  State<BookmarkCollectionsScreen> createState() => _BookmarkCollectionsScreenState();
}

class _BookmarkCollectionsScreenState extends State<BookmarkCollectionsScreen> {
  List<Map<String, dynamic>> _collections = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = await widget.api.getBookmarkCollections();
      final raw = response['collections'];
      final rows = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() { _collections = rows; _loading = false; });
    } catch (error) {
      if (mounted) setState(() { _error = error.toString(); _loading = false; });
    }
  }

  Future<void> _create() async {
    final details = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => const _CreateBookmarkCollectionDialog(),
    );
    if (details == null) return;
    try {
      await widget.api.createBookmarkCollection(
        name: details['name'] ?? '',
        description: details['description'] ?? '',
      );
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create collection: $error')),
        );
      }
    }
  }

  Future<void> _open(Map<String, dynamic> collection) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BookmarkCollectionDetailScreen(
        api: widget.api,
        initialCollection: collection,
      ),
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Private collections'),
      actions: [
        IconButton(
          tooltip: 'Create collection',
          onPressed: _create,
          icon: const Icon(Icons.create_new_folder_outlined),
        ),
        IconButton(
          tooltip: 'Refresh collections',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: _loading && _collections.isEmpty
        ? const Center(child: CircularProgressIndicator())
        : _error != null && _collections.isEmpty
            ? Center(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _load, child: const Text('Retry')),
                ]),
              ))
            : RefreshIndicator(
                onRefresh: _load,
                child: _collections.isEmpty
                    ? ListView(children: const [
                        SizedBox(height: 110),
                        Icon(Icons.folder_open_outlined, size: 48),
                        SizedBox(height: 12),
                        Center(child: Text('Create a private collection to organize your bookmarks.')),
                      ])
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: _collections.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final item = _collections[index];
                          final count = (item['item_count'] as num?)?.toInt() ?? 0;
                          final description = (item['description'] ?? '').toString();
                          return ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.folder_outlined)),
                            title: Text((item['name'] ?? 'Collection').toString()),
                            subtitle: Text(description.isEmpty
                                ? '$count saved posts · Private'
                                : '$description\n$count saved posts · Private'),
                            isThreeLine: description.isNotEmpty,
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _open(item),
                          );
                        },
                      ),
              ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _create,
      icon: const Icon(Icons.add),
      label: const Text('New collection'),
    ),
  );
}

class _CreateBookmarkCollectionDialog extends StatefulWidget {
  const _CreateBookmarkCollectionDialog();

  @override
  State<_CreateBookmarkCollectionDialog> createState() =>
      _CreateBookmarkCollectionDialogState();
}

class _CreateBookmarkCollectionDialogState
    extends State<_CreateBookmarkCollectionDialog> {
  final _name = TextEditingController();
  final _description = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New private collection'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            maxLength: 80,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Collection name'),
          ),
          TextField(
            controller: _description,
            maxLength: 280,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Description (optional)'),
          ),
          const SizedBox(height: 8),
          const Text(
            'Only you can see your saved collections.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, {
          'name': _name.text,
          'description': _description.text,
        }),
        child: const Text('Create'),
      ),
    ],
  );
}

class BookmarkCollectionDetailScreen extends StatefulWidget {
  const BookmarkCollectionDetailScreen({
    super.key,
    required this.api,
    required this.initialCollection,
  });

  final BackendApi api;
  final Map<String, dynamic> initialCollection;

  @override
  State<BookmarkCollectionDetailScreen> createState() => _BookmarkCollectionDetailScreenState();
}

class _BookmarkCollectionDetailScreenState extends State<BookmarkCollectionDetailScreen> {
  late Map<String, dynamic> _collection = Map<String, dynamic>.from(widget.initialCollection);
  List<Map<String, dynamic>> _posts = [];
  final _search = TextEditingController();
  String? _cursor;
  bool _hasMore = false;
  bool _loading = true;
  String? _error;
  final Set<String> _busy = {};
  int _loadGeneration = 0;

  String get _id => (_collection['id'] ?? '').toString();

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading && !reset) return;
    final generation = ++_loadGeneration;
    final previous = reset ? null : _cursor;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        if (reset) {
          _posts = [];
          _cursor = null;
          _hasMore = false;
        }
      });
    }
    try {
      final response = await widget.api.getBookmarkCollectionItems(
        collectionId: _id,
        limit: 20,
        cursor: reset ? null : _cursor,
        query: _search.text.trim(),
      );
      if (!mounted || generation != _loadGeneration) return;
      final rawData = response['data'];
      final data = rawData is Map ? Map<String, dynamic>.from(rawData) : response;
      final rawPosts = data['posts'];
      final page = rawPosts is List
          ? rawPosts.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      final seen = _posts.map((post) => (post['id'] ?? post['post_key'] ?? '').toString()).toSet();
      final nextCursor = (data['next_cursor'] ?? '').toString();
      setState(() {
        _posts.addAll(page.where((post) {
          final id = (post['id'] ?? post['post_key'] ?? '').toString();
          return id.isNotEmpty && seen.add(id);
        }));
        _cursor = nextCursor;
        _hasMore = data['has_more'] == true && nextCursor.isNotEmpty &&
            nextCursor != previous;
        _loading = false;
        final collection = response['collection'];
        if (collection is Map) _collection = Map<String, dynamic>.from(collection);
      });
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _addSavedPost() async {
    try {
      final response = await widget.api.getBookmarkedPosts(limit: 50);
      final rawData = response['data'];
      final data = rawData is Map ? Map<String, dynamic>.from(rawData) : response;
      final raw = data['posts'];
      final saved = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      final existing = _posts.map((post) => (post['id'] ?? '').toString()).toSet();
      final candidates = saved.where((post) => !existing.contains((post['id'] ?? '').toString())).toList();
      if (!mounted) return;
      if (candidates.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All currently loaded bookmarks are already in this collection.')),
        );
        return;
      }
      final selected = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Add a saved post', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              ),
              for (final post in candidates)
                ListTile(
                  title: Text((post['title'] ?? post['author']?['display_name'] ?? 'Saved post').toString(),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text((post['content'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(sheetContext, post),
                ),
            ],
          ),
        ),
      );
      if (selected == null || !mounted) return;
      final tags = TextEditingController();
      final note = TextEditingController();
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Organize saved post'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: tags, decoration: const InputDecoration(
                labelText: 'Tags (comma separated)', hintText: 'research, read later')),
              TextField(controller: note, maxLength: 280, maxLines: 2,
                decoration: const InputDecoration(labelText: 'Private note (optional)')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Add')),
          ],
        ),
      );
      if (confirm == true) {
        final postKey = (selected['post_key'] ?? selected['id'] ?? '').toString();
        await widget.api.addPostToBookmarkCollection(
          collectionId: _id,
          postKey: postKey,
          tags: tags.text.split(','),
          note: note.text,
        );
        await _load(reset: true);
      }
      tags.dispose();
      note.dispose();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add saved post: $error')),
        );
      }
    }
  }

  Future<void> _editItem(Map<String, dynamic> post) async {
    final key = (post['post_key'] ?? post['id'] ?? '').toString();
    if (key.isEmpty || !_busy.add('edit:$key')) return;
    final meta = post['collection'] is Map
        ? Map<String, dynamic>.from(post['collection'])
        : <String, dynamic>{};
    final tags = TextEditingController(
      text: meta['tags'] is List ? (meta['tags'] as List).join(', ') : '',
    );
    final note = TextEditingController(text: (meta['note'] ?? '').toString());
    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Edit collection details'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: tags,
                  decoration: const InputDecoration(
                    labelText: 'Tags (comma separated)',
                    hintText: 'research, read later',
                  ),
                ),
                TextField(
                  controller: note,
                  maxLength: 280,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Private note (optional)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (save != true || !mounted) return;
      await widget.api.addPostToBookmarkCollection(
        collectionId: _id,
        postKey: key,
        tags: tags.text.split(','),
        note: note.text,
      );
      if (mounted) await _load(reset: true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update collection details: $error')),
        );
      }
    } finally {
      tags.dispose();
      note.dispose();
      if (mounted) setState(() => _busy.remove('edit:$key'));
    }
  }

  Future<void> _remove(Map<String, dynamic> post) async {
    final key = (post['post_key'] ?? post['id'] ?? '').toString();
    if (key.isEmpty || !_busy.add(key)) return;
    setState(() {});
    try {
      await widget.api.removePostFromBookmarkCollection(collectionId: _id, postKey: key);
      if (mounted) setState(() => _posts.removeWhere((item) => (item['post_key'] ?? item['id']) == key));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not remove item: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _rename() async {
    final name = TextEditingController(text: (_collection['name'] ?? '').toString());
    final description = TextEditingController(text: (_collection['description'] ?? '').toString());
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit collection'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, maxLength: 80, decoration: const InputDecoration(labelText: 'Name')),
          TextField(controller: description, maxLength: 280, maxLines: 2,
            decoration: const InputDecoration(labelText: 'Description')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save')),
        ],
      ),
    );
    if (save == true) {
      try {
        await widget.api.updateBookmarkCollection(collectionId: _id, name: name.text, description: description.text);
        if (mounted) setState(() { _collection['name'] = name.text.trim(); _collection['description'] = description.text.trim(); });
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not update collection: $error')));
      }
    }
    name.dispose();
    description.dispose();
  }

  Future<void> _delete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete collection?'),
        content: const Text('This deletes the collection and its organization only. Your bookmarks remain saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Delete collection')),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await widget.api.deleteBookmarkCollection(_id);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete collection: $error')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text((_collection['name'] ?? 'Collection').toString()),
      actions: [
        IconButton(tooltip: 'Edit collection', onPressed: _rename, icon: const Icon(Icons.edit_outlined)),
        IconButton(tooltip: 'Delete collection', onPressed: _delete, icon: const Icon(Icons.delete_outline)),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _addSavedPost,
      icon: const Icon(Icons.add),
      label: const Text('Add saved post'),
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(reset: true),
            decoration: InputDecoration(
              hintText: 'Search posts and tags',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: 'Search',
                onPressed: () => _load(reset: true),
                icon: const Icon(Icons.arrow_forward),
              ),
            ),
          ),
        ),
        Expanded(
          child: _loading && _posts.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _posts.isEmpty
                  ? Center(child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: () => _load(reset: true), child: const Text('Retry')),
                      ]),
                    ))
                  : RefreshIndicator(
                      onRefresh: () => _load(reset: true),
                      child: _posts.isEmpty
                          ? ListView(children: const [
                              SizedBox(height: 100),
                              Icon(Icons.bookmark_border_rounded, size: 48),
                              SizedBox(height: 12),
                              Center(child: Text('No posts in this collection yet.')),
                            ])
                          : ListView.separated(
                              physics: const AlwaysScrollableScrollPhysics(),
                              itemCount: _posts.length + (_hasMore || _loading || _error != null ? 1 : 0),
                              separatorBuilder: (_, __) => const Divider(height: 1),
                              itemBuilder: (context, index) {
                                if (index >= _posts.length) {
                                  if (_error != null) {
                                    return Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Column(
                                        children: [
                                          Text(_error!, textAlign: TextAlign.center),
                                          const SizedBox(height: 8),
                                          OutlinedButton(
                                            onPressed: _loading ? null : () => _load(),
                                            child: const Text('Retry loading more'),
                                          ),
                                        ],
                                      ),
                                    );
                                  }
                                  if (_hasMore && !_loading) {
                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                      if (mounted && !_loading && _hasMore) _load();
                                    });
                                  }
                                  return const Padding(
                                    padding: EdgeInsets.all(18),
                                    child: Center(child: CircularProgressIndicator()),
                                  );
                                }
                                final post = _posts[index];
                                final author = post['author'] is Map ? Map<String, dynamic>.from(post['author']) : <String, dynamic>{};
                                final collectionMeta = post['collection'] is Map ? Map<String, dynamic>.from(post['collection']) : <String, dynamic>{};
                                final tags = collectionMeta['tags'] is List ? (collectionMeta['tags'] as List).join(' · ') : '';
                                final note = (collectionMeta['note'] ?? '').toString();
                                final key = (post['post_key'] ?? post['id'] ?? '').toString();
                                return ListTile(
                                  leading: const CircleAvatar(child: Icon(Icons.bookmark_outline)),
                                  title: Text((post['title'] ?? author['display_name'] ?? 'Saved post').toString(),
                                    maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text((post['content'] ?? '').toString(), maxLines: 3, overflow: TextOverflow.ellipsis),
                                      if (tags.isNotEmpty) Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(tags, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 12)),
                                      ),
                                      if (note.isNotEmpty) Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(note, style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
                                      ),
                                    ],
                                  ),
                                  isThreeLine: tags.isNotEmpty || note.isNotEmpty,
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Edit tags and private note',
                                        onPressed: _busy.contains('edit:$key') ? null : () => _editItem(post),
                                        icon: _busy.contains('edit:$key')
                                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                            : const Icon(Icons.edit_outlined),
                                      ),
                                      IconButton(
                                        tooltip: 'Remove from collection',
                                        onPressed: _busy.contains(key) ? null : () => _remove(post),
                                        icon: _busy.contains(key)
                                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                            : const Icon(Icons.remove_circle_outline),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
        ),
      ],
    ),
  );
}
