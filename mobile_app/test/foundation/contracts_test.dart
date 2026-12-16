import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signallost/foundation/contracts/communication_port.dart';
import 'package:signallost/foundation/contracts/network_status_monitor.dart';
import 'package:signallost/foundation/contracts/sos_protocol.dart';
import 'package:signallost/sos/sos_repository.dart';
import 'package:signallost/foundation/testing/mock_communication_port.dart';

void main() {
  group('MockCommunicationPort', () {
    test('captures peer sends and broadcasts', () async {
      final port = MockCommunicationPort();
      await port.start();
      final bytes = Uint8List.fromList([1, 2, 3]);

      await port.sendToPeer('peer-a', bytes);
      await port.broadcast(bytes);

      expect(port.state, TransportState.ready);
      expect(port.sentFrames, hasLength(2));
      expect(port.sentFrames.first.peerId, 'peer-a');
      expect(port.sentFrames.last.peerId, isNull);
      await port.dispose();
    });

    test('emits injected incoming frames', () async {
      final port = MockCommunicationPort();
      await port.start();
      final received = expectLater(
        port.receivedFrames,
        emits(isA<ReceivedFrame>()
            .having((frame) => frame.peerId, 'peerId', 'peer-b')),
      );
      port.injectIncoming('peer-b', Uint8List.fromList([7]));
      await received;
      await port.dispose();
    });
  });

  test('mock network status is injectable and observable', () async {
    final monitor = MockNetworkStatusMonitor();
    final next = expectLater(
      monitor.changes,
      emits(isA<NetworkStatus>().having(
        (status) => status.reachability,
        'reachability',
        Reachability.localOnly,
      )),
    );
    monitor.setStatus(const NetworkStatus(
      reachability: Reachability.localOnly,
      availableTransports: {'nearby'},
    ));
    await next;
    expect((await monitor.refresh()).availableTransports, contains('nearby'));
    await monitor.dispose();
  });

  test('existing SOS repository contract preserves duplicate behavior', () {
    final repository = SosRepository();
    repository.clearAll();

    expect(repository.isDuplicate('test-message'), isFalse);
    repository.cacheMessage('test-message', 'origin');
    expect(repository.isDuplicate('test-message'), isTrue);
  });

  test('versioned SOS codec round-trips message identity and hop metadata', () {
    const codec = JsonSosPayloadCodec();
    final message = SosEnvelope(
      messageId: 'sos-unique-1',
      originId: 'opaque-origin',
      createdAt: DateTime.utc(2026, 1, 1),
      expiresAt: DateTime.utc(2026, 1, 1, 0, 5),
      ttlSeconds: 300,
      hopCount: 1,
      hopLimit: 8,
      payload: const {
        'location': {'latitude': 12.9, 'longitude': 77.6, 'accuracyMeters': 10},
      },
    );

    final decoded = codec.decode(codec.encode(message));
    expect(decoded.messageId, message.messageId);
    expect(decoded.hopCount, 1);
    expect(decoded.hopLimit, 8);
    expect(decoded.payload['location'], isNotNull);
  });

  test('versioned SOS codec rejects hop counts beyond their limit', () {
    expect(
      () => SosEnvelope.fromJson({
        'schemaVersion': '1.1',
        'messageId': 'sos-invalid',
        'originId': 'origin',
        'nonce': 'nonce-invalid',
        'createdAt': '2026-01-01T00:00:00Z',
        'expiresAt': '2026-01-01T00:05:00Z',
        'ttlSeconds': 300,
        'hopCount': 3,
        'hopLimit': 2,
        'status': 'active',
        'location': {
          'latitude': 12.9,
          'longitude': 77.6,
          'accuracyMeters': 10,
        },
      }),
      throwsFormatException,
    );
  });
}
