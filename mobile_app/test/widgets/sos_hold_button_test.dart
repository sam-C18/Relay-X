import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signallost/foundation/application/local_sos_envelope_factory.dart';
import 'package:signallost/foundation/contracts/sos_protocol.dart';
import 'package:signallost/models/sos_message.dart';
import 'package:signallost/screens/sos_sent_screen.dart';
import 'package:signallost/widgets/sos_button.dart';

void main() {
  testWidgets('releasing before three seconds cancels without sending',
      (tester) async {
    var sendCount = 0;
    await tester.pumpWidget(_app(onSend: () => sendCount++));

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(SosButton)),
    );
    await tester.pump(const Duration(seconds: 2, milliseconds: 900));
    await gesture.up();
    await tester.pump();

    expect(sendCount, 0);
    expect(find.text('SOS'), findsOneWidget);
    expect(find.text('CANCELLED / 3.0s'), findsOneWidget);
  });

  testWidgets('holding for three seconds invokes send exactly once',
      (tester) async {
    var sendCount = 0;
    await tester.pumpWidget(_app(onSend: () => sendCount++));

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(SosButton)),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(_countdownFinder, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));

    expect(sendCount, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(sendCount, 1);
  });

  testWidgets('full hold transitions to green sent confirmation',
      (tester) async {
    final confirmed = _confirmedMessage();
    await tester.pumpWidget(MaterialApp(
      home: _HoldAndSentHarness(confirmed: confirmed),
    ));

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(SosButton)),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('SOS SAVED LOCALLY'), findsOneWidget);
    await gesture.up();
  });
}

final _countdownFinder = find.byWidgetPredicate(
  (widget) =>
      widget is Text && RegExp(r'^\d\.\ds$').hasMatch(widget.data ?? ''),
);

Widget _app({required VoidCallback onSend}) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SosButton(
            isEnabled: true,
            isSending: false,
            onPressed: onSend,
          ),
        ),
      ),
    );

class _HoldAndSentHarness extends StatefulWidget {
  const _HoldAndSentHarness({required this.confirmed});

  final ConfirmedSosMessage confirmed;

  @override
  State<_HoldAndSentHarness> createState() => _HoldAndSentHarnessState();
}

class _HoldAndSentHarnessState extends State<_HoldAndSentHarness> {
  bool _sent = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: _sent
              ? SosSentScreen(
                  message: widget.confirmed.legacyMessage,
                  protocolEnvelope: widget.confirmed,
                  onConfirmedSos: (_) async {},
                )
              : SosButton(
                  isEnabled: true,
                  isSending: false,
                  onPressed: () => setState(() => _sent = true),
                ),
        ),
      );
}

ConfirmedSosMessage _confirmedMessage() {
  final createdAt = DateTime.utc(2026, 12, 6, 12);
  final message = SosMessage(
    messageId: 'synthetic-hold-message',
    latitude: 0,
    longitude: 0,
    altitude: 0,
    accuracy: 0,
    timestamp: createdAt,
    relayCount: 0,
    isActive: true,
  );
  return ConfirmedSosMessage(
    legacyMessage: message,
    envelope: SosEnvelope(
      messageId: message.messageId,
      originId: 'synthetic-hold-origin',
      createdAt: createdAt,
      expiresAt: createdAt.add(const Duration(minutes: 5)),
      ttlSeconds: 300,
      hopCount: 0,
      hopLimit: 8,
      payload: const {
        'location': {
          'latitude': 0.0,
          'longitude': 0.0,
          'accuracyMeters': 0.0,
          'altitudeMeters': 0.0,
        },
      },
    ),
  );
}
