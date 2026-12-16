import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:signallost/foundation/application/inbound_coordinator.dart';
import 'package:signallost/foundation/application/local_sos_envelope_factory.dart';
import 'package:signallost/foundation/application/local_sos_publisher.dart';
import 'package:signallost/foundation/application/multi_transport_communication_port.dart';
import 'package:signallost/foundation/contracts/communication_port.dart';
import 'package:signallost/foundation/contracts/relay_strategy.dart';
import 'package:signallost/foundation/contracts/sos_protocol.dart';
import 'package:signallost/foundation/persistence/sqlite_sos_storage.dart';
import 'package:signallost/foundation/security/ed25519_sos_authentication.dart';
import 'package:signallost/foundation/testing/mock_communication_port.dart';
import 'package:signallost/models/sos_message.dart';
import 'package:signallost/sos/sos_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _seed = <int>[
  31,
  30,
  29,
  28,
  27,
  26,
  25,
  24,
  23,
  22,
  21,
  20,
  19,
  18,
  17,
  16,
  15,
  14,
  13,
  12,
  11,
  10,
  9,
  8,
  7,
  6,
  5,
  4,
  3,
  2,
  1,
  0,
];
const _originId =
    '141ddf2e77d4f690748cf74ecd390d44687d477b31b8931fa37abd02c35dbaba';

class _MemoryValues implements SecureValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _ForwardToRelayTarget implements RelayStrategy {
  int calls = 0;
  final Completer<void> firstDecision = Completer<void>();

  @override
  Future<RelayDecision> decide(RelayContext context) async {
    calls++;
    if (!firstDecision.isCompleted) firstDecision.complete();
    return const RelayDecision(
      disposition: RelayDisposition.forward,
      targetPeerIds: ['relay-target'],
    );
  }
}

void main() {
  late Directory directory;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('relayx_pipeline_test_');
  });
  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('local confirmation signs, persists and broadcasts identical v1 bytes',
      () async {
    final store = await _openStore(paths.join(directory.path, 'local.db'));
    final ble = MockCommunicationPort();
    final nearby = MockCommunicationPort();
    final communication = MultiTransportCommunicationPort([ble, nearby]);
    await communication.start();
    final publisher = LocalSosPublisher(
      signer: Ed25519SosMessageSigner(
        keyProvider: _keyProvider(),
      ),
      queue: store,
      communication: communication,
    );
    final confirmed = _confirmedMessage();

    final signed = await publisher.publish(confirmed);

    expect(signed.messageId, confirmed.envelope.messageId);
    expect(await store.messages.hasSeenMessage(signed.messageId), isTrue);
    final outbox = await store.outbox.getPending();
    expect(outbox, hasLength(1));
    expect(outbox.single.message.toJson(), signed.toJson());
    expect(ble.sentFrames, hasLength(1));
    expect(nearby.sentFrames, hasLength(1));
    expect(ble.sentFrames.single.payload, nearby.sentFrames.single.payload);
    final wire =
        const JsonSosPayloadCodec().decode(ble.sentFrames.single.payload);
    expect(wire.toJson(), signed.toJson());
    expect(await (await _authenticator()).verify(wire), isTrue);

    await communication.dispose();
    await ble.dispose();
    await nearby.dispose();
    await store.close();
  });

  test('same signed frame from BLE and Nearby is persisted and relayed once',
      () async {
    final path = paths.join(directory.path, 'pipeline.db');
    final store = await _openStore(path);
    final ble = MockCommunicationPort();
    final nearby = MockCommunicationPort()..addConnectedPeer('relay-target');
    final communication = MultiTransportCommunicationPort([ble, nearby]);
    final strategy = _ForwardToRelayTarget();
    final coordinator = _coordinator(
      communication: communication,
      store: store,
      strategy: strategy,
      authenticator: await _authenticator(),
    );
    await coordinator.start();
    final signed = await Ed25519SosMessageSigner(keyProvider: _keyProvider())
        .sign(_message());
    final frame = Uint8List.fromList(signed.encode());

    ble.injectIncoming('origin-peer', frame);
    nearby.injectIncoming('origin-peer', frame);
    await strategy.firstDecision.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(strategy.calls, 1);
    expect(await store.messages.hasSeenMessage(signed.messageId), isTrue);
    expect(await store.outbox.getPending(), hasLength(1));
    expect(nearby.sentFrames, hasLength(1));
    final forwarded =
        const JsonSosPayloadCodec().decode(nearby.sentFrames.single.payload);
    expect(forwarded.messageId, signed.messageId);
    expect(forwarded.originId, signed.originId);
    expect(forwarded.createdAt, signed.createdAt);
    expect(forwarded.expiresAt, signed.expiresAt);
    expect(forwarded.hopCount, signed.hopCount + 1);
    expect(await (await _authenticator()).verify(forwarded), isTrue);

    await coordinator.stop();
    await communication.dispose();
    await ble.dispose();
    await nearby.dispose();
    await store.close();

    final reopened = await _openStore(path);
    expect(await reopened.messages.hasSeenMessage(signed.messageId), isTrue);
    expect((await reopened.outbox.getPending()).single.message.toJson(),
        signed.toJson());
    await reopened.close();
  });

  test('coordinator owns one receive subscription across repeated start calls',
      () async {
    final store = await _openStore(paths.join(directory.path, 'owner.db'));
    final port = MockCommunicationPort();
    final coordinator = _coordinator(
      communication: port,
      store: store,
      strategy: _ForwardToRelayTarget(),
      authenticator: await _authenticator(),
    );

    await coordinator.start();
    await coordinator.start();

    expect(port.activeReceiveSubscriptions, 1);
    await coordinator.stop();
    expect(port.activeReceiveSubscriptions, 0);
    await port.dispose();
    await store.close();
  });

  test('legacy SosMessage frames are rejected without relay or sync', () async {
    final store = await _openStore(paths.join(directory.path, 'legacy.db'));
    final port = MockCommunicationPort();
    final strategy = _ForwardToRelayTarget();
    final coordinator = _coordinator(
      communication: port,
      store: store,
      strategy: strategy,
      authenticator: await _authenticator(),
    );
    await coordinator.start();
    final legacyFrame = Uint8List.fromList(utf8.encode(jsonEncode({
      'messageId': 'SOS-legacy-incoming',
      'latitude': 12.5,
      'longitude': 77.5,
      'altitude': 900.0,
      'accuracy': 3.0,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'relayCount': 0,
      'isActive': true,
      'deviceId': 'LEGACY_BRAND_MODEL',
    })));

    port.injectIncoming('legacy-peer', legacyFrame);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(await store.messages.hasSeenMessage('SOS-legacy-incoming'), isFalse);
    expect(await store.outbox.getPending(), isEmpty);
    expect(strategy.calls, 0);
    await coordinator.stop();
    await port.dispose();
    await store.close();
  });

  test('self-authenticating messages are accepted without enrollment',
      () async {
    final store = await _openStore(paths.join(directory.path, 'untrusted.db'));
    final port = MockCommunicationPort();
    final communication = MultiTransportCommunicationPort([port]);
    final strategy = _ForwardToRelayTarget();
    final coordinator = _coordinator(
      communication: communication,
      store: store,
      strategy: strategy,
      authenticator: const Ed25519SosMessageAuthenticator(),
    );
    await coordinator.start();
    final signed = await Ed25519SosMessageSigner(keyProvider: _keyProvider())
        .sign(_message());
    port.injectIncoming('origin-peer', Uint8List.fromList(signed.encode()));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(await store.messages.hasSeenMessage(signed.messageId), isTrue);
    expect(await store.outbox.getPending(), hasLength(1));
    expect(strategy.calls, 1);

    await coordinator.stop();
    await communication.dispose();
    await port.dispose();
    await store.close();
  });

  test('tampered signed messages are rejected before persistence or relay',
      () async {
    final store = await _openStore(paths.join(directory.path, 'tampered.db'));
    final port = MockCommunicationPort();
    final strategy = _ForwardToRelayTarget();
    final coordinator = _coordinator(
      communication: port,
      store: store,
      strategy: strategy,
      authenticator: await _authenticator(),
    );
    await coordinator.start();
    final signed = await Ed25519SosMessageSigner(keyProvider: _keyProvider())
        .sign(_message(messageId: 'SOS-tampered'));
    final tampered = signed.toJson();
    tampered['status'] = 'cancelled';
    port.injectIncoming(
      'origin-peer',
      Uint8List.fromList(utf8.encode(jsonEncode(tampered))),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(await store.messages.hasSeenMessage(signed.messageId), isFalse);
    expect(await store.outbox.getPending(), isEmpty);
    expect(strategy.calls, 0);
    await coordinator.stop();
    await port.dispose();
    await store.close();
  });
}

Future<SqliteSosStorage> _openStore(String path) => SqliteSosStorage.open(
      databasePath: path,
      databaseFactory: databaseFactoryFfi,
    );

Ed25519KeyProvider _keyProvider() => SecureEd25519KeyProvider(
      store: _MemoryValues()
        ..values['relayx.security.ed25519_seed.v1'] = base64Encode(_seed),
    );

Future<Ed25519SosMessageAuthenticator> _authenticator() async {
  return const Ed25519SosMessageAuthenticator();
}

InboundCoordinator _coordinator({
  required CommunicationPort communication,
  required SqliteSosStorage store,
  required RelayStrategy strategy,
  required MessageAuthenticator authenticator,
}) =>
    InboundCoordinator(
      communication: communication,
      repository: SosRepository(),
      relayStrategy: strategy,
      codec: const JsonSosPayloadCodec(),
      authenticator: authenticator,
      backendQueue: store,
      localDeviceId: 'local-installation-id',
    );

ConfirmedSosMessage _confirmedMessage() {
  final envelope = _message(messageId: 'SOS-local-confirmed');
  return ConfirmedSosMessage(
    legacyMessage: SosMessage(
      messageId: envelope.messageId,
      latitude: 12.5,
      longitude: 77.5,
      altitude: 900,
      accuracy: 3,
      timestamp: envelope.createdAt,
      relayCount: 0,
      isActive: true,
    ),
    envelope: envelope,
  );
}

SosEnvelope _message({String messageId = 'SOS-inbound-test'}) {
  final createdAt = DateTime.now().toUtc();
  return SosEnvelope(
    messageId: messageId,
    originId: _originId,
    createdAt: createdAt,
    expiresAt: createdAt.add(const Duration(minutes: 5)),
    ttlSeconds: 300,
    hopCount: 1,
    hopLimit: 8,
    payload: const {
      'location': {
        'latitude': 12.5,
        'longitude': 77.5,
        'accuracyMeters': 3.0,
        'altitudeMeters': 900.0,
      },
    },
  );
}
