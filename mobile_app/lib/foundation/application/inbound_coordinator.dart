import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../contracts/communication_port.dart';
import '../contracts/relay_strategy.dart';
import '../contracts/sos_protocol.dart';
import '../contracts/sos_repository_contract.dart';

/// App-scoped receive pipeline. Peer relays go directly to transports;
/// backend synchronization uses its independent durable queue contract.
class InboundCoordinator {
  InboundCoordinator({
    required CommunicationPort communication,
    required SosRepositoryContract repository,
    required RelayStrategy relayStrategy,
    required SosPayloadCodec codec,
    required MessageAuthenticator authenticator,
    required BackendSyncQueue backendQueue,
    required String localDeviceId,
  })  : _communication = communication,
        _repository = repository,
        _relayStrategy = relayStrategy,
        _codec = codec,
        _authenticator = authenticator,
        _backendQueue = backendQueue,
        _localDeviceId = localDeviceId;

  final CommunicationPort _communication;
  final SosRepositoryContract _repository;
  final RelayStrategy _relayStrategy;
  final SosPayloadCodec _codec;
  final MessageAuthenticator _authenticator;
  final BackendSyncQueue _backendQueue;
  final String _localDeviceId;
  StreamSubscription<ReceivedFrame>? _subscription;

  Future<void> start() async {
    if (_subscription != null) return;
    _subscription = _communication.receivedFrames.listen(_handleFrame);
    try {
      await _communication.start();
    } catch (_) {
      await _subscription?.cancel();
      _subscription = null;
      rethrow;
    }
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    await _communication.stop();
  }

  Future<void> _handleFrame(ReceivedFrame frame) async {
    try {
      final message = _codec.decode(frame.payload);
      final now = DateTime.now().toUtc();
      if (!message.expiresAt.isAfter(now) ||
          message.createdAt.isAfter(now.add(const Duration(minutes: 2))) ||
          message.ttlSeconds == 0) {
        return;
      }
      if (!await _authenticator.verify(message)) {
        debugPrint('[SOS] Dropped an incoming frame with an invalid signature.');
        return;
      }

      // SQLite acceptance atomically claims the messageId and creates its
      // backend outbox row. This is shared across BLE and Nearby and survives
      // process restarts, unlike the legacy in-memory repository cache.
      final acceptance = await _backendQueue.enqueue(message);
      if (acceptance == BackendSyncEnqueueResult.duplicate) {
        debugPrint('[SOS] Ignored a previously received SOS.');
        return;
      }
      debugPrint('[SOS] Stored a validated incoming SOS.');
      if (message.hopCount >= message.hopLimit) {
        return;
      }
      final decision = await _relayStrategy.decide(RelayContext(
        messageId: message.messageId,
        hopCount: message.hopCount,
        hopLimit: message.hopLimit,
        expiresAt: message.expiresAt,
        receivedFromPeerId: frame.peerId,
        connectedPeerIds: _communication.connectedPeerIds.toList(),
      ));
      if (decision.disposition != RelayDisposition.forward) return;

      final remainingTtl = message.expiresAt.difference(now).inSeconds;
      if (remainingTtl <= 0) return;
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
      _repository.addToRelayChain(message.messageId, _localDeviceId);
      for (final peerId in decision.targetPeerIds) {
        if (peerId != frame.peerId) {
          await _communication.sendToPeer(peerId, _codec.encode(forwarded));
        }
      }
    } catch (error) {
      debugPrint('[SOS] Dropped an invalid incoming frame (${error.runtimeType}).');
      // Malformed or invalidly signed frames are dropped. Production telemetry should
      // report categorized failures without logging SOS coordinates or payloads.
    }
  }
}
