import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:nearby_connections/nearby_connections.dart';
import '../models/sos_message.dart';
import 'raw_transport_frame.dart';

/// Manages Google Nearby Connections for peer discovery and payload exchange.
/// The filename/class name is retained for compatibility with existing callers;
/// this implementation is not a native Wi-Fi Direct API.
class WifiDirectManager {
  static final WifiDirectManager _instance = WifiDirectManager._internal();

  factory WifiDirectManager() {
    return _instance;
  }

  WifiDirectManager._internal();

  final Nearby _nearby = Nearby();
  final StreamController<SosMessage> _incomingMessagesController =
      StreamController<SosMessage>.broadcast();
  final StreamController<RawTransportFrame> _receivedFramesController =
      StreamController<RawTransportFrame>.broadcast();

  final List<String> _connectedDeviceIds = [];
  final Set<String> _pendingConnectionIds = {};
  bool _isAdvertising = false;
  bool _isDiscovering = false;

  /// Stream of incoming SOS messages from other devices
  Stream<SosMessage> get incomingMessages => _incomingMessagesController.stream;
  Stream<RawTransportFrame> get receivedFrames =>
      _receivedFramesController.stream;

  /// List of currently connected nearby devices
  List<String> get connectedDeviceIds => _connectedDeviceIds;

  /// Start advertising this device as an endpoint for nearby devices to discover
  Future<bool> startAdvertising({
    required String deviceName,
    String serviceId = 'com.signallost.sos',
  }) async {
    if (_isAdvertising) return true;

    try {
      // Use Strategy constant from nearby_connections
      await _nearby.startAdvertising(
        deviceName,
        Strategy.P2P_CLUSTER,
        onConnectionInitiated: _handleConnectionInitiated,
        onConnectionResult: _handleConnectionResult,
        onDisconnected: _handleDisconnected,
        serviceId: serviceId,
      );
      _isAdvertising = true;
      debugPrint('[Nearby] Advertising started.');
      return true;
    } catch (error) {
      debugPrint('[Nearby] Advertising failed: $error');
      return false;
    }
  }

  /// Start discovering nearby endpoints
  Future<bool> startDiscovery({
    String serviceId = 'com.signallost.sos',
  }) async {
    if (_isDiscovering) return true;

    try {
      await _nearby.startDiscovery(
        'RELAYX_Device',
        Strategy.P2P_CLUSTER,
        onEndpointFound: _handleEndpointFound,
        onEndpointLost: (endpointId) => _handleEndpointLost(endpointId ?? ''),
        serviceId: serviceId,
      );
      _isDiscovering = true;
      debugPrint('[Nearby] Discovery started.');
      return true;
    } catch (error) {
      debugPrint('[Nearby] Discovery failed: $error');
      return false;
    }
  }

  /// Request connection to a discovered endpoint
  Future<bool> requestConnection(String endpointId) async {
    if (_connectedDeviceIds.contains(endpointId) ||
        !_pendingConnectionIds.add(endpointId)) {
      return true;
    }
    try {
      debugPrint('[Nearby] Requesting connection to $endpointId.');
      await _nearby.requestConnection(
        deviceName,
        endpointId,
        onConnectionInitiated: _handleConnectionInitiated,
        onConnectionResult: _handleConnectionResult,
        onDisconnected: _handleDisconnected,
      );
      return true;
    } catch (error) {
      _pendingConnectionIds.remove(endpointId);
      debugPrint('[Nearby] Connection request to $endpointId failed: $error');
      return false;
    }
  }

  /// Broadcast a SOS message to all connected devices
  Future<bool> broadcastMessage(SosMessage message) async {
    try {
      return broadcastPayload(
          Uint8List.fromList(utf8.encode(jsonEncode(message.toJson()))));
    } catch (e) {
      return false;
    }
  }

  /// Sends an opaque transport frame without interpreting its protocol.
  Future<bool> sendPayloadToPeer(String endpointId, Uint8List payload) async {
    try {
      await _nearby.sendBytesPayload(endpointId, payload);
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Sends an opaque transport frame to every currently connected endpoint.
  Future<bool> broadcastPayload(Uint8List payload) async {
    var sent = false;
    for (final endpointId in List<String>.from(_connectedDeviceIds)) {
      sent = await sendPayloadToPeer(endpointId, payload) || sent;
    }
    return sent;
  }

  // Get device name for requests
  String get deviceName => 'SignalLost_Device';

  /// Handlers for Nearby Connections API callbacks

  void _handleConnectionInitiated(
      String endpointId, ConnectionInfo connectionInfo) {
    // Auto-accept connections for mesh relay
    debugPrint('[Nearby] Connection initiated by $endpointId.');
    unawaited(_acceptConnection(endpointId));
  }

  void _handleConnectionResult(String endpointId, Status status) {
    debugPrint('[Nearby] Connection result for $endpointId: $status.');
    _pendingConnectionIds.remove(endpointId);
    if (status == Status.CONNECTED) {
      if (!_connectedDeviceIds.contains(endpointId)) {
        _connectedDeviceIds.add(endpointId);
      }
    } else {
      _connectedDeviceIds.remove(endpointId);
    }
  }

  void _handleDisconnected(String endpointId) {
    debugPrint('[Nearby] Peer disconnected: $endpointId.');
    _pendingConnectionIds.remove(endpointId);
    _connectedDeviceIds.remove(endpointId);
  }

  void _handleEndpointFound(
      String endpointId, String endpointName, String serviceId) {
    // Automatically request connection to discovered endpoints
    debugPrint('[Nearby] Found peer $endpointName ($endpointId).');
    unawaited(requestConnection(endpointId));
  }

  void _handleEndpointLost(String endpointId) {
    debugPrint('[Nearby] Peer lost: $endpointId.');
    _connectedDeviceIds.remove(endpointId);
    _pendingConnectionIds.remove(endpointId);
  }

  Future<void> _acceptConnection(String endpointId) async {
    try {
      await _nearby.acceptConnection(
        endpointId,
        onPayLoadRecieved: _handlePayloadReceived,
      );
    } catch (error) {
      debugPrint('[Nearby] Accepting $endpointId failed: $error');
    }
  }

  void _handlePayloadReceived(String endpointId, Payload payload) {
    try {
      if (payload.type == PayloadType.BYTES) {
        final bytes = Uint8List.fromList(payload.bytes!);
        debugPrint(
            '[Nearby] Received ${bytes.length} bytes from $endpointId.');
        _receivedFramesController
            .add(RawTransportFrame(peerId: endpointId, payload: bytes));
        final jsonString = utf8.decode(bytes);
        final json = jsonDecode(jsonString) as Map<String, dynamic>;
        final message = SosMessage.fromJson(json);
        _incomingMessagesController.add(message);
      }
    } catch (_) {}
  }

  /// Stop advertising and discovery
  Future<void> stopAdvertising() async {
    try {
      await _nearby.stopAdvertising();
      _isAdvertising = false;
    } catch (_) {}
  }

  Future<void> stopDiscovery() async {
    try {
      await _nearby.stopDiscovery();
      _isDiscovering = false;
    } catch (_) {}
  }

  /// Disconnect from all devices and cleanup
  Future<void> disconnect() async {
    try {
      for (final deviceId in _connectedDeviceIds.toList()) {
        await _nearby.disconnectFromEndpoint(deviceId);
      }
      _connectedDeviceIds.clear();
      _pendingConnectionIds.clear();
      await stopAdvertising();
      await stopDiscovery();
    } catch (_) {}
  }

  /// Cleanup resources
  Future<void> dispose() async {
    await disconnect();
    await _incomingMessagesController.close();
    await _receivedFramesController.close();
  }
}
