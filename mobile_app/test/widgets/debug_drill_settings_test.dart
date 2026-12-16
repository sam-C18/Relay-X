import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signallost/foundation/testing/debug_drill_controller.dart';
import 'package:signallost/screens/settings_screen.dart';

const _fingerprint = 'SHA-256:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:'
    '00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF';

void main() {
  test('debug controller accepts the signed fixture through coordinator',
      () async {
    final controller = await DebugDrillController.create();

    final messageId = await controller.simulateIncoming();

    expect(messageId, 'relayx-test-0001-incoming');
    expect(
      controller.outbox.items.map((item) => item.message.messageId),
      contains(messageId),
    );
    await controller.dispose();
  });

  testWidgets('device identity dialog shows only the public fingerprint',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(localKeyFingerprint: () async => _fingerprint),
    ));

    await tester.scrollUntilVisible(
      find.text('Device Identity'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Device Identity'));
    await tester.pumpAndSettle();

    expect(find.text(_fingerprint), findsOneWidget);
    expect(
        find.text('Private key material is never displayed.'), findsOneWidget);
    expect(find.textContaining('seed'), findsNothing);
  });

  testWidgets('synthetic SOS drills are not exposed in app settings',
      (tester) async {
    final controller = await DebugDrillController.create();
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(drillController: controller),
    ));
    expect(find.text('Simulate Incoming Test SOS'), findsNothing);
    expect(find.text('Simulate Outbound Test SOS'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await controller.dispose();
  });
}
