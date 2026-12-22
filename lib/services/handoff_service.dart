import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Pure **Bluetooth RFCOMM** peer-to-peer handoff service between PC (Windows)
/// and Mobile (Android) — no Wi-Fi, no UDP, no HTTP server.
///
/// Uses the custom RFCOMM UUID `A1B2C3D4-E5F6-4711-8899-001122334455` between
/// already-paired devices. On Android, a native Foreground Service keeps the
/// listener alive even when the app UI is closed/backgrounded; on Windows, the
/// app minimizes to the system tray so Bluetooth switching always works.
class HandoffService {
  HandoffService({
    required this.onRemoteRelease,
    required this.onRemoteTakeover,
    required this.getLocalStatus,
    required this.onPeersChanged,
    required this.sendBtMessage,
  }) : localRole = (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
            ? 'pc'
            : 'mobile';

  final String localRole; // 'pc' or 'mobile'
  final Future<Map<String, dynamic>> Function() onRemoteRelease;
  final Future<Map<String, dynamic>> Function() onRemoteTakeover;
  final Map<String, dynamic> Function() getLocalStatus;
  final VoidCallback onPeersChanged;
  final Future<bool> Function(String message) sendBtMessage;

  Timer? _statusTimer;
  bool btPeerConnected = false;
  String? btPeerName;
  bool btPeerBudsConnected = false;
  bool btPeerRadioEnabled = true;
  int _btReqId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pendingBtReplies = {};

  bool get hasAnyPeer => btPeerConnected;
  bool get peerHoldsBuds => btPeerConnected && btPeerBudsConnected;
  bool get peerRadioEnabled => btPeerRadioEnabled;
  String get oppositeRole => localRole == 'pc' ? 'mobile' : 'pc';

  Future<void> start() async {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _sendBtStatus(),
    );
  }

  void onBtPeerConnected(String name) {
    btPeerConnected = true;
    btPeerName = name;
    _sendBtStatus();
    onPeersChanged();
  }

  void onBtPeerDisconnected() {
    btPeerConnected = false;
    btPeerName = null;
    btPeerBudsConnected = false;
    for (final c in _pendingBtReplies.values) {
      if (!c.isCompleted) {
        c.complete({'ok': false, 'error': 'Bluetooth peer disconnected'});
      }
    }
    _pendingBtReplies.clear();
    onPeersChanged();
  }

  Future<void> onBtPeerMessage(String raw) async {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'] as String?;

      if (type == 'status') {
        final nextConn = decoded['connected'] == true;
        final nextBt = decoded['btEnabled'] == true;
        final changed = nextConn != btPeerBudsConnected ||
            nextBt != btPeerRadioEnabled;
        btPeerBudsConnected = nextConn;
        btPeerRadioEnabled = nextBt;
        if (changed) onPeersChanged();
      } else if (type == 'cmd') {
        final id = decoded['id'] as int?;
        final action = decoded['action'] as String?;
        Map<String, dynamic> res;
        if (action == 'release') {
          res = await onRemoteRelease();
        } else if (action == 'takeover') {
          res = await onRemoteTakeover();
        } else {
          res = {'ok': false, 'error': 'Unknown action'};
        }
        if (id != null) {
          await sendBtMessage(
            jsonEncode({'type': 'reply', 'id': id, 'ok': true, ...res}),
          );
        }
        _sendBtStatus();
      } else if (type == 'reply') {
        final id = decoded['id'] as int?;
        final completer = id != null ? _pendingBtReplies.remove(id) : null;
        if (completer != null && !completer.isCompleted) {
          completer.complete(decoded);
        }
      }
    } catch (_) {}
  }

  void broadcastStatusNow() => _sendBtStatus();

  void _sendBtStatus() {
    if (!btPeerConnected) return;
    final status = getLocalStatus();
    unawaited(
      sendBtMessage(
        jsonEncode({
          'type': 'status',
          'role': localRole,
          'connected': status['connected'] == true,
          'btEnabled': status['btEnabled'] == true,
        }),
      ),
    );
  }

  Future<Map<String, dynamic>?> sendRelease() {
    if (!btPeerConnected) return Future.value(null);
    return _sendBtCommand('release', timeoutSeconds: 6);
  }

  Future<Map<String, dynamic>?> sendTakeover() {
    if (!btPeerConnected) return Future.value(null);
    return _sendBtCommand('takeover', timeoutSeconds: 12);
  }

  Future<Map<String, dynamic>?> _sendBtCommand(
    String action, {
    int timeoutSeconds = 6,
  }) async {
    final id = _btReqId++;
    final completer = Completer<Map<String, dynamic>>();
    _pendingBtReplies[id] = completer;
    final sent = await sendBtMessage(
      jsonEncode({'type': 'cmd', 'id': id, 'action': action}),
    );
    if (!sent) {
      _pendingBtReplies.remove(id);
      return null;
    }
    return completer.future.timeout(
      Duration(seconds: timeoutSeconds),
      onTimeout: () {
        _pendingBtReplies.remove(id);
        return {'ok': false, 'error': 'Bluetooth peer timeout'};
      },
    );
  }

  void dispose() {
    _statusTimer?.cancel();
  }
}
