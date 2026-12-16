import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signallost/main.dart';
import 'package:signallost/screens/home_screen.dart';
import 'package:signallost/foundation/contracts/network_status_monitor.dart';
import 'package:signallost/widgets/app_theme.dart';

void main() {
  testWidgets('dashboard renders without overflow at 360x640 text 1.3x',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(
          size: Size(360, 640), textScaler: TextScaler.linear(1.3)),
      child: SignalLostApp(
        homeBuilder: (_) => Scaffold(
          body: HomeScreen(
            enablePlatformServices: false,
            networkStatusMonitor: MockNetworkStatusMonitor(const NetworkStatus(
              reachability: Reachability.offline,
              availableTransports: {},
            )),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('RELAYX'), findsOneWidget);
    expect(find.text('PEERS'), findsOneWidget);
    expect(find.text('OUTBOX'), findsOneWidget);
    expect(find.text('MESH'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('settings applies light mode and a custom accent',
      (tester) async {
    AppTheme.displayTheme.value = RelayxThemeMode.dark;
    AppTheme.selectedAccent.value = RelayxAccent.crimson;
    await tester.pumpWidget(SignalLostApp(
      homeBuilder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.pushNamed(context, '/settings'),
          child: const Text('Open settings'),
        ),
      ),
    ));

    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Light'),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();

    expect(AppTheme.displayTheme.value, RelayxThemeMode.light);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).theme?.brightness,
      Brightness.light,
    );
    expect(AppTheme.backgroundDark, const Color(0xFFF7F7F3));

    await tester.tap(find.byTooltip('amber'));
    await tester.pumpAndSettle();

    expect(AppTheme.selectedAccent.value, RelayxAccent.amber);
    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme
          ?.colorScheme
          .primary,
      AppTheme.accentColorFor(RelayxAccent.amber),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    AppTheme.displayTheme.value = RelayxThemeMode.dark;
    AppTheme.selectedAccent.value = RelayxAccent.crimson;
  });
}
