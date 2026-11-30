import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/backend_api.dart';
import '../../core/money/kes_amount.dart';
import '../wallet/transfer_idempotency.dart';

class CreatorTipScreen extends StatefulWidget {
  const CreatorTipScreen({
    super.key,
    required this.api,
    this.attemptStore,
  });

  final BackendApi api;
  final WalletTransferAttemptStore? attemptStore;

  @override
  State<CreatorTipScreen> createState() => _CreatorTipScreenState();
}

class _CreatorTipScreenState extends State<CreatorTipScreen> {
  final _username = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late final WalletTransferAttemptStore _attemptStore =
      widget.attemptStore ??
      SecureWalletTransferAttemptStore(
        key: SecureWalletTransferAttemptStore.creatorTipStorageKey,
      );
  WalletTransferAttemptRecord? _pendingAttempt;
  bool _restoringAttempt = true;
  bool _attemptStoreUnavailable = false;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _restorePendingAttempt();
  }

  @override
  void dispose() {
    _username.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _restorePendingAttempt() async {
    try {
      final attempt = await _attemptStore.read();
      if (!mounted) return;
      if (attempt != null) {
        _username.text = attempt.recipientUsername;
        _amount.text = attempt.amount;
        _note.text = attempt.note;
      }
      setState(() {
        _pendingAttempt = attempt;
        _restoringAttempt = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _attemptStoreUnavailable = true;
        _restoringAttempt = false;
        _error =
            'A previous tip attempt could not be read safely. Do not start another tip until secure recovery storage is available.';
      });
    }
  }

  String _newIdempotencyKey() {
    final random = Random.secure();
    return List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
  }

  bool _isDefinitiveTipRejection(Object error) =>
      error is BackendApiException &&
      const {
        'INVALID_TRANSFER',
        'RECIPIENT_UNAVAILABLE',
        'INSUFFICIENT_FUNDS_OR_WALLET_UNAVAILABLE',
      }.contains(error.code);

  Future<void> _sendTip() async {
    if (_restoringAttempt || _attemptStoreUnavailable || _pendingAttempt != null) {
      return;
    }
    final username = _username.text.trim().replaceFirst(RegExp(r'^@'), '');
    final normalizedAmount = normalizeKesAmount(_amount.text.trim());
    final note = _note.text.trim();
    if (username.length < 2 ||
        normalizedAmount == null ||
        note.length > 280) {
      setState(() => _error =
          'Enter a valid Testagram username and an amount from KES 0.01 to KES 10,000.00.');
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final resolved = await widget.api.resolveWalletRecipient(username);
      final recipientId = (resolved['user_id'] ?? '').toString();
      final canonicalUsername = (resolved['username'] ?? username).toString();
      if (recipientId.isEmpty) {
        throw const BackendApiException('The creator account could not be verified.');
      }
      if (!mounted) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Confirm creator tip'),
          content: Text('Send KES $normalizedAmount to @$canonicalUsername?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Go back'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Send tip'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      final fingerprint = walletTransferFingerprint(
        recipientId: recipientId,
        amount: normalizedAmount,
        currency: 'KES',
        note: note,
      );
      final existing = await _attemptStore.read();
      if (existing != null && existing.fingerprint != fingerprint) {
        throw const BackendApiException(
          'An earlier tip has an unknown result. Check or retry that exact tip before starting another.',
        );
      }
      final attempt = existing ??
          WalletTransferAttemptRecord(
            fingerprint: fingerprint,
            idempotencyKey: _newIdempotencyKey(),
            recipientId: recipientId,
            recipientUsername: canonicalUsername,
            amount: normalizedAmount,
            currency: 'KES',
            note: note,
          );

      // Persist the confirmed payload before the request. A timeout or process
      // death must not turn a retry into a second debit.
      if (existing == null) {
        await _attemptStore.save(attempt);
      }
      if (mounted) setState(() => _pendingAttempt = attempt);

      await widget.api.tipWalletCreator(
        recipientId: attempt.recipientId,
        amount: attempt.amount,
        note: attempt.note,
        idempotencyKey: attempt.idempotencyKey,
      );
      await _attemptStore.clear();
      if (!mounted) return;
      setState(() {
        _pendingAttempt = null;
        _username.clear();
        _amount.clear();
        _note.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Your KES ${attempt.amount} tip to @${attempt.recipientUsername} was sent.',
          ),
        ),
      );
    } catch (error) {
      if (_isDefinitiveTipRejection(error)) {
        try {
          await _attemptStore.clear();
          if (mounted) setState(() => _pendingAttempt = null);
        } catch (_) {
          if (mounted) setState(() => _attemptStoreUnavailable = true);
        }
      }
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _resumePendingTip() async {
    final attempt = _pendingAttempt;
    if (attempt == null || _sending || _attemptStoreUnavailable) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      var alreadyCommitted = false;
      try {
        await widget.api.getWalletTransferStatus(attempt.idempotencyKey);
        alreadyCommitted = true;
      } on BackendApiException catch (error) {
        if (error.code != 'TRANSFER_NOT_FOUND') rethrow;
      }
      if (!alreadyCommitted) {
        // Replay the exact confirmed tip with its original key. Backend
        // idempotency and wallet row locks make this safe after a timeout.
        await widget.api.tipWalletCreator(
          recipientId: attempt.recipientId,
          amount: attempt.amount,
          note: attempt.note,
          idempotencyKey: attempt.idempotencyKey,
        );
      }
      await _attemptStore.clear();
      if (!mounted) return;
      setState(() {
        _pendingAttempt = null;
        _username.clear();
        _amount.clear();
        _note.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Your KES ${attempt.amount} tip to @${attempt.recipientUsername} was confirmed.',
          ),
        ),
      );
    } catch (error) {
      if (_isDefinitiveTipRejection(error)) {
        try {
          await _attemptStore.clear();
          if (mounted) setState(() => _pendingAttempt = null);
        } catch (_) {
          if (mounted) setState(() => _attemptStoreUnavailable = true);
        }
      }
      if (mounted) {
        setState(() => _error =
            'The tip is still unresolved. Its original idempotency key has been retained. $error');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasPendingAttempt = _pendingAttempt != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Gifts and tips')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(20),
            shrinkWrap: true,
            children: [
              Icon(Icons.card_giftcard_outlined,
                  size: 44, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text('Support a creator',
                  style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              const Text(
                'Send a one-time tip from your Testagram KES wallet. The recipient is verified before confirmation; the Backend records the transfer with an idempotency key.',
              ),
              if (_restoringAttempt) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text('Checking for an unfinished tip…'),
              ],
              if (hasPendingAttempt) ...[
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Unfinished tip needs reconciliation',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text(
                          'KES ${_pendingAttempt!.amount} to @${_pendingAttempt!.recipientUsername}. Testagram will check the original transfer before retrying it. Do not start another tip until this one is resolved.',
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _sending ? null : _resumePendingTip,
                          child: Text(_sending
                              ? 'Checking tip…'
                              : 'Check or safely retry tip'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              TextField(
                controller: _username,
                enabled: !_sending && !_restoringAttempt && !hasPendingAttempt &&
                    !_attemptStoreUnavailable,
                decoration: const InputDecoration(
                    labelText: 'Creator username', prefixText: '@'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amount,
                enabled: !_sending && !_restoringAttempt && !hasPendingAttempt &&
                    !_attemptStoreUnavailable,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Tip amount', prefixText: 'KES '),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                enabled: !_sending && !_restoringAttempt && !hasPendingAttempt &&
                    !_attemptStoreUnavailable,
                maxLength: 280,
                decoration:
                    const InputDecoration(labelText: 'Message (optional)'),
                maxLines: 3,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!,
                    style: TextStyle(color: theme.colorScheme.error)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _sending ||
                        _restoringAttempt ||
                        hasPendingAttempt ||
                        _attemptStoreUnavailable
                    ? null
                    : _sendTip,
                child: Text(
                    _sending ? 'Processing…' : 'Review and send tip'),
              ),
              const SizedBox(height: 8),
              Text(
                'Tips require sufficient available wallet balance. A confirmed tip is a real wallet transfer, not a simulated gift.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
