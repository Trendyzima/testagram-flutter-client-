import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Tracks a transfer intent so retries reuse the same Backend idempotency key.
/// The fingerprint excludes mutable UI state and includes every value that
/// determines the server-side transfer payload.
String walletTransferFingerprint({
  required String recipientId,
  required String amount,
  required String currency,
  required String note,
}) {
  final intent = <String>[
    recipientId.trim(),
    amount.trim(),
    currency.trim().toUpperCase(),
    note.trim(),
  ];
  return sha256.convert(utf8.encode(jsonEncode(intent))).toString();
}

class WalletTransferAttempt {
  String? _fingerprint;
  String? _idempotencyKey;

  String keyFor({
    required String fingerprint,
    required String Function() generateKey,
  }) {
    if (_fingerprint != fingerprint || _idempotencyKey == null) {
      _fingerprint = fingerprint;
      _idempotencyKey = generateKey();
    }
    return _idempotencyKey!;
  }

  void complete(String fingerprint) {
    if (_fingerprint != fingerprint) return;
    _fingerprint = null;
    _idempotencyKey = null;
  }
}

class WalletTransferAttemptRecord {
  const WalletTransferAttemptRecord({
    required this.fingerprint,
    required this.idempotencyKey,
    required this.recipientId,
    required this.recipientUsername,
    required this.amount,
    required this.currency,
    required this.note,
  });

  final String fingerprint;
  final String idempotencyKey;
  final String recipientId;
  final String recipientUsername;
  final String amount;
  final String currency;
  final String note;

  Map<String, Object> toJson() => {
        'fingerprint': fingerprint,
        'idempotency_key': idempotencyKey,
        'recipient_id': recipientId,
        'recipient_username': recipientUsername,
        'amount': amount,
        'currency': currency,
        'note': note,
      };

  static WalletTransferAttemptRecord? fromJson(Object? value) {
    if (value is! Map) return null;
    final fingerprint = (value['fingerprint'] ?? '').toString();
    final key = (value['idempotency_key'] ?? value['idempotencykey'] ?? '').toString();
    final recipientId = (value['recipient_id'] ?? '').toString();
    final username = (value['recipient_username'] ?? '').toString();
    final amount = (value['amount'] ?? '').toString();
    final currency = (value['currency'] ?? '').toString().toUpperCase();
    final note = (value['note'] ?? '').toString();
    final amountValid = RegExp(r'^[0-9]+([.][0-9]{1,2})?$').hasMatch(amount) &&
        (double.tryParse(amount) ?? 0) > 0 &&
        (double.tryParse(amount) ?? 10001) <= 10000;
    if (fingerprint.length != 64 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint) ||
        key.length < 8 || key.length > 128 ||
        recipientId.isEmpty || recipientId.length > 64 ||
        username.length < 2 || username.length > 30 ||
        !amountValid || currency != 'KES' || note.length > 280) {
      return null;
    }
    final expectedFingerprint = walletTransferFingerprint(
      recipientId: recipientId,
      amount: amount,
      currency: currency,
      note: note,
    );
    if (expectedFingerprint != fingerprint) return null;
    return WalletTransferAttemptRecord(
      fingerprint: fingerprint,
      idempotencyKey: key,
      recipientId: recipientId,
      recipientUsername: username,
      amount: amount,
      currency: currency,
      note: note,
    );
  }
}

abstract interface class WalletTransferAttemptStore {
  Future<WalletTransferAttemptRecord?> read();
  Future<void> save(WalletTransferAttemptRecord attempt);
  Future<void> clear();
}

/// Stores the confirmed transfer intent before the network request. The key
/// survives process death so a retry cannot accidentally create a second debit.
class SecureWalletTransferAttemptStore implements WalletTransferAttemptStore {
  SecureWalletTransferAttemptStore({
    FlutterSecureStorage? storage,
    String this._key = storageKey,
  }) : _storage = storage ?? const FlutterSecureStorage();

  static const storageKey = 'testagram.wallet.transfer-attempt.v1';
  static const creatorTipStorageKey = 'testagram.wallet.tip-attempt.v1';
  final FlutterSecureStorage _storage;
  final String _key;

  @override
  Future<WalletTransferAttemptRecord?> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      final attempt = WalletTransferAttemptRecord.fromJson(decoded);
      if (attempt == null) {
        throw const FormatException('Stored wallet transfer attempt is invalid');
      }
      return attempt;
    } on FormatException {
      // An ambiguous transfer must never be silently discarded.
      rethrow;
    }
  }

  @override
  Future<void> save(WalletTransferAttemptRecord attempt) =>
      _storage.write(key: _key, value: jsonEncode(attempt.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
