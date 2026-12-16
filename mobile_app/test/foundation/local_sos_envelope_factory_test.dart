import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signallost/foundation/application/local_sos_envelope_factory.dart';
import 'package:signallost/foundation/identity/installation_identity_provider.dart';
import 'package:signallost/foundation/security/ed25519_sos_authentication.dart';
import 'package:signallost/models/sos_message.dart';

class _MemorySecureValues implements SecureValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  test('identity is stable and derived from the persisted public key',
      () async {
    final values = _MemorySecureValues();
    final firstKeys = SecureEd25519KeyProvider(store: values);
    final first = await Ed25519DeviceIdentityProvider(firstKeys).getDeviceId();
    final recreated = await Ed25519DeviceIdentityProvider(
      SecureEd25519KeyProvider(store: values),
    ).getDeviceId();

    final publicKey =
        await (await firstKeys.loadOrCreateKeyPair()).extractPublicKey();
    final expected = (await Sha256().hash(publicKey.bytes))
        .bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    expect(first, expected);
    expect(recreated, first);
    expect(first, matches(RegExp(r'^[0-9a-f]{64}$')));
  });

  test('maps local SOS to v1 without using legacy device identity', () async {
    final keyProvider = SecureEd25519KeyProvider(
      store: _MemorySecureValues()
        ..values['relayx.security.ed25519_seed.v1'] =
            base64Encode(List<int>.generate(32, (i) => i)),
    );
    final message = SosMessage(
      messageId: 'SOS-A1B2C3D4',
      latitude: 12.9716,
      longitude: 77.5946,
      altitude: 920.5,
      accuracy: 6.25,
      timestamp: DateTime.parse('2026-05-06T07:08:09+05:30'),
      relayCount: 0,
      isActive: true,
      deviceId: 'PHONE_BRAND_MODEL',
    );
    final factory = LocalSosEnvelopeFactory(
      identityProvider: Ed25519DeviceIdentityProvider(keyProvider),
      policy: const SosV1MessagePolicy(
        expiresAfter: Duration(minutes: 7),
        ttlSeconds: 420,
        hopLimit: 11,
      ),
    );

    final confirmed = await factory.createConfirmed(message);
    final envelope = confirmed.envelope;
    final location = envelope.payload['location']! as Map<String, Object?>;

    expect(envelope.messageId, message.messageId);
    expect(confirmed.legacyMessage, same(message));
    expect(envelope.originId, isNot(message.deviceId));
    expect(envelope.originId, await keyProvider.originId());
    expect(envelope.createdAt, message.timestamp.toUtc());
    expect(envelope.expiresAt, DateTime.utc(2026, 5, 6, 1, 45, 9));
    expect(envelope.ttlSeconds, 420);
    expect(envelope.hopCount, 0);
    expect(envelope.hopLimit, 11);
    expect(envelope.status, 'active');
    expect(location, {
      'latitude': message.latitude,
      'longitude': message.longitude,
      'accuracyMeters': message.accuracy,
      'altitudeMeters': message.altitude,
    });
  });
}
