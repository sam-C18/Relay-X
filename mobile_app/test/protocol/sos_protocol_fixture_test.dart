import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:signallost/foundation/contracts/sos_protocol.dart';

void main() {
  test('shared v1 fixture decodes and preserves protocol identity and metadata', () {
    final fixture = jsonDecode(
      File('../contracts/fixtures/sos-message-v1-active.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final message = SosEnvelope.fromJson(Map<String, Object?>.from(fixture));
    final roundTrip = jsonDecode(utf8.decode(const JsonSosPayloadCodec().encode(message)))
        as Map<String, dynamic>;

    expect(message.messageId, 'relayx-test-0001');
    expect(message.originId, fixture['originId']);
    expect(message.ttlSeconds, 600);
    expect(message.hopCount, 0);
    expect(message.hopLimit, 8);
    expect(
      DateTime.parse(roundTrip['createdAt'] as String),
      DateTime.parse(fixture['createdAt'] as String),
    );
    expect(
      DateTime.parse(roundTrip['expiresAt'] as String),
      DateTime.parse(fixture['expiresAt'] as String),
    );
    expect(roundTrip['location'], fixture['location']);
  });
}
