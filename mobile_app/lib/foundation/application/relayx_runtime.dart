import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../adapters/ble_communication_adapter.dart';
import '../adapters/nearby_communication_adapter.dart';
import '../contracts/relay_strategy.dart';
import '../contracts/sos_protocol.dart';
import '../contracts/connectivity_status_monitor.dart';
import '../identity/installation_identity_provider.dart';
import '../persistence/sqlite_sos_storage.dart';
import '../security/ed25519_sos_authentication.dart';
import '../../network/ble_manager.dart';
import '../../network/wifi_direct_manager.dart';
import '../../sos/sos_repository.dart';
import 'inbound_coordinator.dart';
import 'local_sos_envelope_factory.dart';
import 'local_sos_publisher.dart';
import 'backend_sync_worker.dart';
import 'multi_transport_communication_port.dart';
import 'pending_peer_relay_worker.dart';

/// Forwards an accepted SOS to all connected peers except the sender.
class ConnectedPeersRelayStrategy implements RelayStrategy {
  const ConnectedPeersRelayStrategy();

  @override
  Future<RelayDecision> decide(RelayContext context) async {
    if (DateTime.now().toUtc().isAfter(context.expiresAt) ||
        context.hopCount >= context.hopLimit) {
      return const RelayDecision(disposition: RelayDisposition.doNotForward);
    }
    final targets = context.connectedPeerIds
        .where((peerId) => peerId != context.receivedFromPeerId)
        .toList(growable: false);
    return RelayDecision(
      disposition: targets.isEmpty
          ? RelayDisposition.doNotForward
          : RelayDisposition.forward,
      targetPeerIds: targets,
    );
  }
}

/// App-scoped composition for the v1 pipeline and the existing radio managers.
class RelayxRuntime {
  RelayxRuntime._({
    required this.storage,
    required this.communication,
    required this.coordinator,
    required this.localPublisher,
    required this.envelopeFactory,
    required this.bleAdapter,
    required this.nearbyAdapter,
    required this.localOriginId,
    required this.keyProvider,
    required this.backendSyncWorker,
    required this.pendingPeerRelayWorker,
  });

  final SqliteSosStorage storage;
  final MultiTransportCommunicationPort communication;
  final InboundCoordinator coordinator;
  final LocalSosPublisher localPublisher;
  final LocalSosEnvelopeFactory envelopeFactory;
  final BleCommunicationAdapter bleAdapter;
  final NearbyCommunicationAdapter nearbyAdapter;
  final String localOriginId;
  final SecureEd25519KeyProvider keyProvider;
  final BackendSyncWorker backendSyncWorker;
  final PendingPeerRelayWorker pendingPeerRelayWorker;

  Future<String> localPublicKeyFingerprint() =>
      keyProvider.publicKeyFingerprint();

  Future<String> localPublicKeyBase64() => keyProvider.publicKeyBase64();

  static Future<RelayxRuntime> createDefault({
    RelayStrategy relayStrategy = const ConnectedPeersRelayStrategy(),
  }) async {
    const secureStorage = FlutterSecureStorage();
    final secureValues = FlutterSecureValueStore(storage: secureStorage);
    final keyProvider = SecureEd25519KeyProvider(store: secureValues);
    final identityProvider = Ed25519DeviceIdentityProvider(keyProvider);
    final originId = await identityProvider.getDeviceId();
    final storage = await SqliteSosStorage.open();
    final backendSyncWorker = BackendSyncWorker(
      storage: storage,
      network: ConnectivityStatusMonitor(),
      apiBaseUrl: const String.fromEnvironment('RELAYX_API_BASE_URL'),
    );
    final ble = BleCommunicationAdapter(manager: BleManager());
    final nearby = NearbyCommunicationAdapter(manager: WifiDirectManager());
    // Nearby Connections is the active peer transport. BLE advertising in
    // the legacy manager is not implemented, so it is not presented as a
    // second working relay path.
    final communication = MultiTransportCommunicationPort([nearby]);
    const codec = JsonSosPayloadCodec();
    const authenticator = Ed25519SosMessageAuthenticator();
    final coordinator = InboundCoordinator(
      communication: communication,
      repository: SosRepository(),
      relayStrategy: relayStrategy,
      codec: codec,
      authenticator: authenticator,
      backendQueue: storage,
      localDeviceId: originId,
    );
    final signer = Ed25519SosMessageSigner(keyProvider: keyProvider);
    return RelayxRuntime._(
      storage: storage,
      communication: communication,
      coordinator: coordinator,
      localPublisher: LocalSosPublisher(
        signer: signer,
        queue: storage,
        communication: communication,
        codec: codec,
      ),
      envelopeFactory: LocalSosEnvelopeFactory(
        identityProvider: identityProvider,
        policy: const SosV1MessagePolicy(
          expiresAfter: Duration(minutes: 30),
          ttlSeconds: 1800,
          hopLimit: 8,
        ),
      ),
      bleAdapter: ble,
      nearbyAdapter: nearby,
      localOriginId: originId,
      keyProvider: keyProvider,
      backendSyncWorker: backendSyncWorker,
      pendingPeerRelayWorker: PendingPeerRelayWorker(
        outbox: storage.outbox,
        communication: communication,
      ),
    );
  }

  Future<void> start() async {
    Object? radioError;
    try {
      await coordinator.start();
    } catch (error) {
      radioError = error;
    }
    await backendSyncWorker.start();
    await pendingPeerRelayWorker.start();
    if (radioError != null) throw radioError;
  }

  Future<void> dispose() async {
    await backendSyncWorker.dispose();
    await pendingPeerRelayWorker.dispose();
    await coordinator.stop();
    await bleAdapter.dispose();
    await nearbyAdapter.dispose();
    await communication.dispose();
    await storage.close();
  }
}
