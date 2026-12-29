import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/backend_api.dart';
import '../../core/widgets/testagram_app_bar.dart';

class CommunityEventsScreen extends StatefulWidget {
  const CommunityEventsScreen({super.key, required this.api});
  final BackendApi api;

  @override
  State<CommunityEventsScreen> createState() => _CommunityEventsScreenState();
}

class _CommunityEventsScreenState extends State<CommunityEventsScreen> {
  List<Map<String, dynamic>> _communities = [];
  List<Map<String, dynamic>> _events = [];
  String _selectedCommunityId = '';
  String _communityQuery = '';
  String _filter = 'upcoming';
  bool _loading = true;
  bool _eventsLoading = false;
  String? _error;
  final Set<String> _busyEvents = {};

  Map<String, dynamic>? get _selectedCommunity {
    for (final community in _communities) {
      if ((community['id'] ?? '').toString() == _selectedCommunityId) return community;
    }
    return null;
  }

  bool _isMember(Map<String, dynamic>? community) =>
      community?['is_member'] == 1 || community?['is_member'] == true ||
      community?['is_owner'] == 1 || community?['is_owner'] == true;

  List<Map<String, dynamic>> get _visibleCommunities => _communities.where((community) {
    final query = _communityQuery.trim().toLowerCase();
    return query.isEmpty ||
        (community['name'] ?? '').toString().toLowerCase().contains(query) ||
        (community['topic'] ?? '').toString().toLowerCase().contains(query);
  }).toList();

  List<Map<String, dynamic>> get _visibleEvents => _events.where((event) {
    final start = DateTime.tryParse((event['starts_at'] ?? '').toString());
    if (start == null) return false;
    final past = start.isBefore(DateTime.now());
    return _filter == 'past' ? past : !past;
  }).toList();

  @override
  void initState() {
    super.initState();
    _loadCommunities();
  }

  Future<void> _loadCommunities() async {
    setState(() { _loading = true; _error = null; });
    try {
      final response = await widget.api.getCommunities(limit: 30, sort: 'popular');
      final raw = response['communities'];
      final rows = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).where((row) {
              final privacy = (row['privacy'] ?? 'public').toString();
              return privacy != 'private' || _isMember(row);
            }).toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _communities = rows;
        if (!rows.any((row) => (row['id'] ?? '').toString() == _selectedCommunityId)) {
          _selectedCommunityId = rows.isEmpty ? '' : (rows.first['id'] ?? '').toString();
        }
      });
      if (_selectedCommunityId.isNotEmpty) await _loadEvents(_selectedCommunityId);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadEvents(String communityId) async {
    if (communityId.isEmpty) return;
    setState(() { _eventsLoading = true; _error = null; });
    try {
      final response = await widget.api.getCommunityEvents(communityId: communityId);
      final raw = response['events'];
      if (!mounted || communityId != _selectedCommunityId) return;
      setState(() {
        _events = raw is List
            ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
            : <Map<String, dynamic>>[];
      });
    } catch (error) {
      if (mounted && communityId == _selectedCommunityId) setState(() => _error = error.toString());
    } finally {
      if (mounted && communityId == _selectedCommunityId) setState(() => _eventsLoading = false);
    }
  }

  Future<void> _selectCommunity(Map<String, dynamic> community) async {
    final id = (community['id'] ?? '').toString();
    if (id.isEmpty || id == _selectedCommunityId) return;
    setState(() {
      _selectedCommunityId = id;
      _events = [];
      _error = null;
    });
    await _loadEvents(id);
  }

  String _eventDate(dynamic raw) {
    final date = DateTime.tryParse((raw ?? '').toString())?.toLocal();
    if (date == null) return 'Date to be confirmed';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour < 12 ? 'AM' : 'PM';
    return '${date.day} ${months[date.month - 1]} · $hour:$minute $period';
  }

  Future<void> _rsvp(Map<String, dynamic> event, String status) async {
    final id = (event['id'] ?? '').toString();
    if (id.isEmpty || _busyEvents.contains(id)) return;
    setState(() => _busyEvents.add(id));
    try {
      await widget.api.rsvpCommunityEvent(eventId: id, status: status);
      await _loadEvents(_selectedCommunityId);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _busyEvents.remove(id));
    }
  }

  Future<void> _showAttendees(Map<String, dynamic> event) async {
    final id = (event['id'] ?? '').toString();
    if (id.isEmpty) return;
    try {
      final response = await widget.api.getCommunityEventAttendees(eventId: id);
      final raw = response['attendees'];
      final attendees = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
            children: [
              Text('People going', style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (attendees.isEmpty) const Text('No RSVPs yet. Be the first to join.'),
              for (final person in attendees)
                ListTile(
                  leading: CircleAvatar(child: Text((person['display_name'] ?? 'M').toString().trim().isEmpty ? 'M' : (person['display_name'] ?? 'M').toString().trim().characters.first.toUpperCase())),
                  title: Text((person['display_name'] ?? 'Member').toString()),
                  subtitle: Text((person['status'] ?? '').toString() == 'going' ? 'Going' : 'Interested'),
                ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _cancelEvent(Map<String, dynamic> event) async {
    final id = (event['id'] ?? '').toString();
    if (id.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel this event?'),
        content: const Text('Members will no longer be able to RSVP to this event.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep event')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Cancel event')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.api.cancelCommunityEvent(eventId: id);
      await _loadEvents(_selectedCommunityId);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _createEvent() async {
    final community = _selectedCommunity;
    if (!_isMember(community)) return;
    final title = TextEditingController();
    final description = TextEditingController();
    final location = TextEditingController();
    final meetingUrl = TextEditingController();
    final capacity = TextEditingController();
    var startsAt = DateTime.now().add(const Duration(days: 1));
    var saving = false;
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Host a community event'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: title, autofocus: true, maxLength: 100, decoration: const InputDecoration(labelText: 'Event title', hintText: 'e.g. Nairobi builders meetup')),
                TextField(controller: description, maxLength: 2000, maxLines: 3, decoration: const InputDecoration(labelText: 'Description')),
                TextField(controller: location, maxLength: 200, decoration: const InputDecoration(labelText: 'Venue or location', hintText: 'Nairobi, Kenya · or Online')),
                TextField(controller: meetingUrl, maxLength: 500, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Online meeting link (optional)')),
                TextField(controller: capacity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Capacity (optional)')),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: saving ? null : () async {
                    final date = await showDatePicker(
                      context: dialogContext,
                      initialDate: startsAt,
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 730)),
                    );
                    if (date == null || !dialogContext.mounted) return;
                    final time = await showTimePicker(context: dialogContext, initialTime: TimeOfDay.fromDateTime(startsAt));
                    if (time == null) return;
                    setDialogState(() => startsAt = DateTime(date.year, date.month, date.day, time.hour, time.minute));
                  },
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: Text('Starts: ${_eventDate(startsAt)}'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(dialogContext, false), child: const Text('Not now')),
            FilledButton(
              onPressed: saving ? null : () async {
                final parsedCapacity = capacity.text.trim().isEmpty ? null : int.tryParse(capacity.text.trim());
                if (title.text.trim().length < 5 || startsAt.isBefore(DateTime.now()) ||
                    (capacity.text.trim().isNotEmpty && (parsedCapacity == null || parsedCapacity < 2 || parsedCapacity > 100000))) {
                  ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Check the title, future start time and capacity.')));
                  return;
                }
                setDialogState(() => saving = true);
                try {
                  await widget.api.createCommunityEvent(
                    communityId: _selectedCommunityId,
                    title: title.text,
                    description: description.text,
                    startsAt: startsAt,
                    endsAt: null,
                    location: location.text,
                    meetingUrl: meetingUrl.text,
                    capacity: parsedCapacity,
                  );
                  if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                } catch (error) {
                  if (!context.mounted) return;
                  setDialogState(() => saving = false);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
                }
              },
              child: Text(saving ? 'Publishing…' : 'Publish event'),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    description.dispose();
    location.dispose();
    meetingUrl.dispose();
    capacity.dispose();
    if (created == true && mounted) await _loadEvents(_selectedCommunityId);
  }

  @override
  Widget build(BuildContext context) {
    final community = _selectedCommunity;
    final members = _isMember(community);
    return Scaffold(
      appBar: const TestagramAppBar(title: 'Community events'),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _communities.isEmpty
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _loadCommunities, child: const Text('Retry')),
                  ]),
                ))
              : _communities.isEmpty
                  ? Center(child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.event_available_outlined, size: 42),
                        const SizedBox(height: 12),
                        Text('Your next gathering starts here.', style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 8),
                        const Text('Join a community to discover its meetups, workshops and discussions.', textAlign: TextAlign.center),
                      ]),
                    ))
                  : Column(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                        child: TextField(
                          onChanged: (value) => setState(() => _communityQuery = value),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search_rounded),
                            hintText: 'Find a community',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 48,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          scrollDirection: Axis.horizontal,
                          itemCount: _visibleCommunities.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final item = _visibleCommunities[index];
                            final id = (item['id'] ?? '').toString();
                            final selected = id == _selectedCommunityId;
                            return ChoiceChip(
                              label: Text((item['name'] ?? 'Community').toString()),
                              selected: selected,
                              onSelected: (_) => _selectCommunity(item),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(children: [
                          Expanded(child: Text((community?['name'] ?? 'Community events').toString(), style: Theme.of(context).textTheme.titleLarge)),
                          if (members) FilledButton.tonalIcon(onPressed: _createEvent, icon: const Icon(Icons.add_rounded), label: const Text('Host')),
                        ]),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'upcoming', label: Text('Upcoming')),
                            ButtonSegment(value: 'past', label: Text('Past')),
                          ],
                          selected: {_filter},
                          onSelectionChanged: (selection) => setState(() => _filter = selection.first),
                        ),
                      ),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: () => _loadEvents(_selectedCommunityId),
                          child: _eventsLoading
                              ? const Center(child: CircularProgressIndicator())
                              : _visibleEvents.isEmpty
                                  ? ListView(children: [
                                      const SizedBox(height: 80),
                                      Center(child: Text(_filter == 'past' ? 'No past events yet.' : 'No upcoming events yet.')),
                                      if (!members && _filter == 'upcoming')
                                        const Center(child: Padding(padding: EdgeInsets.all(12), child: Text('Join this community to RSVP and host events.', textAlign: TextAlign.center))),
                                    ])
                                  : ListView.builder(
                                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                                      itemCount: _visibleEvents.length,
                                      itemBuilder: (context, index) {
                                        final event = _visibleEvents[index];
                                        final id = (event['id'] ?? '').toString();
                                        final myRsvp = (event['my_rsvp'] ?? '').toString();
                                        final busy = _busyEvents.contains(id);
                                        final creator = event['is_creator'] == 1 || event['is_creator'] == true;
                                        return Card(
                                          margin: const EdgeInsets.only(bottom: 12),
                                          child: Padding(
                                            padding: const EdgeInsets.all(14),
                                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                              Row(children: [
                                                const Icon(Icons.event_outlined, size: 19),
                                                const SizedBox(width: 8),
                                                Expanded(child: Text(_eventDate(event['starts_at']), style: Theme.of(context).textTheme.labelMedium)),
                                                if (event['capacity'] != null) Text('${event['going_count'] ?? 0}/${event['capacity']} places', style: Theme.of(context).textTheme.labelSmall),
                                              ]),
                                              const SizedBox(height: 8),
                                              Text((event['title'] ?? 'Community event').toString(), style: Theme.of(context).textTheme.titleMedium),
                                              if ((event['description'] ?? '').toString().isNotEmpty) ...[
                                                const SizedBox(height: 5),
                                                Text((event['description'] ?? '').toString()),
                                              ],
                                              const SizedBox(height: 8),
                                              Text('Hosted by ${event['creator_name'] ?? 'Community member'} · ${event['going_count'] ?? 0} going · ${event['interested_count'] ?? 0} interested', style: Theme.of(context).textTheme.bodySmall),
                                              if ((event['location'] ?? '').toString().isNotEmpty)
                                                Text('⌖ ${event['location']}'),
                                              if ((event['meeting_url'] ?? '').toString().isNotEmpty)
                                                TextButton.icon(
                                                  onPressed: () {
                                                    final uri = Uri.tryParse((event['meeting_url'] ?? '').toString());
                                                    if (uri != null && uri.scheme == 'https') launchUrl(uri, mode: LaunchMode.externalApplication);
                                                  },
                                                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                                                  label: const Text('Join online'),
                                                ),
                                              const SizedBox(height: 8),
                                              Wrap(spacing: 8, runSpacing: 8, children: [
                                                if (members) OutlinedButton(
                                                  onPressed: busy ? null : () => _rsvp(event, myRsvp == 'going' ? 'cancel' : 'going'),
                                                  child: Text(myRsvp == 'going' ? '✓ Going' : "I'm going"),
                                                ),
                                                if (members) OutlinedButton(
                                                  onPressed: busy ? null : () => _rsvp(event, myRsvp == 'interested' ? 'cancel' : 'interested'),
                                                  child: Text(myRsvp == 'interested' ? '★ Interested' : 'Interested'),
                                                ),
                                                if (members) TextButton.icon(
                                                  onPressed: () => _showAttendees(event),
                                                  icon: const Icon(Icons.people_outline_rounded, size: 16),
                                                  label: const Text('Attendees'),
                                                ),
                                                if (creator) TextButton(
                                                  onPressed: busy ? null : () => _cancelEvent(event),
                                                  child: const Text('Cancel event'),
                                                ),
                                              ]),
                                            ]),
                                          ),
                                        );
                                      },
                                    ),
                        ),
                      ),
                    ]),
    );
  }
}
