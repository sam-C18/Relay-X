import 'dart:convert';
import 'dart:typed_data';

class SosEnvelope {
  const SosEnvelope({
    required this.messageId,
    required this.originId,
    String? nonce,
    required this.createdAt,
    required this.expiresAt,
    required this.ttlSeconds,
    required this.hopCount,
    required this.hopLimit,
    required this.payload,
    this.status = 'active',
    this.authentication,
  }) : nonce = nonce ?? messageId;

  final String messageId;
  final String originId;
  final String nonce;
  final DateTime createdAt;
  final DateTime expiresAt;
  final int ttlSeconds;
  final int hopCount;
  final int hopLimit;
  final Map<String, Object?> payload;
  final String status;
  final Map<String, Object?>? authentication;

  Map<String, Object?> toJson() => {
        ...payload,
        'schemaVersion': '1.1',
        'messageId': messageId,
        'originId': originId,
        'nonce': nonce,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'expiresAt': expiresAt.toUtc().toIso8601String(),
        'ttlSeconds': ttlSeconds,
        'hopCount': hopCount,
        'hopLimit': hopLimit,
        'status': status,
        if (authentication != null) 'authentication': authentication,
      };

  factory SosEnvelope.fromJson(Map<String, Object?> json) {
    if (json['schemaVersion'] != '1.1') {
      throw const FormatException('Unsupported SOS schema version');
    }
    const allowedKeys = {
      'schemaVersion',
      'messageId',
      'originId',
      'nonce',
      'createdAt',
      'expiresAt',
      'ttlSeconds',
      'hopCount',
      'hopLimit',
      'status',
      'location',
      'authentication',
    };
    if (json.keys.any((key) => !allowedKeys.contains(key))) {
      throw const FormatException('SOS envelope contains an unknown field');
    }
    final messageId = json['messageId'];
    final originId = json['originId'];
    final nonce = json['nonce'];
    final createdAt = json['createdAt'];
    final expiresAt = json['expiresAt'];
    final ttlSeconds = json['ttlSeconds'];
    final hopCount = json['hopCount'];
    final hopLimit = json['hopLimit'];
    final status = json['status'];
    if (messageId is! String ||
        messageId.isEmpty ||
        originId is! String ||
        originId.isEmpty ||
        nonce is! String ||
        nonce.isEmpty ||
        nonce.length > 128 ||
        createdAt is! String ||
        expiresAt is! String ||
        ttlSeconds is! int ||
        ttlSeconds < 0 ||
        hopCount is! int ||
        hopCount < 0 ||
        hopLimit is! int ||
        hopLimit < 0 ||
        hopCount > hopLimit ||
        (status != 'active' && status != 'cancelled')) {
      throw const FormatException('Invalid SOS envelope fields');
    }
    final location = json['location'];
    if (location is! Map<String, dynamic> ||
        location['latitude'] is! num ||
        location['longitude'] is! num ||
        location['accuracyMeters'] is! num ||
        (location['altitudeMeters'] != null &&
            location['altitudeMeters'] is! num)) {
      throw const FormatException('Invalid SOS location fields');
    }
    final latitude = (location['latitude'] as num).toDouble();
    final longitude = (location['longitude'] as num).toDouble();
    final accuracy = (location['accuracyMeters'] as num).toDouble();
    if (latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180 ||
        accuracy < 0) {
      throw const FormatException('SOS location is outside valid bounds');
    }
    final parsedCreatedAt = DateTime.parse(createdAt).toUtc();
    final parsedExpiresAt = DateTime.parse(expiresAt).toUtc();
    if (!parsedExpiresAt.isAfter(parsedCreatedAt)) {
      throw const FormatException('SOS expiry must follow creation time');
    }
    final authentication = json['authentication'];
    if (authentication != null && authentication is! Map<String, dynamic>) {
      throw const FormatException('Invalid authentication fields');
    }
    return SosEnvelope(
      messageId: messageId,
      originId: originId,
      nonce: nonce,
      createdAt: parsedCreatedAt,
      expiresAt: parsedExpiresAt,
      ttlSeconds: ttlSeconds,
      hopCount: hopCount,
      hopLimit: hopLimit,
      payload: {'location': Map<String, Object?>.from(location)},
      status: status as String,
      authentication: authentication == null
          ? null
          : Map<String, Object?>.from(authentication as Map<String, dynamic>),
    );
  }

  Uint8List encode() => Uint8List.fromList(utf8.encode(jsonEncode(toJson())));

  SosEnvelope withAuthentication(Map<String, Object?> value) => SosEnvelope(
        messageId: messageId,
        originId: originId,
        nonce: nonce,
        createdAt: createdAt,
        expiresAt: expiresAt,
        ttlSeconds: ttlSeconds,
        hopCount: hopCount,
        hopLimit: hopLimit,
        payload: payload,
        status: status,
        authentication: value,
      );
}

abstract interface class SosPayloadCodec {
  SosEnvelope decode(Uint8List payload);
  Uint8List encode(SosEnvelope message);
}

class JsonSosPayloadCodec implements SosPayloadCodec {
  const JsonSosPayloadCodec();

  @override
  SosEnvelope decode(Uint8List payload) {
    final decoded = jsonDecode(utf8.decode(payload));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('SOS payload must be a JSON object');
    }
    return SosEnvelope.fromJson(Map<String, Object?>.from(decoded));
  }

  @override
  Uint8List encode(SosEnvelope message) => message.encode();
}

abstract interface class MessageAuthenticator {
  Future<bool> verify(SosEnvelope message);
}

abstract interface class SosMessageSigner {
  Future<SosEnvelope> sign(SosEnvelope message);
}

enum BackendSyncEnqueueResult { queued, duplicate }

abstract interface class DeviceIdentityProvider {
  Future<String> getDeviceId();
}

abstract interface class BackendSyncQueue {
  /// Atomically accepts a previously unseen message and creates its sync row.
  Future<BackendSyncEnqueueResult> enqueue(SosEnvelope message);
}
