import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_client/screens/home_screen.dart';
import 'package:mobile_client/services/connection_service.dart';

void main() {
  testWidgets('HomeScreen loads Menu on left, bigger Connect in center, Settings on right', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: HomeScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Direct-to-Menu landing check with all 6 controller modes & dock buttons
    expect(find.text('KERNALLINK'), findsOneWidget);
    expect(find.text('Controller Modes'), findsOneWidget);
    expect(find.text('Audio\nController'), findsOneWidget);
    expect(find.text('External\nMonitor'), findsOneWidget);
    expect(find.text('Console\nGamepad'), findsOneWidget);
    expect(find.text('Racing\nCockpit'), findsOneWidget);
    expect(find.text('Trackpad &\nKeyboard'), findsOneWidget);
    expect(find.text('Media\nRemote'), findsOneWidget);
    expect(find.text('Menu'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

    // Tapping center Connect button runs quick connect/refresh WITHOUT leaving Menu screen
    await tester.tap(find.text('Connect'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Controller Modes'), findsOneWidget);

    // Tapping Settings glides fluidly to Settings with Connection Modes, Manual PC IP, and Controls Tuning
    await tester.tap(find.text('Settings'));
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Connection Modes'), findsOneWidget);
    expect(find.text('USB Cable (ADB Reverse)'), findsOneWidget);
    expect(find.text('Manual PC IP Address'), findsOneWidget);
    expect(find.text('Controls Tuning'), findsOneWidget);

    // Clean up any pending connect/timeout timers started by quick connect
    await tester.pump(const Duration(seconds: 9));
    ConnectionService().disconnect();
    await tester.pump(const Duration(milliseconds: 100));
  });
}
