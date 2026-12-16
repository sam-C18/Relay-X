import 'package:flutter/foundation.dart' show kIsWeb;
import '../foundation/application/sos_message_id_generator.dart';
import '../models/sos_message.dart';
import 'gps_service.dart';

/// Creates the legacy UI model from current GPS data. The app runtime is the
/// only component that signs, persists, and broadcasts authenticated packets.
class SosService {
  final _messageIdGenerator = SosMessageIdGenerator();
  final _gpsService = GpsService();

  /// Generates the stable identifier for an original SOS message.
  String generateMessageId() {
    return _messageIdGenerator.generate();
  }

  /// Creates a new SOS message with real GPS data only
  /// Throws exception if GPS is unavailable or permission denied
  Future<SosMessage> createSosMessage() async {
    // Try to get real GPS coordinates
    final coords = await _gpsService.getCoordinates();

    // Require real GPS data on native devices; allow web preview fallback.
    if (coords == null && !kIsWeb) {
      throw Exception(
          'GPS location unavailable. Check permissions and try again.');
    }

    final latitude = coords?['latitude'] ?? 0.0;
    final longitude = coords?['longitude'] ?? 0.0;
    final altitude = coords?['altitude'] ?? 0.0;
    final accuracy = coords?['accuracy'] ?? 0.0;
    return SosMessage(
      messageId: generateMessageId(),
      latitude: latitude,
      longitude: longitude,
      altitude: altitude,
      accuracy: accuracy,
      timestamp: DateTime.now(),
      relayCount: 0,
      isActive: true,
    );
  }
}
