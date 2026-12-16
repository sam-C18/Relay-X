import '../contracts/sos_protocol.dart';
import '../security/ed25519_sos_authentication.dart';

/// Derives the device identity from its persisted Ed25519 public key. Devices
/// discover and connect to peers automatically; this ID requires no enrollment.
class Ed25519DeviceIdentityProvider implements DeviceIdentityProvider {
  const Ed25519DeviceIdentityProvider(this.keyProvider);

  final SecureEd25519KeyProvider keyProvider;

  @override
  Future<String> getDeviceId() => keyProvider.originId();
}
