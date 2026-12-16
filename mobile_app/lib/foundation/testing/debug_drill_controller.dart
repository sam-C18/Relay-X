import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../application/inbound_coordinator.dart';
import '../application/local_sos_envelope_factory.dart';
import '../application/local_sos_publisher.dart';
import '../contracts/relay_strategy.dart';
import '../contracts/sos_protocol.dart';
import '../security/ed25519_sos_authentication.dart';
import '../../models/sos_message.dart';
import '../../sos/sos_repository.dart';
import 'mock_backend_sync_outbox.dart';
import 'mock_communication_port.dart';

class DebugDrillController {
  DebugDrillController._({
    required this.localOriginId,
    required this.outbox,
    required MockCommunicationPort communication,
    required InboundCoordinator coordinator,
    required Ed25519SosMessageSigner signer,
    required Map<String, Object?> fixture,
  })  : _communication = communication,
        _coordinator = coordinator,
        _signer = signer,
        _fixture = fixture;

  final String localOriginId;
  final MockBackendSyncOutbox outbox;
  final MockCommunicationPort _communication;
  final InboundCoordinator _coordinator;
  final Ed25519SosMessageSigner _signer;
  final Map<String, Object?> _fixture;

  static Future<DebugDrillController> create() async {
    if (!kDebugMode) {
      throw StateError('Drill mode is available only in debug builds');
    }

    final fixtureJson = Map<String, Object?>.from(jsonDecode(
      await rootBundle.loadString('assets/fixtures/sos-message-v1-active.json'),
    ) as Map);
    final keyPair = await Ed25519().newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final localOriginId = (await Sha256().hash(publicKey.bytes))
        .bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final communication = MockCommunicationPort();
    final outbox = MockBackendSyncOutbox();
    final coordinator = InboundCoordinator(
      communication: communication,
      repository: SosRepository(),
      relayStrategy: const _DeferredDrillRelayStrategy(),
      codec: const JsonSosPayloadCodec(),
      authenticator: const Ed25519SosMessageAuthenticator(),
      backendQueue: outbox,
      localDeviceId: localOriginId,
    );
    await coordinator.start();

    return DebugDrillController._(
      localOriginId: localOriginId,
      outbox: outbox,
      communication: communication,
      coordinator: coordinator,
      signer: Ed25519SosMessageSigner(
        keyProvider: _DrillKeyProvider(keyPair),
      ),
      fixture: fixtureJson,
    );
  }

  Future<String> simulateIncoming() async {
    final message = _fixtureMessage(
      messageId: '${_fixture['messageId']}-incoming',
      originId: localOriginId,
    );
    final signed = await _signer.sign(message);
    _communication.injectIncoming(
      'drill-peer',
      const JsonSosPayloadCodec().encode(signed),
    );
    await _waitUntilAccepted(signed.messageId);
    return signed.messageId;
  }

  Future<String> simulateOutbound() async {
    final message = _fixtureMessage(
      messageId: '${_fixture['messageId']}-outbound',
      originId: localOriginId,
    );
    final confirmed = ConfirmedSosMessage(
      legacyMessage: SosMessage(
        messageId: message.messageId,
        latitude: 0,
        longitude: 0,
        altitude: 0,
        accuracy: 0,
        timestamp: message.createdAt,
        relayCount: 0,
        isActive: true,
      ),
      envelope: message,
    );
    await LocalSosPublisher(
      signer: _signer,
      queue: outbox,
      communication: _communication,
    ).publish(confirmed);
    return message.messageId;
  }

  SosEnvelope _fixtureMessage({
    required String messageId,
    required String originId,
  }) {
    final now = DateTime.now().toUtc();
    final json = Map<String, Object?>.from(_fixture)
      ..['messageId'] = messageId
      ..['originId'] = originId
      ..['nonce'] = const Uuid().v4()
      ..['createdAt'] = now.toIso8601String()
      ..['expiresAt'] = now.add(const Duration(minutes: 10)).toIso8601String();
    final location = Map<String, Object?>.from(json['location']! as Map)
      ..['latitude'] = 0.0
      ..['longitude'] = 0.0
      ..['accuracyMeters'] = 0.0
      ..['altitudeMeters'] = 0.0;
    json['location'] = location;
    return SosEnvelope.fromJson(json);
  }

  Future<void> _waitUntilAccepted(String messageId) async {
    await outbox.waitForMessageId(messageId);
  }

  Future<void> dispose() async {
    await _coordinator.stop();
    await _communication.dispose();
  }
}

class _DrillKeyProvider implements Ed25519KeyProvider {
  const _DrillKeyProvider(this.keyPair);

  final SimpleKeyPair keyPair;

  @override
  Future<SimpleKeyPair> loadOrCreateKeyPair() async => keyPair;
}

class _DeferredDrillRelayStrategy implements RelayStrategy {
  const _DeferredDrillRelayStrategy();

  @override
  Future<RelayDecision> decide(RelayContext context) async =>
      const RelayDecision(disposition: RelayDisposition.defer);
}
