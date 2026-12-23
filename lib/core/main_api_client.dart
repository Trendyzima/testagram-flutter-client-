import 'dart:convert';

import 'package:http/http.dart' as http;

import 'backend_api.dart';

/// Typed transport for Main Worker routes that have replaced legacy
/// generic capability calls. This client never falls back to the old Backend.
class MainApiClient {
  MainApiClient({required this.api, http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final BackendApi api;
  final http.Client _client;
  final bool _ownsClient;

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
  }) async {
    Future<http.Response> sendWithToken(String? token) async {
      final request = http.Request(method, uri)
        ..headers['accept'] = 'application/json';
      if (token != null && token.isNotEmpty) {
        request.headers['authorization'] = 'Bearer $token';
      }
      if (body != null) {
        request.headers['content-type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final streamed = await _client.send(request);
      return http.Response.fromStream(streamed);
    }

    var token = await api.getAccessToken(forceRefresh: false);
    var response = await sendWithToken(token);
    if (response.statusCode == 401) {
      final refreshed = await api.getAccessToken(forceRefresh: true);
      if (refreshed != null && refreshed.isNotEmpty && refreshed != token) {
        token = refreshed;
        response = await sendWithToken(token);
      }
    }
    dynamic decoded;
    try {
      decoded = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body);
    } on FormatException {
      throw BackendApiException(
        'Main returned an invalid JSON response.',
        statusCode: response.statusCode,
        code: 'INVALID_MAIN_RESPONSE',
      );
    }
    if (decoded is! Map) {
      throw BackendApiException(
        'Main returned an unexpected response shape.',
        statusCode: response.statusCode,
        code: 'INVALID_MAIN_RESPONSE',
      );
    }
    final payload = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = payload['error'];
      final message = payload['message'] ??
          (error is Map ? error['message'] : error) ??
          'Main request failed.';
      final code = payload['code'] ?? (error is Map ? error['code'] : null);
      throw BackendApiException(
        message.toString(),
        statusCode: response.statusCode,
        code: code?.toString(),
      );
    }
    return payload;
  }

  Map<String, dynamic> _data(Map<String, dynamic> response) {
    final value = response['data'];
    return value is Map ? Map<String, dynamic>.from(value) : response;
  }

  /// Main returns peer IDs, not opaque conversation IDs. Use the peer ID as
  /// the stable key for GET /api/messages?with={peer_user_id}.
  Future<Map<String, dynamic>> listConversations({int limit = 50}) async {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    final response = await _request('GET', api.baseUri.resolve('/api/messages'));
    final data = _data(response);
    final raw = data['conversations'];
    final items = raw is List
        ? raw.whereType<Map>().map((entry) {
            final row = Map<String, dynamic>.from(entry);
            final peerId = (row['user_id'] ?? '').toString();
            final peerName = (row['display_name'] ?? 'Member').toString();
            return <String, dynamic>{
              ...row,
              'id': peerId,
              'kind': 'direct',
              'title': peerName,
              'other_members': [{'display_name': peerName}],
              'latest_message': {'created_at': row['created_at'] ?? ''},
            };
          }).where((row) => (row['id'] ?? '').toString().isNotEmpty).toList()
        : <Map<String, dynamic>>[];
    return {...response, 'data': {...data, 'items': items}};
  }

  /// Main exposes only metadata for existing conversations while E2EE is
  /// incomplete. This scoped GET also marks incoming messages as read.
  Future<Map<String, dynamic>> listMessages(String peerUserId, {int limit = 50}) async {
    if (peerUserId.trim().isEmpty || limit < 1 || limit > 100) {
      throw ArgumentError('Peer ID or message limit is invalid');
    }
    final uri = api.baseUri.resolve('/api/messages').replace(
      queryParameters: {'with': peerUserId.trim()},
    );
    final response = await _request('GET', uri);
    final data = _data(response);
    final raw = data['messages'];
    final items = raw is List
        ? raw.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList()
        : <Map<String, dynamic>>[];
    return {...response, 'data': {...data, 'items': items}};
  }

  /// Resolves an exact discoverable username using Main's privacy-filtered
  /// people search rather than the retired generic capability endpoint.
  Future<Map<String, dynamic>> resolveProfileUsername(String username) async {
    final normalized = username.trim().replaceFirst(RegExp(r'^@'), '');
    if (!RegExp(r'^[A-Za-z0-9_.]{2,30}$').hasMatch(normalized)) {
      throw ArgumentError.value(username, 'username', 'Enter a valid Testagram username');
    }
    final uri = api.baseUri.resolve('/api/search').replace(queryParameters: {
      'q': normalized,
      'kind': 'people',
      'limit': '20',
    });
    final response = await _request('GET', uri);
    final data = _data(response);
    final rawPeople = data['people'];
    Map<String, dynamic>? match;
    if (rawPeople is List) {
      for (final entry in rawPeople) {
        if (entry is Map) {
          final person = Map<String, dynamic>.from(entry);
          if ((person['username'] ?? '').toString().toLowerCase() == normalized.toLowerCase()) {
            match = person;
            break;
          }
        }
      }
    }
    if (match == null || (match['id'] ?? '').toString().isEmpty) {
      throw const BackendApiException(
        'That account was not found or is not discoverable.',
        statusCode: 404,
        code: 'PROFILE_NOT_FOUND',
      );
    }
    return {...response, 'data': match};
  }

  /// Main currently rejects new message writes until device-key verification
  /// and end-to-end encryption are enabled.
  Future<Map<String, dynamic>> sendEncryptedMessage({
    required String peerUserId,
    required String ciphertext,
    required String nonce,
    required String clientMessageId,
    required int epoch,
    String aad = '',
  }) {
    if (peerUserId.trim().isEmpty || ciphertext.isEmpty || nonce.isEmpty ||
        clientMessageId.trim().isEmpty || epoch < 1) {
      throw ArgumentError('Encrypted message envelope is incomplete');
    }
    return _request('POST', api.baseUri.resolve('/api/messages'), body: {
      'conversation_id': peerUserId.trim(),
      'ciphertext': ciphertext,
      'nonce': nonce,
      'client_message_id': clientMessageId.trim(),
      'e2ee_epoch': epoch,
      'aad': aad,
    });
  }

  static Future<Map<String, dynamic>> resolveProfileUsernameOnce(
    BackendApi api,
    String username,
  ) async {
    final client = MainApiClient(api: api);
    try {
      return await client.resolveProfileUsername(username);
    } finally {
      client.close();
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
