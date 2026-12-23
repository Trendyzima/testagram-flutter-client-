import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import '../wallet/transfer_idempotency.dart';

class AudioSpacesScreen extends StatefulWidget {
  const AudioSpacesScreen({
    super.key,
    required BackendApi api,
    this.superchatAttemptStore,
  });

  final WalletTransferAttemptStore? superchatAttemptStore;

  @override
  State<AudioSpacesScreen> createState() => _AudioSpacesScreenState();
}

class _AudioSpacesScreenState extends State<AudioSpacesScreen> {
  late final WalletTransferAttemptStore _store = widget.superchatAttemptStore ??
      SecureWalletTransferAttemptStore(key: 'testagram.wallet.superchat-attempt.v1');
  WalletTransferAttemptRecord? _pendingAttempt;
  bool _loading = true;
  String? _storageError;

  @override
  void initState() {
    super.initState();
    _readPendingAttempt();
  }

  Future<void> _readPendingAttempt() async {
    try {
      final attempt = await _store.read();
      if (!mounted) return;
      setState(() {
        _pendingAttempt = attempt;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _storageError = error.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Audio Spaces')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: _loading
            ? const CircularProgressIndicator()
            : _storageError != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.warning_amber_rounded, size: 40),
                      const SizedBox(height: 12),
                      const Text(
                        'Pending payment recovery storage is unavailable',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Do not retry or create a payment until the stored attempt can be recovered. $_storageError',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  )
                : _pendingAttempt != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.lock_clock_outlined, size: 40),
                          const SizedBox(height: 12),
                          Text(
                            'Unresolved Super Chat retained locally',
                            style: Theme.of(context).textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'KES ${_pendingAttempt!.amount} · ${_pendingAttempt!.recipientUsername}',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _pendingAttempt!.note,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'The current Main API does not expose wallet, Audio Spaces or payment-reconciliation routes. '
                            'This record has not been cleared. Do not retry, duplicate or create another payment until the native migration is complete.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.graphic_eq_rounded, size: 40),
                          const SizedBox(height: 12),
                          Text(
                            'Audio Spaces are not available yet',
                            style: Theme.of(context).textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Live audio, call signaling, wallet Super Chats and payment reconciliation are not part of the current Main API contract. '
                            'The legacy generic capability backend is not used.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
      ),
    ),
  );
}
