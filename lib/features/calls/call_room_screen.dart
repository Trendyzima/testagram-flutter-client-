import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/backend_api.dart';

/// Identifies the canonical Data Centre realtime envelope for a remote call end.
bool isCallEndedRealtimeEvent(Map<String, dynamic> message) =>
    message['type'] == 'event' && message['event_type'] == 'call.ended';

class CallRoomScreen extends StatefulWidget {
  const CallRoomScreen({
    super.key,
    required this.api,
    required this.conversationId,
    required this.conversationTitle,
    this.initialCall,
  });

  final BackendApi api;
  final String conversationId;
  final String conversationTitle;
  final Map<String, dynamic>? initialCall;

  @override
  State<CallRoomScreen> createState() => _CallRoomScreenState();
}

class _CallRoomScreenState extends State<CallRoomScreen> {
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();
  final List<RTCIceCandidate> _pendingCandidates = [];

  List<Map<String, dynamic>> _history = [];
  Map<String, dynamic>? _activeCall;
  RTCPeerConnection? _peer;
  MediaStream? _localStream;
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _signalSubscription;
  Timer? _ticketRenewalTimer;
  bool _renewingSignaling = false;
  bool _loading = true;
  bool _connecting = false;
  bool _connected = false;
  bool _offerSent = false;
  bool _remoteDescriptionSet = false;
  bool _microphoneEnabled = true;
  bool _cameraEnabled = true;
  bool _isCaller = false;
  bool _renderersReady = false;
  bool _localRendererInitialized = false;
  bool _remoteRendererInitialized = false;
  bool _disposed = false;
  String _kind = 'video';
  String? _error;
  String _transportState = 'Not connected';

  @override
  void initState() {
    super.initState();
    _activeCall = widget.initialCall;
    _kind = (_activeCall?['kind'] ?? 'video').toString();
    unawaited(_initializeRenderers());
    _loadHistory();
  }

  Future<void> _initializeRenderers() async {
    try {
      await _localRenderer.initialize();
      _localRendererInitialized = true;
      if (_disposed) {
        await _localRenderer.dispose();
        _localRendererInitialized = false;
        return;
      }
      await _remoteRenderer.initialize();
      _remoteRendererInitialized = true;
      if (_disposed) {
        await _remoteRenderer.dispose();
        _remoteRendererInitialized = false;
        if (_localRendererInitialized) {
          await _localRenderer.dispose();
          _localRendererInitialized = false;
        }
        return;
      }
      if (mounted) setState(() => _renderersReady = true);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not initialize call video: $error');
    }
  }

  Map<String, dynamic> _data(Map<String, dynamic> response) {
    final raw = response['data'];
    return raw is Map ? Map<String, dynamic>.from(raw) : response;
  }

  Future<void> _loadHistory() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = await widget.api.listConversationCalls(widget.conversationId);
      final raw = _data(response)['items'];
      final items = raw is List
          ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _history = items);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startCall(String kind) async {
    if (_connecting || _connected) return;
    setState(() { _connecting = true; _error = null; _kind = kind; _isCaller = true; });
    try {
      final response = await widget.api.createCallSession(widget.conversationId, kind: kind);
      final call = _data(response);
      if ((call['call_id'] ?? '').toString().isEmpty) {
        throw const FormatException('Backend did not return a call ID.');
      }
      if (mounted) setState(() => _activeCall = call);
      await _connect(call);
      await _loadHistory();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
      await _cleanupTransport();
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _joinCall() async {
    final callId = (_activeCall?['call_id'] ?? _activeCall?['id'] ?? '').toString();
    if (callId.isEmpty || _connecting || _connected) return;
    setState(() { _connecting = true; _error = null; _isCaller = false; });
    try {
      final response = await widget.api.joinCallSession(callId);
      final media = _data(response);
      media['call_id'] = callId;
      media['kind'] = _kind;
      if (mounted) setState(() => _activeCall = {...?_activeCall, ...media});
      await _connect(media);
      await _loadHistory();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
      await _cleanupTransport();
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _connect(Map<String, dynamic> call) async {
    if (!_renderersReady) await _initializeRenderers();
    if (!_renderersReady) throw StateError('Call renderers are not ready.');
    final callId = (call['call_id'] ?? call['id'] ?? '').toString();
    final ticket = (call['ticket'] ?? '').toString();
    final websocketUrl = Uri.tryParse((call['websocket_url'] ?? '').toString());
    final rawServers = call['ice_servers'];
    if (callId.isEmpty || ticket.isEmpty || websocketUrl == null ||
        websocketUrl.scheme != 'wss' || websocketUrl.host.isEmpty || rawServers is! List) {
      throw const FormatException('Backend returned incomplete call transport credentials.');
    }
    final iceServers = rawServers
        .whereType<Map>()
        .map((server) => Map<String, dynamic>.from(server))
        .toList();
    if (iceServers.isEmpty || !iceServers.any((server) => server['username'] != null && server['credential'] != null)) {
      throw const FormatException('Backend did not provide a TURN relay credential.');
    }

    final peer = await createPeerConnection({
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    });
    _peer = peer;
    final mediaConstraints = <String, dynamic>{
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': _kind == 'video'
          ? {
              'facingMode': 'user',
              'width': {'ideal': 1280},
              'height': {'ideal': 720},
              'frameRate': {'ideal': 24, 'max': 30},
            }
          : false,
    };
    final local = await navigator.mediaDevices.getUserMedia(mediaConstraints);
    _localStream = local;
    _localRenderer.srcObject = local;
    for (final track in local.getTracks()) {
      await peer.addTrack(track, local);
    }

    peer.onIceCandidate = (candidate) {
      if (candidate.candidate != null && candidate.candidate!.isNotEmpty) {
        _sendSignal({'type': 'candidate', 'candidate': candidate.toMap()});
      }
    };
    peer.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remoteRenderer.srcObject = event.streams.first;
        if (mounted) setState(() => _transportState = 'Remote media received');
      }
    };
    peer.onConnectionState = (state) {
      final label = state.toString().split('.').last;
      if (mounted) {
        setState(() {
          _transportState = label;
          _connected = label.toLowerCase().contains('connected');
        });
      }
    };

    await _openSignalingChannel(websocketUrl, ticket);
    _scheduleTicketRenewal();
    if (mounted) setState(() => _transportState = 'Waiting for the other participant');
  }

  Future<void> _openSignalingChannel(Uri websocketUrl, String ticket) async {
    final nextChannel = WebSocketChannel.connect(
      websocketUrl,
      protocols: ['testagram.realtime.v1', 'ticket.$ticket'],
    );
    await nextChannel.ready.timeout(const Duration(seconds: 12));
    final nextSubscription = nextChannel.stream.listen(
      (message) => unawaited(_handleSignal(message)),
      onError: (Object error) {
        if (identical(_channel, nextChannel) && mounted) {
          setState(() => _error = 'Call signaling disconnected: $error');
        }
      },
      onDone: () {
        if (!identical(_channel, nextChannel) || _disposed || _peer == null) return;
        if (mounted) {
          setState(() => _transportState = 'Signaling disconnected; reconnecting');
        }
        _scheduleTicketRenewal(delay: const Duration(seconds: 3));
      },
      cancelOnError: false,
    );

    final previousSubscription = _signalSubscription;
    final previousChannel = _channel;
    _channel = nextChannel;
    _signalSubscription = nextSubscription;
    await previousSubscription?.cancel();
    if (previousChannel != null && !identical(previousChannel, nextChannel)) {
      try { await previousChannel.sink.close(); } catch (_) { /* already closed */ }
    }
  }

  void _scheduleTicketRenewal({Duration delay = const Duration(seconds: 90)}) {
    _ticketRenewalTimer?.cancel();
    if (_disposed || _peer == null || _activeCall == null) return;
    _ticketRenewalTimer = Timer(delay, () => unawaited(_renewSignalingTicket()));
  }

  Future<void> _renewSignalingTicket() async {
    if (_renewingSignaling || _disposed || _peer == null) return;
    final callId = (_activeCall?['call_id'] ?? _activeCall?['id'] ?? '').toString();
    if (callId.isEmpty) return;
    _renewingSignaling = true;
    try {
      final response = await widget.api.getCallMediaToken(callId);
      final media = _data(response);
      final ticket = (media['ticket'] ?? '').toString();
      final websocketUrl = Uri.tryParse((media['websocket_url'] ?? '').toString());
      final rawServers = media['ice_servers'];
      if (ticket.isEmpty || websocketUrl == null ||
          websocketUrl.scheme != 'wss' || websocketUrl.host.isEmpty ||
          rawServers is! List) {
        throw const FormatException('Backend returned incomplete renewed call credentials.');
      }
      final iceServers = rawServers
          .whereType<Map>()
          .map((server) => Map<String, dynamic>.from(server))
          .toList();
      if (iceServers.isEmpty ||
          !iceServers.any((server) => server['username'] != null && server['credential'] != null)) {
        throw const FormatException('Backend did not provide renewed TURN credentials.');
      }
      await _openSignalingChannel(websocketUrl, ticket);
      // Keep the active peer connection while refreshing credentials used by
      // any subsequent ICE negotiation. The current media session is not
      // restarted merely because its signaling ticket rotates.
      await _peer?.setConfiguration({
        'iceServers': iceServers,
        'sdpSemantics': 'unified-plan',
        'bundlePolicy': 'max-bundle',
        'rtcpMuxPolicy': 'require',
      });
      if (mounted) setState(() => _error = null);
      _scheduleTicketRenewal();
    } catch (error) {
      // A failed refresh may mean the peer ended the call. Check the
      // Backend-authoritative lifecycle before deciding whether to retry.
      try {
        final current = _data(await widget.api.getCallSession(callId));
        final status = (current['status'] ?? '').toString();
        if (!const {'ringing', 'active'}.contains(status)) {
          await _cleanupTransport();
          if (mounted) {
            setState(() {
              _connected = false;
              _connecting = false;
              _transportState = 'Call ended';
              _activeCall = {...?_activeCall, 'status': 'ended'};
            });
          }
          return;
        }
      } catch (_) {
        // Backend may be temporarily unreachable; keep the session and retry.
      }
      if (mounted) setState(() => _error = 'Call signaling renewal failed; retrying: $error');
      _scheduleTicketRenewal(delay: const Duration(seconds: 10));
    } finally {
      _renewingSignaling = false;
    }
  }

  Future<void> _handleSignal(dynamic raw) async {
    if (raw is! String || _peer == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final message = Map<String, dynamic>.from(decoded);
      switch (message['type']) {
        case 'event':
          if (isCallEndedRealtimeEvent(message)) {
            await _cleanupTransport();
            if (mounted) {
              setState(() {
                _connected = false;
                _connecting = false;
                _transportState = 'Call ended';
                _activeCall = {...?_activeCall, 'status': 'ended'};
              });
            }
          }
          break;
        case 'presence':
          final count = (message['participant_count'] as num?)?.toInt() ?? 0;
          if (_isCaller && count >= 2 && !_offerSent) await _createOffer();
          break;
        case 'offer':
          final sdp = message['sdp'];
          if (sdp is! String || sdp.isEmpty) return;
          await _peer!.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
          _remoteDescriptionSet = true;
          await _drainCandidates();
          final answer = await _peer!.createAnswer();
          await _peer!.setLocalDescription(answer);
          _sendSignal({'type': 'answer', 'sdp': answer.sdp});
          break;
        case 'answer':
          final sdp = message['sdp'];
          if (sdp is! String || sdp.isEmpty) return;
          await _peer!.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
          _remoteDescriptionSet = true;
          await _drainCandidates();
          break;
        case 'candidate':
          final rawCandidate = message['candidate'];
          if (rawCandidate is! Map) return;
          final value = Map<String, dynamic>.from(rawCandidate);
          final candidate = value['candidate'];
          if (candidate is! String || candidate.isEmpty) return;
          final ice = RTCIceCandidate(
            candidate,
            value['sdpMid'] as String?,
            (value['sdpMLineIndex'] as num?)?.toInt(),
          );
          if (_remoteDescriptionSet) {
            await _peer!.addCandidate(ice);
          } else {
            _pendingCandidates.add(ice);
          }
          break;
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not process call signaling: $error');
    }
  }

  Future<void> _createOffer() async {
    final peer = _peer;
    if (peer == null || _offerSent) return;
    _offerSent = true;
    final offer = await peer.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': _kind == 'video',
    });
    await peer.setLocalDescription(offer);
    _sendSignal({'type': 'offer', 'sdp': offer.sdp});
    if (mounted) setState(() => _transportState = 'Negotiating peer connection');
  }

  Future<void> _drainCandidates() async {
    final peer = _peer;
    if (peer == null) return;
    for (final candidate in _pendingCandidates) {
      await peer.addCandidate(candidate);
    }
    _pendingCandidates.clear();
  }

  void _sendSignal(Map<String, dynamic> value) {
    final channel = _channel;
    if (channel == null) return;
    try {
      channel.sink.add(jsonEncode(value));
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not send call signaling: $error');
    }
  }

  Future<void> _toggleMicrophone() async {
    final tracks = _localStream?.getAudioTracks() ?? [];
    if (tracks.isEmpty) return;
    final enabled = !_microphoneEnabled;
    for (final track in tracks) {
      track.enabled = enabled;
    }
    if (mounted) setState(() => _microphoneEnabled = enabled);
  }

  Future<void> _toggleCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? [];
    if (tracks.isEmpty) return;
    final enabled = !_cameraEnabled;
    for (final track in tracks) {
      track.enabled = enabled;
    }
    if (mounted) setState(() => _cameraEnabled = enabled);
  }

  Future<void> _endCall() async {
    final callId = (_activeCall?['call_id'] ?? _activeCall?['id'] ?? '').toString();
    try {
      if (callId.isNotEmpty) await widget.api.endCallSession(callId);
    } catch (error) {
      if (mounted) setState(() => _error = 'Call ended locally; Backend confirmation failed: $error');
    } finally {
      await _cleanupTransport();
      if (mounted) {
        setState(() {
          _connected = false;
          _transportState = 'Call ended';
          _activeCall = {...?_activeCall, 'status': 'ended'};
        });
      }
      await _loadHistory();
    }
  }

  Future<void> _cleanupTransport() async {
    _ticketRenewalTimer?.cancel();
    _ticketRenewalTimer = null;
    await _signalSubscription?.cancel();
    _signalSubscription = null;
    try { await _channel?.sink.close(); } catch (_) { /* already closed */ }
    _channel = null;
    final peer = _peer;
    _peer = null;
    try { await peer?.close(); } catch (_) { /* already closed */ }
    final stream = _localStream;
    _localStream = null;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        try { await track.stop(); } catch (_) { /* already stopped */ }
      }
      try { await stream.dispose(); } catch (_) { /* already disposed */ }
    }
    if (_localRendererInitialized) _localRenderer.srcObject = null;
    if (_remoteRendererInitialized) _remoteRenderer.srcObject = null;
    _pendingCandidates.clear();
    _remoteDescriptionSet = false;
    _offerSent = false;
  }

  @override
  void dispose() {
    final callId = (_activeCall?['call_id'] ?? _activeCall?['id'] ?? '').toString();
    if (callId.isNotEmpty && (_connected || _connecting)) {
      unawaited(widget.api.endCallSession(callId).catchError((_) => <String, dynamic>{}));
    }
    _disposed = true;
    unawaited(_disposeCallResources());
    super.dispose();
  }

  Future<void> _disposeCallResources() async {
    await _cleanupTransport();
    if (_localRendererInitialized) {
      try { await _localRenderer.dispose(); } catch (_) { /* already disposed */ }
      _localRendererInitialized = false;
    }
    if (_remoteRendererInitialized) {
      try { await _remoteRenderer.dispose(); } catch (_) { /* already disposed */ }
      _remoteRendererInitialized = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeCall;
    final callId = (active?['call_id'] ?? active?['id'] ?? '').toString();
    final canJoin = callId.isNotEmpty &&
        const {'ringing', 'active'}.contains((active?['status'] ?? '').toString()) &&
        !_connected && !_connecting;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Voice & video'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _loadHistory,
            tooltip: 'Refresh call history',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(widget.conversationTitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text(
            'One-to-one WebRTC calls. Media uses DTLS-SRTP transport encryption; Testagram E2EE is not enabled.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          if (_kind == 'video' && _remoteRenderer.srcObject != null)
            SizedBox(
              height: 260,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: RTCVideoView(
                  _remoteRenderer,
                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                ),
              ),
            )
          else
            const SizedBox(
              height: 180,
              child: Center(child: Icon(Icons.call, size: 72)),
            ),
          if (_kind == 'video' && _localRenderer.srcObject != null)
            Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                height: 110,
                width: 84,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: RTCVideoView(
                    _localRenderer,
                    mirror: true,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Center(child: Text(_transportState)),
          if (_activeCall != null)
            const Card(
              child: ListTile(
                leading: Icon(Icons.shield_outlined),
                title: Text('Transport security'),
                subtitle: Text('DTLS-SRTP in transit · Not end-to-end encrypted'),
                trailing: Icon(Icons.info_outline),
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 12),
          if (_connecting) const Center(child: CircularProgressIndicator()),
          if (_connected) ...[
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              children: [
                IconButton.filledTonal(
                  onPressed: _toggleMicrophone,
                  tooltip: _microphoneEnabled ? 'Mute microphone' : 'Unmute microphone',
                  icon: Icon(_microphoneEnabled ? Icons.mic : Icons.mic_off),
                ),
                if (_kind == 'video')
                  IconButton.filledTonal(
                    onPressed: _toggleCamera,
                    tooltip: _cameraEnabled ? 'Turn camera off' : 'Turn camera on',
                    icon: Icon(_cameraEnabled ? Icons.videocam : Icons.videocam_off),
                  ),
                IconButton.filled(
                  onPressed: _endCall,
                  tooltip: 'End call',
                  icon: const Icon(Icons.call_end),
                ),
              ],
            ),
          ] else if (canJoin) ...[
            FilledButton.icon(
              onPressed: _joinCall,
              icon: const Icon(Icons.call),
              label: const Text('Join call'),
            ),
            OutlinedButton.icon(
              onPressed: _endCall,
              icon: const Icon(Icons.call_end),
              label: const Text('Decline / end call'),
            ),
          ] else if (!_connecting) ...[
            FilledButton.icon(
              onPressed: () => _startCall('voice'),
              icon: const Icon(Icons.call),
              label: const Text('Start voice call'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _startCall('video'),
              icon: const Icon(Icons.videocam),
              label: const Text('Start video call'),
            ),
          ],
          const SizedBox(height: 24),
          Text('Call history', style: Theme.of(context).textTheme.titleLarge),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (!_loading && _history.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('No calls in this conversation yet.'),
            ),
          for (final call in _history)
            ListTile(
              leading: Icon(call['kind'] == 'voice' ? Icons.call : Icons.videocam_outlined),
              title: Text('${(call['kind'] ?? 'video').toString().toUpperCase()} call'),
              subtitle: Text(
                'Status: ${(call['status'] ?? 'unknown').toString()} · Transport encryption only',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                setState(() {
                  _activeCall = call;
                  _kind = (call['kind'] ?? 'video').toString();
                });
              },
            ),
        ],
      ),
    );
  }
}
