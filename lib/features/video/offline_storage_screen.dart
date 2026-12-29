import 'package:material_ui/material_ui.dart';

import '../../core/offline_content_store.dart';

class OfflineStorageScreen extends StatefulWidget {
  const OfflineStorageScreen({super.key, required this.store});
  final OfflineContentStore store;

  @override
  State<OfflineStorageScreen> createState() => _OfflineStorageScreenState();
}

class _OfflineStorageScreenState extends State<OfflineStorageScreen> {
  int _used = 0;
  bool _loading = true;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final value = await widget.store.usedBytes();
    if (mounted) setState(() { _used = value; _loading = false; });
  }

  String _size(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear offline media?'),
        content: const Text('This removes all downloaded offline media from this device. Online posts and your Blogger content are not affected.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear offline media')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _clearing = true);
    await widget.store.clearAll();
    if (!mounted) return;
    setState(() { _used = 0; _clearing = false; });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Offline storage')),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Device offline allowance', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(_loading ? 'Checking storage…' : '${_size(_used)} used of 2.00 GiB'),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: _loading ? null : (_used / OfflineContentStore.maxDeviceBytes).clamp(0.0, 1.0).toDouble()),
        const SizedBox(height: 18),
        const Text('Only media you explicitly save is downloaded. The app removes the least recently used saved files when space is needed. Private messages, private posts and account credentials are not included.'),
        const Spacer(),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _used == 0 || _clearing ? null : _clear,
            icon: _clearing
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.delete_outline),
            label: const Text('Clear all offline media'),
          ),
        ),
      ]),
    ),
  );
}
