import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_client/screens/car_racing_screen.dart';
import 'package:mobile_client/screens/home_screen.dart';
import 'package:mobile_client/screens/truck_controller_screen.dart';
import 'package:mobile_client/services/connection_service.dart';
import 'package:mobile_client/widgets/truck_cockpit_widgets.dart';

void main() {
  testWidgets('HomeScreen loads Menu on left, bigger Connect in center, Settings on right', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: HomeScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Direct-to-Menu landing check with clean Battery, Volume + Brightness, Sleep/Power & 6 modes
    expect(find.text('KERNALLINK'), findsOneWidget);
    expect(find.text('Power Source'), findsOneWidget);
    expect(find.text('Battery Health'), findsNothing);
    expect(find.text('Laptop Audio Share'), findsNothing);
    expect(find.text('System Volume'), findsOneWidget);
    expect(find.text('Brightness'), findsOneWidget);
    expect(find.text('Sleep'), findsOneWidget);
    expect(find.text('Power'), findsOneWidget);
    expect(find.text('Controller Modes'), findsOneWidget);
    expect(find.text('7 Modes'), findsOneWidget);
    expect(find.text('Audio\nController'), findsOneWidget);
    expect(find.text('External\nMonitor'), findsOneWidget);
    expect(find.text('Console\nGamepad'), findsOneWidget);
    expect(find.text('Racing\nCockpit'), findsOneWidget);
    expect(find.text('Trackpad &\nKeyboard'), findsOneWidget);
    expect(find.text('Media\nRemote'), findsOneWidget);
    expect(find.text('ETS2 TruckPad'), findsOneWidget);
    expect(find.text('Menu'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.byIcon(Icons.settings_rounded), findsWidgets);

    // Sleep <-> Wake Up state transition test via ConnectionService
    ConnectionService().sendPowerAction('sleep');
    await tester.pump();
    expect(find.text('Wake Up'), findsOneWidget);
    ConnectionService().sendPowerAction('wake');
    await tester.pump();
    expect(find.text('Sleep'), findsOneWidget);

    // Tapping detached Connect island runs quick connect/refresh WITHOUT leaving Menu screen
    await tester.tap(find.text('Connect'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Controller Modes'), findsOneWidget);

    // Tapping Settings icon in dock expands Settings tab & glides fluidly to Settings
    await tester.tap(find.byIcon(Icons.settings_rounded).last);
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Connection Modes'), findsOneWidget);
    expect(find.text('USB Cable (ADB Reverse)'), findsOneWidget);
    expect(find.text('Manual PC IP Address'), findsOneWidget);
    expect(find.text('Controls Tuning'), findsOneWidget);

    // Clean up any pending connect/timeout timers started by quick connect
    await tester.pump(const Duration(seconds: 9));
    ConnectionService().disconnect();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('TruckControllerScreen renders PhoneDeck ETS2 cockpit and interactive controls', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: TruckControllerScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Verify key cockpit clusters
    expect(find.byIcon(Icons.local_shipping_rounded), findsOneWidget);
    expect(find.text('GEAR'), findsOneWidget);
    expect(find.text('N'), findsOneWidget);
    expect(find.text('BRAKE'), findsOneWidget);
    expect(find.text('GAS'), findsOneWidget);
    expect(find.text('ENGINE\nSTART'), findsOneWidget);
    expect(find.text('P-BRAKE'), findsOneWidget);
    expect(find.text('TRAILER'), findsOneWidget);
    expect(find.text('BEACON'), findsOneWidget);
    expect(find.text('HI-BEAM'), findsOneWidget);
    expect(find.text('TILT'), findsOneWidget);

    // Shift gear up (N -> 1) then back down (1 -> N) via shifter column arrows
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up_rounded).last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded).last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('N'), findsOneWidget);

    // Toggle Engine Start -> Engine Stop
    await tester.tap(find.text('ENGINE\nSTART'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('ENGINE\nSTOP'), findsOneWidget);

    // Toggle Parking Brake and Tilt Steering without error
    await tester.tap(find.text('P-BRAKE'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('TILT'));
    await tester.pump(const Duration(milliseconds: 100));

    // Expand CB Radio panel and verify amber LCD controls
    await tester.tap(find.byIcon(Icons.radio_rounded));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('VOL/MUTE'), findsOneWidget);
    expect(find.text('PTT'), findsOneWidget);

    // Open ETS2 Control Bindings modal & close
    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('ETS2 Control Bindings'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pump(const Duration(milliseconds: 150));

    // Open Controller Settings modal, adjust Wheel Rotation Lock (verifies no build-phase setState error) & close
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Controller Settings'), findsOneWidget);
    expect(find.text('WHEEL ROTATION LOCK & TURNS'), findsOneWidget);
    final truck1440 = find.textContaining('4T · 1440°');
    await tester.ensureVisible(truck1440);
    await tester.tap(truck1440);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('4 REVOLUTIONS (1440° LOCK-TO-LOCK)'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('CarRacingScreen supports top-right presets, Xbox DRIVE cockpit, and customizable wheel lock', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: CarRacingScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Top-right preset bar buttons
    expect(find.text('STICK'), findsOneWidget);
    expect(find.text('ARROWS'), findsOneWidget);
    expect(find.text('WHEEL'), findsOneWidget);
    expect(find.text('DRIVE'), findsOneWidget);
    expect(find.text('PAD'), findsOneWidget);
    expect(find.text('ETS2'), findsOneWidget);

    // Default DRIVE Universal Xbox Cockpit elements
    expect(find.text('BRAKE · LT'), findsOneWidget);
    expect(find.text('GAS · RT'), findsOneWidget);
    expect(find.text('E-BRAKE'), findsOneWidget);
    expect(find.text('BOOST'), findsOneWidget);
    expect(find.text('CLUTCH'), findsOneWidget);
    expect(find.text('CAM'), findsOneWidget);
    expect(find.text('TILT'), findsOneWidget);
    expect(find.text('GEAR'), findsOneWidget);
    expect(find.text('N'), findsOneWidget);

    // Shift gears (N -> 1) via shifter paddle column arrow (.last because D-Pad up comes first) & cycle paddle mapping (LB/RB -> X/B)
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up_rounded).last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.text('LB/RB'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('X/B'), findsOneWidget);

    // Switch through classic top-right presets and back to DRIVE
    await tester.tap(find.text('STICK'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('EDIT'), findsOneWidget);

    await tester.tap(find.text('ARROWS'));
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.text('WHEEL'));
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.text('DRIVE'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('BRAKE · LT'), findsOneWidget);

    // Open Driving & Wheel Lock Settings, switch between Power Steering (2T) and Old Vehicle (4T), and verify zero errors
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Driving & Wheel Lock Settings'), findsOneWidget);
    final drive720 = find.textContaining('2T · 720°');
    await tester.ensureVisible(drive720);
    await tester.tap(drive720);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('2 REVOLUTIONS (720° LOCK-TO-LOCK)'), findsOneWidget);

    final drive1440 = find.textContaining('4T · 1440°');
    await tester.ensureVisible(drive1440);
    await tester.tap(drive1440);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('4 REVOLUTIONS (1440° LOCK-TO-LOCK)'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pump(const Duration(milliseconds: 200));

    // Verify steering wheel turns on drag and snaps output to 0% immediately when released
    final wheelFinder = find.byType(TruckSteeringWheel);
    expect(wheelFinder, findsOneWidget);
    final center = tester.getCenter(wheelFinder);
    final gesture = await tester.startGesture(center + const Offset(0, -90));
    await gesture.moveTo(center + const Offset(90, 0));
    await tester.pump(const Duration(milliseconds: 32));
    expect(find.text('4T · 0%'), findsNothing); // Non-zero output while steering right

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('4T · 0%'), findsOneWidget); // Immediate 0% game tire center output on release
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('0°'), findsWidgets); // Visual wheel returned cleanly to 0 deg
  });
}
