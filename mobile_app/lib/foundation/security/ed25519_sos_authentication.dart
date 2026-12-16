import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../contracts/sos_protocol.dart';

abstract interface class Ed25519KeyProvider {
  Future<SimpleKeyPair> loadOrCreateKeyPair();
}

abstract interface class SecureValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class FlutterSecureValueStore implements SecureValueStore {
  FlutterSecureValueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Persists an Ed25519 seed in platform secure storage. The seed is generated
/// once and is never derived from installation or device identity.
class SecureEd25519KeyProvider implements Ed25519KeyProvider {
  SecureEd25519KeyProvider({
    required SecureValueStore store,
    Random? secureRandom,
  })  : _store = store,
        _secureRandom = secureRandom ?? Random.secure();

  static const _seedKey = 'relayx.security.ed25519_seed.v1';
  final SecureValueStore _store;
  final Random _secureRandom;
  Future<SimpleKeyPair>? _keyPairFuture;

  @override
  Future<SimpleKeyPair> loadOrCreateKeyPair() {
    final pending = _keyPairFuture;
    if (pending != null) return pending;
    final loading = _loadOrCreate();
    _keyPairFuture = loading;
    return loading.catchError((Object error, StackTrace stackTrace) {
      if (identical(_keyPairFuture, loading)) _keyPairFuture = null;
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  Future<SimpleKeyPair> _loadOrCreate() async {
    final stored = await _store.read(_seedKey);
    final seed = stored == null
        ? List<int>.generate(32, (_) => _secureRandom.nextInt(256))
        : base64Decode(stored);
    if (seed.length != 32) {
      throw StateError('Stored Ed25519 seed has an invalid length');
    }
    final keyPair = await Ed25519().newKeyPairFromSeed(seed);
    if (stored == null) await _store.write(_seedKey, base64Encode(seed));
    return keyPair;
  }

  Future<String> publicKeyFingerprint() async {
    final publicKey = await (await loadOrCreateKeyPair()).extractPublicKey();
    final digest = await Sha256().hash(publicKey.bytes);
    final fingerprint = digest.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
    return 'SHA-256:$fingerprint';
  }

  /// Self-certifying ID: lowercase SHA-256 hex of the Ed25519 public key.
  Future<String> originId() async {
    final publicKey = await (await loadOrCreateKeyPair()).extractPublicKey();
    final digest = await Sha256().hash(publicKey.bytes);
    return digest.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Future<String> publicKeyBase64() async => base64Encode(
        (await (await loadOrCreateKeyPair()).extractPublicKey()).bytes,
      );
}

class Ed25519SosMessageSigner implements SosMessageSigner {
  Ed25519SosMessageSigner({required Ed25519KeyProvider keyProvider})
      : _keyProvider = keyProvider;

  final Ed25519KeyProvider _keyProvider;

  /// Signs stable origin content. ttlSeconds and hopCount are intentionally
  /// excluded because relays decrease/increment them while preserving origin
  /// authentication. expiresAt and hopLimit remain signed and immutable.
  @override
  Future<SosEnvelope> sign(SosEnvelope message) async {
    final pair = await _keyProvider.loadOrCreateKeyPair();
    final publicKey = await pair.extractPublicKey();
    final digest = await Sha256().hash(publicKey.bytes);
    final derivedOriginId = digest.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    if (message.originId != derivedOriginId) {
      throw StateError('SOS origin ID does not match its signing key');
    }
    final signature = await Ed25519().sign(
      _canonicalOriginBytes(message),
      keyPair: pair,
    );
    return message.withAuthentication({
      'algorithm': 'Ed25519',
      'publicKey': base64Encode(publicKey.bytes),
      'signature': base64Encode(signature.bytes),
    });
  }
}

class Ed25519SosMessageAuthenticator implements MessageAuthenticator {
  const Ed25519SosMessageAuthenticator();

  @override
  Future<bool> verify(SosEnvelope message) async {
    final authentication = message.authentication;
    if (authentication == null ||
        authentication.length != 3 ||
        authentication['algorithm'] != 'Ed25519' ||
        authentication['publicKey'] is! String ||
        authentication['signature'] is! String) {
      return false;
    }
    try {
      final publicKeyBytes =
          base64Decode(authentication['publicKey']! as String);
      if (publicKeyBytes.length != 32) return false;
      final digest = await Sha256().hash(publicKeyBytes);
      final derivedOriginId = digest.bytes
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      if (derivedOriginId != message.originId) return false;
      final publicKey = SimplePublicKey(
        publicKeyBytes,
        type: KeyPairType.ed25519,
      );
      final signatureBytes =
          base64Decode(authentication['signature']! as String);
      if (signatureBytes.length != 64) return false;
      return Ed25519().verify(
        _canonicalOriginBytes(message),
        signature: Signature(signatureBytes, publicKey: publicKey),
      );
    } on FormatException {
      return false;
    }
  }
}

/// Deterministic, ordered JSON representation of signed immutable fields.
List<int> _canonicalOriginBytes(SosEnvelope message) {
  final location = message.payload['location'];
  if (location is! Map<String, Object?>) {
    throw const FormatException('SOS location is required for signing');
  }
  final signedLocation = <String, Object?>{
    'latitude': location['latitude'],
    'longitude': location['longitude'],
    'accuracyMeters': location['accuracyMeters'],
    'altitudeMeters': location['altitudeMeters'],
  };
  return utf8.encode(jsonEncode(<String, Object?>{
    'schemaVersion': '1.1',
    'messageId': message.messageId,
    'originId': message.originId,
    'nonce': message.nonce,
    'createdAt': message.createdAt.toUtc().toIso8601String(),
    'expiresAt': message.expiresAt.toUtc().toIso8601String(),
    'hopLimit': message.hopLimit,
    'status': message.status,
    'location': signedLocation,
  }));
}
