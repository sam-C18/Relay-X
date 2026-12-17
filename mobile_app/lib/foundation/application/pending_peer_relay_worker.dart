import 'dart:async';

import '../contracts/communication_port.dart';
import '../contracts/sos_protocol.dart';
import '../persistence/sqlite_sos_storage.dart';

/// Repeats pending SOS messages to newly encountered peers until a gateway
/// acknowledges them or their protocol lifetime expires.
class PendingPeerRelayWorker {
  PendingPeerRelayWorker({
    required BackendSyncOutbox outbox,
    required CommunicationPort communication,
    DateTime Function()? now,
  })  : _outbox = outbox,
        _communication = communication,
        _now = now ?? DateTime.now;

  final BackendSyncOutbox _outbox;
  final CommunicationPort _communication;
  final DateTime Function() _now;
  final JsonSosPayloadCodec _codec = const JsonSosPayloadCodec();
  Timer? _timer;
  bool _running = false;
  bool _disposed = false;

  Future<void> start() async {
    if (_disposed || _timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => relayPending());
    await relayPending();
  }

  Future<void> relayPending() async {
    if (_disposed || _running || _communication.connectedPeerIds.isEmpty) {
      return;
    }
    _running = true;
    try {
      final now = _now().toUtc();
      final pending = await _outbox.getAll();
      for (final item in pending) {
        if (_disposed) break;
        final message = item.message;
        if (!message.expiresAt.isAfter(now) ||
            message.hopCount >= message.hopLimit) {
          continue;
        }
        final remainingTtl = message.expiresAt.difference(now).inSeconds;
        if (remainingTtl <= 0) continue;
        final forwarded = SosEnvelope(
          messageId: message.messageId,
          originId: message.originId,
          nonce: message.nonce,
          createdAt: message.createdAt,
          expiresAt: message.expiresAt,
          ttlSeconds: remainingTtl < message.ttlSeconds
              ? remainingTtl
              : message.ttlSeconds,
          hopCount: message.hopCount + 1,
          hopLimit: message.hopLimit,
          payload: message.payload,
          status: message.status,
          authentication: message.authentication,
        );
        try {
          await _communication.broadcast(_codec.encode(forwarded));
        } catch (_) {
          // Keep the message queued and try again while its lifetime remains.
        }
      }
    } catch (_) {
      // A transient storage failure is retried on the next polling interval.
    } finally {
      _running = false;
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
