import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signallost/foundation/application/local_sos_envelope_factory.dart';
import 'package:signallost/foundation/contracts/sos_protocol.dart';
import 'package:signallost/main.dart';
import 'package:signallost/models/sos_message.dart';

class _Identity implements DeviceIdentityProvider {
  @override
  Future<String> getDeviceId() async => List.filled(64, 'a').join();
}

void main() {
  testWidgets('confirmation passes the reviewed message through v1 conversion',
      (tester) async {
    final message = SosMessage(
      messageId: 'SOS-CONFIRMED-1',
      latitude: 10,
      longitude: 20,
      altitude: 30,
      accuracy: 4,
      timestamp: DateTime.utc(2026, 7, 8),
      relayCount: 0,
      isActive: true,
      deviceId: 'LEGACY_BRAND_MODEL',
    );
    final factory = LocalSosEnvelopeFactory(
      identityProvider: _Identity(),
      policy: const SosV1MessagePolicy(
        expiresAfter: Duration(minutes: 5),
        ttlSeconds: 300,
        hopLimit: 8,
      ),
    );
    ConfirmedSosMessage? received;

    await tester.pumpWidget(SignalLostApp(
      homeBuilder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.pushNamed(
            context,
            '/sos-confirm',
            arguments: message,
          ),
          child: const Text('Open confirmation'),
        ),
      ),
      envelopeFactory: factory,
      activeSosBuilder: (context, confirmed) {
        received = confirmed;
        return const Scaffold(body: Text('Active SOS'));
      },
    ));

    await tester.tap(find.text('Open confirmation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRM & SEND'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.text('Active SOS'), findsOneWidget);
    expect(received?.legacyMessage, same(message));
    expect(received?.envelope.messageId, message.messageId);
    expect(received?.envelope.originId, isNot(message.deviceId));
  });
}
