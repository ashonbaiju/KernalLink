import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_client/main.dart';
import 'package:mobile_client/screens/audio_controller_screen.dart';
import 'package:mobile_client/screens/car_racing_screen.dart';
import 'package:mobile_client/screens/dual_monitor_screen.dart';
import 'package:mobile_client/screens/file_transfer_screen.dart';
import 'package:mobile_client/screens/home_screen.dart';
import 'package:mobile_client/screens/truck_controller_screen.dart';
import 'package:mobile_client/services/audio_service.dart';
import 'package:mobile_client/services/clipboard_sync_service.dart';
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
    expect(find.text('8 Modes'), findsOneWidget);
    expect(find.text('Audio\nController'), findsOneWidget);
    expect(find.text('External\nMonitor'), findsOneWidget);
    expect(find.text('Console\nGamepad'), findsOneWidget);
    expect(find.text('Racing\nCockpit'), findsOneWidget);
    expect(find.text('Trackpad &\nKeyboard'), findsOneWidget);
    expect(find.text('Media\nRemote'), findsOneWidget);
    expect(find.text('ETS2 TruckPad'), findsOneWidget);
    expect(find.text('File Share'), findsOneWidget);
    expect(find.text('Clipboard Sync'), findsOneWidget);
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

  testWidgets('Strict on-demand gating emits zero audio/monitor packets when dormant', (WidgetTester tester) async {
    final conn = ConnectionService();
    final audio = AudioRelayService();
    final List<Map<String, dynamic>> sent = [];
    conn.debugPacketInterceptor = (p) => sent.add(Map<String, dynamic>.from(p));
    addTearDown(() {
      conn.debugPacketInterceptor = null;
      conn.debugSetConnectionState(ConnectionStateEnum.disconnected);
    });

    // Connecting on HomeScreen must NOT send get_audio_status, get_monitors, or screen_start
    conn.debugSetConnectionState(ConnectionStateEnum.connected);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    final forbiddenTypes = {'get_audio_status', 'switch_audio_device', 'audio_relay_control', 'get_monitors', 'screen_start'};
    expect(sent.where((p) => forbiddenTypes.contains(p['type'])), isEmpty);

    // Opening DualMonitorScreen in standby also emits zero monitor/stream packets
    sent.clear();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: DualMonitorScreen()));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Mode: OFF'), findsOneWidget);
    expect(sent.where((p) => forbiddenTypes.contains(p['type'])), isEmpty);

    // Explicit toggle Mode: OFF -> Mode: ON activates Monitor Mode cleanly
    await tester.tap(find.text('Mode: OFF'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Mode: ON'), findsOneWidget);
    expect(sent.any((p) => p['type'] == 'monitor_mode_control' && p['action'] == 'start'), isTrue);
    expect(sent.any((p) => p['type'] == 'get_monitors'), isTrue);

    // Toggling back OFF sends stop and resets state
    sent.clear();
    await tester.tap(find.text('Mode: ON'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Mode: OFF'), findsOneWidget);
    expect(sent.any((p) => p['type'] == 'monitor_mode_control' && p['action'] == 'stop'), isTrue);
    expect(audio.isAudioModeEnabled, isFalse);
  });

  testWidgets('AudioControllerScreen stays dormant until started and renders reboot/driver banners cleanly', (WidgetTester tester) async {
    final conn = ConnectionService();
    final List<Map<String, dynamic>> sent = [];
    conn.debugPacketInterceptor = (p) => sent.add(Map<String, dynamic>.from(p));
    conn.debugSetConnectionState(ConnectionStateEnum.connected);
    addTearDown(() {
      conn.debugPacketInterceptor = null;
      conn.debugSetConnectionState(ConnectionStateEnum.disconnected);
    });

    await tester.pumpWidget(const MaterialApp(home: AudioControllerScreen()));
    await tester.pump(const Duration(milliseconds: 200));

    // Zero audio packets transmitted on open
    expect(sent.where((p) => p['type'] == 'get_audio_status' || p['type'] == 'audio_relay_control'), isEmpty);
    expect(find.text('Audio Relay Standby (OFF)'), findsOneWidget);

    // Simulate PC missing driver + pending reboot notice
    conn.debugInjectMessage({
      'type': 'driver_status',
      'vdd_installed': false,
      'virtual_audio_installed': false,
      'vigembus_installed': false,
      'reboot_pending': true,
      'missing': ['vdd', 'virtual_audio', 'vigembus'],
      'notice': 'Restart PC to finish driver activation',
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('PC Restart Required'), findsOneWidget);

    // Simulate two-way activation from PC (audio_on = true) -> updates mobile UI -> OFF resets back
    conn.debugInjectMessage({
      'type': 'feature_state',
      'screen_on': false,
      'audio_on': true,
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('PC Audio Mode Armed (Ready)'), findsOneWidget);

    conn.debugInjectMessage({
      'type': 'feature_state',
      'screen_on': false,
      'audio_on': false,
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Audio Relay Standby (OFF)'), findsOneWidget);
  });

  testWidgets('onAppResumed clears manual disconnect pause while keeping media streams dormant', (WidgetTester tester) async {
    final conn = ConnectionService();
    final List<Map<String, dynamic>> sent = [];
    conn.debugPacketInterceptor = (p) => sent.add(Map<String, dynamic>.from(p));
    addTearDown(() {
      conn.debugPacketInterceptor = null;
      conn.debugSetConnectionState(ConnectionStateEnum.disconnected);
    });

    conn.disconnect(userInitiated: true);
    expect(conn.userPausedAutoConnect, isTrue);

    conn.debugSetConnectionState(ConnectionStateEnum.connected);
    conn.onAppResumed();
    expect(conn.userPausedAutoConnect, isFalse);

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('KERNALLINK'), findsOneWidget);
    expect(sent.where((p) => p['type'] == 'get_audio_status' || p['type'] == 'get_monitors'), isEmpty);
  });

  testWidgets('KernalLinkApp renders HomeScreen immediately without blocking on discovery or init', (WidgetTester tester) async {
    final conn = ConnectionService();
    addTearDown(() {
      conn.disconnect(userInitiated: true);
      conn.stopDiscovery();
    });

    await Future.wait([
      conn.startDiscovery(),
      conn.startDiscovery(),
    ]);

    await tester.pumpWidget(const KernalLinkApp());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('KERNALLINK'), findsOneWidget);
    expect(find.text('Controller Modes'), findsOneWidget);

    conn.disconnect(userInitiated: true);
    conn.stopDiscovery();
    await tester.pump(const Duration(milliseconds: 50));
  });

  test('Manual WebSocket connect overrides background auto-connect and stays stably connected', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <WebSocket>[];
    server.transform(WebSocketTransformer()).listen((ws) {
      sockets.add(ws);
      ws.add(jsonEncode({'type': 'handshake_ack', 'server': 'KernalLink', 'status': 'ready'}));
      ws.add(jsonEncode({'type': 'feature_state', 'screen_on': false, 'audio_on': false}));
    });

    final conn = ConnectionService();
    addTearDown(() async {
      conn.disconnect(userInitiated: true);
      conn.stopDiscovery();
      for (final s in sockets) {
        await s.close();
      }
      await server.close(force: true);
    });

    // Simulate background ensureConnected starting while user triggers explicit connect to live server
    final autoFuture = conn.ensureConnected();
    await Future.delayed(const Duration(milliseconds: 30));
    await conn.connect('127.0.0.1:${server.port}');
    await autoFuture;
    await Future.delayed(const Duration(milliseconds: 120));

    expect(conn.isConnected, isTrue);
    expect(conn.host, '127.0.0.1');
    expect(conn.port, server.port);
    expect(conn.pcScreenModeEnabled, isFalse);
    expect(conn.pcAudioModeEnabled, isFalse);
  });

  testWidgets('FileTransferScreen renders shared PC files and enforces on-demand start/stop', (WidgetTester tester) async {
    final conn = ConnectionService();
    final sent = <Map<String, dynamic>>[];
    conn.debugSetConnectionState(ConnectionStateEnum.connected);
    conn.debugPacketInterceptor = (pkt) => sent.add(pkt);

    addTearDown(() {
      conn.debugPacketInterceptor = null;
      conn.debugSetConnectionState(ConnectionStateEnum.disconnected);
      conn.fileListNotifier.value = const [];
      conn.sharedDirNotifier.value = '';
    });

    await tester.pumpWidget(const MaterialApp(home: FileTransferScreen()));
    await tester.pump();

    expect(sent.any((p) => p['type'] == 'get_shared_files'), isTrue);

    conn.debugInjectMessage({
      'type': 'file_list',
      'running': true,
      'port': 8892,
      'shared_dir': r'C:\Users\Test\Documents\KernalLink Shared',
      'files': [
        {
          'name': 'LargeArchive.zip',
          'size': 2147483648, // 2 GB heavy file
          'modified_ms': 1700000000000,
        },
        {
          'name': 'ProjectNotes.pdf',
          'size': 524288,
          'modified_ms': 1700000100000,
        },
      ],
    });
    await tester.pump();

    expect(find.text('File Share'), findsOneWidget);
    expect(find.text('LargeArchive.zip'), findsOneWidget);
    expect(find.text('ProjectNotes.pdf'), findsOneWidget);
    expect(find.text('2 Files'), findsOneWidget);
    expect(find.textContaining('2.00 GB'), findsOneWidget);
    expect(find.text('Upload Documents / Heavy Files to PC'), findsOneWidget);

    // Pop/unmount screen -> automatically turns off File Mode on PC
    await tester.pumpWidget(const SizedBox.shrink());
    expect(
      sent.any((p) => p['type'] == 'file_mode_control' && p['action'] == 'stop'),
      isTrue,
    );
  });

  testWidgets(
    'Two-way Clipboard Sync applies PC copies to phone, avoids echo loops, and pushes phone copies',
    (WidgetTester tester) async {
    final conn = ConnectionService();
    final clip = ClipboardSyncService();
    final sent = <Map<String, dynamic>>[];
    final writtenToPhone = <String>[];

    conn.clipboardSyncEnabled = true;
    conn.debugSetConnectionState(ConnectionStateEnum.connected);
    conn.debugPacketInterceptor = (pkt) => sent.add(pkt);

    clip.debugResetState();
    clip.debugClipboardWriter = (txt) async {
      writtenToPhone.add(txt);
      return true;
    };
    clip.debugClipboardReader = () async => 'copied on mobile phone';

    addTearDown(() {
      conn.debugPacketInterceptor = null;
      conn.debugSetConnectionState(ConnectionStateEnum.disconnected);
      conn.clipboardSyncEnabled = true;
      conn.remoteClipboardNotifier.value = '';
      clip.debugClipboardWriter = null;
      clip.debugClipboardReader = null;
      clip.debugResetState();
    });

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Clipboard Sync'), findsOneWidget);

    // 1. PC -> Phone incoming clipboard_update + clipboard_history populates history without echo
    conn.debugInjectMessage({
      'type': 'clipboard_update',
      'text': 'copied on windows pc',
      'source': 'pc',
      'history': [
        {'text': 'copied on windows pc', 'source': 'pc', 'ts': 2000},
        {'text': 'win+v older clip', 'source': 'pc', 'ts': 1000},
      ],
    });
    await tester.pump(const Duration(milliseconds: 50));

    expect(writtenToPhone, ['copied on windows pc']);
    expect(clip.lastSyncedText, 'copied on windows pc');
    expect(clip.lastDirection, 'pc_to_phone');
    expect(clip.history.length, 2);
    expect(find.text('Copy History (2)'), findsOneWidget);
    expect(find.text('win+v older clip'), findsOneWidget);
    expect(sent.where((p) => p['type'] == 'clipboard_update'), isEmpty);

    // 2. Tapping a history item copies it to phone and syncs it back to PC
    await tester.ensureVisible(find.text('win+v older clip'));
    await tester.tap(find.text('win+v older clip'));
    await tester.pump();
    expect(writtenToPhone.last, 'win+v older clip');
    expect(
      sent.any((p) => p['type'] == 'clipboard_update' && p['text'] == 'win+v older clip'),
      isTrue,
    );

    // 3. Phone -> PC sync reads mobile clipboard and sends clipboard_update
    await clip.checkAndSyncLocalToPc(force: true);
    await tester.pump();
    expect(
      sent.any((p) => p['type'] == 'clipboard_update' && p['text'] == 'copied on mobile phone'),
      isTrue,
    );
    expect(clip.lastDirection, 'phone_to_pc');

    // 4. Direct Switch toggle on Home Clipboard Sync card disables & re-enables sync cleanly
    final homeSwitch = find.byType(Switch).first;
    await tester.ensureVisible(homeSwitch);
    await tester.tap(homeSwitch);
    await tester.pump();
    expect(conn.clipboardSyncEnabled, isFalse);
    expect(
      sent.any((p) => p['type'] == 'clipboard_sync_control' && p['action'] == 'stop'),
      isTrue,
    );
    conn.debugInjectMessage({
      'type': 'clipboard_update',
      'text': 'should be ignored while disabled',
    });
    await tester.pump();
    expect(writtenToPhone.contains('should be ignored while disabled'), isFalse);

    await tester.tap(homeSwitch);
    await tester.pump();
    expect(conn.clipboardSyncEnabled, isTrue);
    expect(
      sent.any((p) => p['type'] == 'clipboard_sync_control' && p['action'] == 'start'),
      isTrue,
    );
  },
  timeout: const Timeout(Duration(seconds: 15)),
  );
}
