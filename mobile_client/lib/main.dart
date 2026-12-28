import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'services/connection_service.dart';
import 'screens/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Allow portrait and landscape by default on Home Screen
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Render first frame immediately so Android splash screen dismisses without delay
  runApp(const KernalLinkApp());
}

class KernalLinkApp extends StatefulWidget {
  const KernalLinkApp({super.key});

  @override
  State<KernalLinkApp> createState() => _KernalLinkAppState();
}

class _KernalLinkAppState extends State<KernalLinkApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_bootstrapConnection());
  }

  Future<void> _bootstrapConnection() async {
    final conn = ConnectionService();
    await conn.init();
    if (conn.autoConnect) {
      unawaited(conn.ensureConnected());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ConnectionService().onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KernalLink',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF000000),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFFFFFFF),
          surface: Color(0xFF09090B),
          onPrimary: Color(0xFF000000),
          onSurface: Color(0xFFFFFFFF),
        ),
        fontFamily: 'sans-serif',
      ),
      home: const HomeScreen(),
    );
  }
}
