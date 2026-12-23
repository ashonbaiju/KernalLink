import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/connection_service.dart';
import '../services/audio_service.dart';
import '../widgets/neumorphic.dart';
import 'audio_controller_screen.dart';
import 'car_racing_screen.dart';
import 'dual_monitor_screen.dart';
import 'game_console_screen.dart';
import 'media_screen.dart';
import 'trackpad_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  final ConnectionService _conn = ConnectionService();
  final AudioRelayService _audio = AudioRelayService();

  // Directly load Menu tab (0) on startup without any blocking Connect screen
  // 0 = Menu (Left), 1 = Settings (Right); Center button = Quick Connect / Refresh
  int _activeNavIndex = 0;

  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  late PageController _pageController;
  late TextEditingController _manualIpCtrl;
  bool _connectPressed = false;

  // Hold-to-sleep interaction state
  Timer? _sleepHoldTimer;
  double _sleepHoldProgress = 0.0;
  bool _isHoldingSleep = false;

  // Local slider drag override so volume dragging stays buttery smooth
  double? _draggingVolume;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: Colors.black,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );

    _manualIpCtrl = TextEditingController(text: _conn.address);
    _audio.addListener(_onServiceUpdated);
    _conn.addListener(_onServiceUpdated);

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.35, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _pageController = PageController(initialPage: _activeNavIndex);

    _conn.sendDiscoveryProbe();
  }

  @override
  void dispose() {
    _sleepHoldTimer?.cancel();
    _audio.removeListener(_onServiceUpdated);
    _conn.removeListener(_onServiceUpdated);
    _manualIpCtrl.dispose();
    _pulseController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  void _selectNavTab(int index) {
    if (_activeNavIndex == index) return;
    HapticFeedback.selectionClick();
    setState(() => _activeNavIndex = index);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 420),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      );
    }
    if (index == 1) {
      _conn.sendDiscoveryProbe();
    }
  }

  /// Center dock button action: refresh discovery/telemetry and connect to available or recent PC
  void _onQuickConnectPressed() {
    HapticFeedback.mediumImpact();
    _conn.sendDiscoveryProbe();

    if (_conn.isConnected) {
      _conn.requestPcTelemetry();
      _audio.requestPcAudioStatus();
      _showToast('Refreshed connection to ${_conn.pcHostname}');
      return;
    }

    if (_conn.state == ConnectionStateEnum.connecting) {
      _showToast('Still linking to ${_conn.address}...');
      return;
    }

    // Prefer live discovered PC over Wi-Fi if available; otherwise use most recent saved host
    final String target = (_conn.hasDiscoveredServer && _conn.discoveredAddress != null)
        ? _conn.discoveredAddress!
        : (_conn.recentHosts.isNotEmpty ? _conn.recentHosts.first : _conn.address);

    _manualIpCtrl.text = target;
    _conn.connect(target);
    _showToast('Connecting to $target...');
  }

  void _openScreen(Widget screen) {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => screen,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.03), end: Offset.zero).animate(curved),
              child: child,
            ),
          );
        },
        transitionDuration: const Duration(milliseconds: 240),
      ),
    );
  }

  void _startHoldToSleep() {
    if (!_conn.isConnected) {
      HapticFeedback.heavyImpact();
      _showToast('Connect to your PC first to trigger Sleep.');
      return;
    }
    _sleepHoldTimer?.cancel();
    setState(() {
      _isHoldingSleep = true;
      _sleepHoldProgress = 0.05;
    });
    HapticFeedback.selectionClick();
    const tick = Duration(milliseconds: 30);
    _sleepHoldTimer = Timer.periodic(tick, (t) {
      if (!mounted || !_isHoldingSleep) {
        t.cancel();
        return;
      }
      setState(() {
        _sleepHoldProgress += 0.035; // ~850ms hold to trigger
      });
      if (_sleepHoldProgress >= 1.0) {
        t.cancel();
        setState(() {
          _isHoldingSleep = false;
          _sleepHoldProgress = 0.0;
        });
        HapticFeedback.heavyImpact();
        _conn.sendPowerAction('sleep');
        _showToast('Sent Sleep command to ${_conn.pcHostname}');
      }
    });
  }

  void _cancelHoldToSleep() {
    _sleepHoldTimer?.cancel();
    if (_isHoldingSleep || _sleepHoldProgress > 0.0) {
      setState(() {
        _isHoldingSleep = false;
        _sleepHoldProgress = 0.0;
      });
    }
  }

  void _showToast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
        backgroundColor: const Color(0xFF141418),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 84),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openPowerOptionsSheet() {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
          decoration: BoxDecoration(
            color: const Color(0xFF0A0A0D),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'PC Power Options',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      _conn.isConnected ? _conn.pcHostname : 'Offline',
                      style: const TextStyle(color: NeuColors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _buildPowerTile(
                        ctx: ctx,
                        icon: Icons.lock_outline,
                        label: 'Lock Screen',
                        action: 'lock',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildPowerTile(
                        ctx: ctx,
                        icon: Icons.bedtime_outlined,
                        label: 'Sleep PC',
                        action: 'sleep',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildPowerTile(
                        ctx: ctx,
                        icon: Icons.restart_alt,
                        label: 'Restart PC',
                        action: 'restart',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildPowerTile(
                        ctx: ctx,
                        icon: Icons.power_settings_new,
                        label: 'Shut Down',
                        action: 'shutdown',
                      ),
                    ),
                  ],
                ),
                if (_conn.isConnected) ...[
                  const SizedBox(height: 12),
                  NeuButton(
                    borderRadius: 14,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _conn.disconnect();
                      _showToast('Disconnected from PC');
                    },
                    child: const Center(
                      child: Text(
                        'Disconnect Session',
                        style: TextStyle(color: NeuColors.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPowerTile({
    required BuildContext ctx,
    required IconData icon,
    required String label,
    required String action,
  }) {
    return NeuButton(
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(vertical: 14),
      onTap: () {
        Navigator.of(ctx).pop();
        if (!_conn.isConnected) {
          _showToast('Connect to PC first to run power actions.');
          return;
        }
        _conn.sendPowerAction(action);
        _showToast('Sent "$label" command to PC');
      },
      child: Column(
        children: [
          Icon(icon, color: Colors.white, size: 22),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // TAB 1: MENU HUB (EXACT DARK NEUMORPHIC LAYOUT FROM REFERENCE)
  // ===========================================================================
  Widget _buildMenuTab(BuildContext context) {
    final bool isConn = _conn.isConnected;
    final bool isConnecting = _conn.state == ConnectionStateEnum.connecting;
    final bool isUsb = _conn.address.startsWith('127.0.0.1');
    final String hostTitle = isConn
        ? _conn.pcHostname
        : (_conn.discoveredHostname ?? 'My Windows PC');
    final String connSubtitle = isConn
        ? '${_conn.address}  •  ${isUsb ? "USB Cable" : "Wi-Fi"}'
        : (isConnecting
            ? 'Linking to ${_conn.address}...'
            : '${_conn.address}  •  Tap to connect');
    final String pingValue = isConn
        ? (isUsb ? '<1 ms' : '${_conn.latencyMs} ms')
        : '-- ms';

    // Battery & Power telemetry
    final bool hasBatt = isConn && _conn.pcHasBattery && _conn.pcBatteryPct != null;
    final int battPct = hasBatt ? _conn.pcBatteryPct! : 0;
    final String battText = hasBatt ? '$battPct%' : (isConn ? 'AC' : '--%');
    final String battSub = !isConn
        ? 'Offline • Standby'
        : (hasBatt
            ? '${_conn.pcIsCharging ? "Charging" : "On Battery"}  •  ${_conn.pcAcPower ? "AC Power" : "Battery"}'
            : 'Desktop  •  AC Power');
    final String healthText = (isConn && _conn.pcBatteryHealth != null)
        ? '${_conn.pcBatteryHealth}%'
        : (isConn ? 'Good' : '--%');
    final String sourceText = isConn ? (_conn.pcAcPower ? 'AC Power' : 'Battery') : 'Standby';

    // System Volume telemetry
    final int displayVol = _draggingVolume?.round() ?? _conn.pcVolume;
    final bool isMuted = _conn.pcMuted;

    // Audio Share state
    final bool isAudioStreaming = _audio.isStreaming;

    return SingleChildScrollView(
      key: const PageStorageKey('tab_menu_scroll'),
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. TOP NEUMORPHIC HEADER PILL
          NeuEntrance(
            delayMs: 0,
            child: NeuCard(
              borderRadius: 28,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const SizedBox(width: 4),
                  const Icon(Icons.devices_rounded, color: Colors.white, size: 22),
                  Container(
                    width: 1,
                    height: 26,
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'KERNALLINK',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.1,
                          ),
                        ),
                        Text(
                          'Device & Stream Hub',
                          style: TextStyle(
                            color: NeuColors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Status Pill (Connected / Linking / Offline -> triggers quick refresh/connect)
                  GestureDetector(
                    onTap: _onQuickConnectPressed,
                    child: NeuWell(
                      borderRadius: 20,
                      lit: isConn,
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedBuilder(
                            animation: _pulseAnimation,
                            builder: (context, _) {
                              return Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isConn
                                      ? Colors.white
                                      : (isConnecting
                                          ? Colors.white.withValues(alpha: _pulseAnimation.value)
                                          : NeuColors.textMuted),
                                  boxShadow: isConn
                                      ? [
                                          BoxShadow(
                                            color: Colors.white.withValues(alpha: _pulseAnimation.value * 0.6),
                                            blurRadius: 6,
                                          ),
                                        ]
                                      : null,
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 7),
                          Text(
                            isConn ? 'Connected' : (isConnecting ? 'Linking...' : 'Offline'),
                            style: TextStyle(
                              color: isConn ? Colors.white : NeuColors.textSecondary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Gear button -> Settings Tab
                  NeuButton(
                    borderRadius: 20,
                    padding: const EdgeInsets.all(8),
                    onTap: () => _selectNavTab(1),
                    child: const Icon(Icons.settings_rounded, color: Colors.white, size: 19),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 2. PC HOST INFO & PING CARD (tap opens Connection Settings)
          NeuEntrance(
            delayMs: 40,
            child: NeuButton(
              borderRadius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              onTap: () => _selectNavTab(1),
              child: Row(
                children: [
                  const Icon(Icons.tv_rounded, color: Colors.white, size: 30),
                  Container(
                    width: 1,
                    height: 36,
                    margin: const EdgeInsets.symmetric(horizontal: 14),
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hostTitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          connSubtitle,
                          style: const TextStyle(
                            color: NeuColors.textSecondary,
                            fontSize: 11.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  NeuWell(
                    borderRadius: 16,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    child: Column(
                      children: [
                        Text(
                          pingValue,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          isConn ? 'Ping' : 'Tap Link',
                          style: const TextStyle(
                            color: NeuColors.textSecondary,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 3. BATTERY & POWER TELEMETRY CARD
          NeuEntrance(
            delayMs: 80,
            child: NeuCard(
              borderRadius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  // Left side: Icon + Big % + Subtitle + Progress bar
                  Expanded(
                    flex: 12,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              isConn && _conn.pcIsCharging
                                  ? Icons.battery_charging_full_rounded
                                  : Icons.battery_std_rounded,
                              color: Colors.white,
                              size: 40,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    battText,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 27,
                                      fontWeight: FontWeight.w700,
                                      height: 1.05,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    battSub,
                                    style: const TextStyle(
                                      color: NeuColors.textSecondary,
                                      fontSize: 11,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        NeuProgressBar(
                          value: hasBatt ? (battPct / 100.0) : (isConn ? 1.0 : 0.0),
                          height: 8,
                        ),
                      ],
                    ),
                  ),

                  Container(
                    width: 1,
                    height: 76,
                    margin: const EdgeInsets.symmetric(horizontal: 14),
                    color: Colors.white.withValues(alpha: 0.12),
                  ),

                  // Right side: Battery Health & Power Source
                  Expanded(
                    flex: 8,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.favorite_rounded, color: Colors.white, size: 15),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  healthText,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Text(
                                  'Battery Health',
                                  style: TextStyle(
                                    color: NeuColors.textSecondary,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Icon(Icons.power_rounded, color: Colors.white, size: 15),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sourceText,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Text(
                                  'Power Source',
                                  style: TextStyle(
                                    color: NeuColors.textSecondary,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 4. SYSTEM VOLUME & SLEEP/POWER SPLIT ROW
          NeuEntrance(
            delayMs: 120,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Left Card: System Volume + Live Slider
                  Expanded(
                    flex: 10,
                    child: NeuCard(
                      borderRadius: 22,
                      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(
                                isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                color: Colors.white,
                                size: 28,
                              ),
                              const SizedBox(width: 10),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isConn ? '$displayVol%' : '--%',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                      height: 1.05,
                                    ),
                                  ),
                                  const Text(
                                    'System Volume',
                                    style: TextStyle(
                                      color: NeuColors.textSecondary,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(
                                child: NeuSlider(
                                  value: displayVol.toDouble(),
                                  min: 0,
                                  max: 100,
                                  onChanged: (val) {
                                    setState(() => _draggingVolume = val);
                                  },
                                  onChangeEnd: (val) {
                                    final int pct = val.round();
                                    setState(() => _draggingVolume = null);
                                    if (_conn.isConnected) {
                                      _conn.setPcVolume(pct, mute: false);
                                    } else {
                                      _audio.setVolume(pct / 100.0);
                                    }
                                  },
                                ),
                              ),
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  if (_conn.isConnected) {
                                    _conn.setPcVolume(displayVol, mute: !isMuted);
                                  } else {
                                    _audio.toggleMute();
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Icon(
                                    isMuted ? Icons.volume_off : Icons.volume_down_rounded,
                                    color: NeuColors.textSecondary,
                                    size: 18,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: 12),

                  // Right Card: Sleep (Hold) | Power (More options)
                  Expanded(
                    flex: 10,
                    child: NeuCard(
                      borderRadius: 22,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                      child: Row(
                        children: [
                          // Left Half: Hold to Sleep
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onLongPressStart: (_) => _startHoldToSleep(),
                              onLongPressEnd: (_) => _cancelHoldToSleep(),
                              onLongPressCancel: _cancelHoldToSleep,
                              onTap: () => _showToast('Hold "Sleep" to put PC to sleep'),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      if (_isHoldingSleep)
                                        SizedBox(
                                          width: 34,
                                          height: 34,
                                          child: CircularProgressIndicator(
                                            value: _sleepHoldProgress.clamp(0.0, 1.0),
                                            strokeWidth: 2.2,
                                            color: Colors.white,
                                            backgroundColor: Colors.white.withValues(alpha: 0.14),
                                          ),
                                        ),
                                      const Icon(Icons.nightlight_round, color: Colors.white, size: 22),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Sleep',
                                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                  const Text(
                                    'Hold to sleep',
                                    style: TextStyle(color: NeuColors.textSecondary, fontSize: 9.5),
                                  ),
                                  const SizedBox(height: 5),
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: _isHoldingSleep ? Colors.white : NeuColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          Container(
                            width: 1,
                            height: 68,
                            color: Colors.white.withValues(alpha: 0.12),
                          ),

                          // Right Half: Power More Options
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _openPowerOptionsSheet,
                              child: const Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.power_settings_new_rounded, color: Colors.white, size: 22),
                                  SizedBox(height: 6),
                                  Text(
                                    'Power',
                                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    'More options',
                                    style: TextStyle(color: NeuColors.textSecondary, fontSize: 9.5),
                                  ),
                                  SizedBox(height: 3),
                                  Icon(Icons.keyboard_arrow_down_rounded, color: NeuColors.textSecondary, size: 15),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 5. LAPTOP AUDIO SHARE BAR
          NeuEntrance(
            delayMs: 160,
            child: NeuCard(
              borderRadius: 22,
              highlighted: isAudioStreaming,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => _openScreen(const AudioControllerScreen()),
                    child: NeuWaveformIcon(active: isAudioStreaming, size: 26),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => _openScreen(const AudioControllerScreen()),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Laptop Audio Share',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isAudioStreaming
                                ? (_audio.socketConnected ? 'Streaming 48kHz PCM live' : 'Connecting audio relay...')
                                : 'Stream laptop audio to your phone',
                            style: const TextStyle(
                              color: NeuColors.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  NeuButton(
                    borderRadius: 20,
                    highlighted: isAudioStreaming,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                    onTap: () {
                      if (isAudioStreaming) {
                        _audio.stopStream();
                      } else {
                        _audio.startStream();
                      }
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isAudioStreaming ? Icons.stop_rounded : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isAudioStreaming ? 'Stop' : 'Start',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 6. CONTROLLER MODES 3x2 GRID CARD
          NeuEntrance(
            delayMs: 200,
            child: NeuCard(
              borderRadius: 24,
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Controller Modes',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Row(
                          children: const [
                            Text(
                              '6 Modes',
                              style: TextStyle(
                                color: NeuColors.textSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            SizedBox(width: 2),
                            Icon(Icons.chevron_right_rounded, color: NeuColors.textSecondary, size: 16),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Row 1 of 3x2 Grid
                  Row(
                    children: [
                      Expanded(
                        child: _buildModeGridTile(
                          title: 'Audio\nController',
                          customIcon: NeuWaveformIcon(active: isAudioStreaming, size: 22),
                          onTap: () => _openScreen(const AudioControllerScreen()),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildModeGridTile(
                          title: 'External\nMonitor',
                          icon: Icons.desktop_windows_outlined,
                          onTap: () => _openScreen(const DualMonitorScreen()),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildModeGridTile(
                          title: 'Console\nGamepad',
                          icon: Icons.sports_esports_rounded,
                          onTap: () => _openScreen(const GameConsoleScreen()),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),

                  // Row 2 of 3x2 Grid
                  Row(
                    children: [
                      Expanded(
                        child: _buildModeGridTile(
                          title: 'Racing\nCockpit',
                          icon: Icons.motion_photos_on_rounded,
                          onTap: () => _openScreen(const CarRacingScreen()),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildModeGridTile(
                          title: 'Trackpad &\nKeyboard',
                          icon: Icons.mouse_rounded,
                          onTap: () => _openScreen(const _NeuWrapperScreen(
                            title: 'Trackpad & Keyboard',
                            child: TrackpadScreen(),
                          )),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildModeGridTile(
                          title: 'Media\nRemote',
                          icon: Icons.video_collection_rounded,
                          onTap: () => _openScreen(const _NeuWrapperScreen(
                            title: 'Media Remote',
                            child: MediaScreen(),
                          )),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeGridTile({
    required String title,
    IconData? icon,
    Widget? customIcon,
    required VoidCallback onTap,
  }) {
    return NeuButton(
      borderRadius: 16,
      height: 86,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          customIcon ?? Icon(icon, color: Colors.white, size: 22),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // TAB 1: SETTINGS & CONNECTION HUB (INLINE DARK NEUMORPHIC SETTINGS)
  // ===========================================================================
  Widget _buildSettingsTab(BuildContext context) {
    final bool isConn = _conn.isConnected;
    final bool isConnecting = _conn.state == ConnectionStateEnum.connecting;
    final bool isVirt = _audio.isVirtualSpeakerDefault;

    return SingleChildScrollView(
      key: const PageStorageKey('tab_settings_scroll'),
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 104),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Connection & Settings Header Card
          NeuEntrance(
            delayMs: 0,
            child: NeuCard(
              borderRadius: 24,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  NeuWell(
                    borderRadius: 14,
                    padding: const EdgeInsets.all(10),
                    lit: isConn,
                    child: Icon(
                      isConn ? Icons.link_rounded : Icons.tune_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isConn ? 'Connected to ${_conn.pcHostname}' : 'Settings & Connection',
                          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isConn
                              ? '${_conn.address}  •  ${_conn.latencyMs}ms Ping'
                              : (isConnecting
                                  ? 'Linking to ${_conn.address}...'
                                  : 'Connection modes, IP setup & controls tuning'),
                          style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  if (isConn)
                    NeuButton(
                      borderRadius: 14,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      onTap: () {
                        _conn.disconnect();
                        _showToast('Disconnected from PC');
                      },
                      child: const Text(
                        'Disconnect',
                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
            ),
          ),

          if (isConnecting) ...[
            const SizedBox(height: 12),
            NeuCard(
              borderRadius: 18,
              highlighted: true,
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Linking to ${_conn.address}...',
                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  NeuButton(
                    borderRadius: 12,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    onTap: () => _conn.disconnect(),
                    child: const Text('Cancel', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],

          // Auto-Discovered PC Banner
          if (_conn.hasDiscoveredServer && _conn.discoveredAddress != null) ...[
            const SizedBox(height: 12),
            NeuEntrance(
              delayMs: 30,
              child: NeuCard(
                borderRadius: 20,
                highlighted: true,
                padding: const EdgeInsets.all(15),
                child: Row(
                  children: [
                    const Icon(Icons.wifi_tethering_rounded, color: Colors.white, size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _conn.discoveredHostname ?? 'Windows PC Found',
                            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_conn.discoveredAddress}  •  Auto-discovered on Wi-Fi',
                            style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    NeuButton(
                      borderRadius: 14,
                      highlighted: true,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      onTap: () {
                        _manualIpCtrl.text = _conn.discoveredAddress!;
                        _conn.connect(_conn.discoveredAddress!);
                        _selectNavTab(0);
                      },
                      child: const Text('Connect', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Connection Modes Header + Scan Action
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Connection Modes',
                  style: TextStyle(color: NeuColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _conn.sendDiscoveryProbe();
                    _showToast('Scanning local Wi-Fi for PC server...');
                  },
                  child: const Row(
                    children: [
                      Icon(Icons.refresh_rounded, color: Colors.white, size: 15),
                      SizedBox(width: 4),
                      Text('Scan Wi-Fi', style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          _buildConnectPresetTile(
            icon: Icons.usb_rounded,
            title: 'USB Cable (ADB Reverse)',
            subtitle: '127.0.0.1:8889  •  Sub-millisecond (<0.5ms)',
            onTap: () {
              _manualIpCtrl.text = '127.0.0.1:8889';
              _conn.connect('127.0.0.1:8889');
              _selectNavTab(0);
            },
          ),
          const SizedBox(height: 10),

          _buildConnectPresetTile(
            icon: Icons.wifi_rounded,
            title: _conn.hasDiscoveredServer ? 'Local Wi-Fi (Found PC)' : 'Local Wi-Fi Network',
            subtitle: _conn.hasDiscoveredServer
                ? '${_conn.discoveredAddress}  •  Tap to connect'
                : 'Scan local network for KernalLink server',
            onTap: () {
              _conn.sendDiscoveryProbe();
              if (_conn.hasDiscoveredServer && _conn.discoveredAddress != null) {
                _manualIpCtrl.text = _conn.discoveredAddress!;
                _conn.connect(_conn.discoveredAddress!);
                _selectNavTab(0);
              } else {
                _showToast('Scanning Wi-Fi... Ensure PC & phone share the same network.');
              }
            },
          ),
          const SizedBox(height: 10),

          _buildConnectPresetTile(
            icon: Icons.cable_rounded,
            title: 'USB Tethering (RNDIS)',
            subtitle: '192.168.42.129:8889  •  Direct USB hotspot',
            onTap: () {
              _manualIpCtrl.text = '192.168.42.129:8889';
              _conn.connect('192.168.42.129:8889');
              _selectNavTab(0);
            },
          ),

          const SizedBox(height: 12),

          // Manual PC IP Address Input Card
          NeuEntrance(
            delayMs: 60,
            child: NeuCard(
              borderRadius: 20,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Manual PC IP Address',
                    style: TextStyle(color: NeuColors.textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: NeuWell(
                          borderRadius: 14,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                          child: TextField(
                            controller: _manualIpCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                            decoration: const InputDecoration(
                              hintText: '192.168.1.x:8889',
                              hintStyle: TextStyle(color: NeuColors.textMuted, fontSize: 13),
                              border: InputBorder.none,
                              isDense: true,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      NeuButton(
                        borderRadius: 14,
                        highlighted: true,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        onTap: () {
                          if (_manualIpCtrl.text.trim().isNotEmpty) {
                            _conn.connect(_manualIpCtrl.text.trim());
                            _selectNavTab(0);
                          }
                        },
                        child: const Text(
                          'Connect',
                          style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Connection Notice Card (when disconnected with error notice)
          if (_conn.lastError != null && !isConn) ...[
            const SizedBox(height: 12),
            NeuCard(
              borderRadius: 18,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.info_outline_rounded, color: Colors.white, size: 16),
                      SizedBox(width: 8),
                      Text(
                        'Connection Notice',
                        style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _conn.lastError!,
                    style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11, height: 1.35),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Controls Tuning Card
          NeuEntrance(
            delayMs: 100,
            child: NeuCard(
              borderRadius: 22,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Controls Tuning',
                    style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Motion Sensitivity', style: TextStyle(color: NeuColors.textSecondary, fontSize: 12)),
                      Text(
                        '${_conn.sensitivity.toStringAsFixed(1)}x',
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  NeuSlider(
                    value: _conn.sensitivity,
                    min: 0.2,
                    max: 3.0,
                    divisions: 28,
                    onChanged: (v) {
                      setState(() => _conn.sensitivity = v);
                    },
                    onChangeEnd: (_) => _conn.saveSettings(),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Joystick Deadzone', style: TextStyle(color: NeuColors.textSecondary, fontSize: 12)),
                      Text(
                        '${(_conn.deadzone * 100).toInt()}%',
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  NeuSlider(
                    value: _conn.deadzone,
                    min: 0.0,
                    max: 0.3,
                    divisions: 30,
                    onChanged: (v) {
                      setState(() => _conn.deadzone = v);
                    },
                    onChangeEnd: (_) => _conn.saveSettings(),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Auto-Connect Toggle Card
          NeuEntrance(
            delayMs: 140,
            child: NeuCard(
              borderRadius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Auto-Connect on Launch',
                          style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Silently connect in background while opening Menu',
                          style: TextStyle(color: NeuColors.textSecondary, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _conn.autoConnect,
                    activeThumbColor: Colors.black,
                    activeTrackColor: Colors.white,
                    inactiveThumbColor: NeuColors.textSecondary,
                    inactiveTrackColor: const Color(0xFF1A1A20),
                    onChanged: (val) {
                      HapticFeedback.selectionClick();
                      setState(() => _conn.autoConnect = val);
                      _conn.saveSettings();
                    },
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Windows Output Routing Quick Card
          NeuEntrance(
            delayMs: 180,
            child: NeuCard(
              borderRadius: 22,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PC Audio Output Device',
                    style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _conn.isConnected ? _audio.activePcDevice : 'Connect to switch PC audio device',
                    style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11.5),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: NeuButton(
                          borderRadius: 14,
                          highlighted: isVirt,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          onTap: () {
                            if (!_conn.isConnected) {
                              _showToast('Connect to PC first');
                              return;
                            }
                            _audio.switchPcAudioDevice('virtual');
                          },
                          child: const Center(
                            child: Text(
                              'Virtual Speaker',
                              style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: NeuButton(
                          borderRadius: 14,
                          highlighted: !isVirt && _conn.isConnected,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          onTap: () {
                            if (!_conn.isConnected) {
                              _showToast('Connect to PC first');
                              return;
                            }
                            _audio.switchPcAudioDevice('speakers');
                          },
                          child: const Center(
                            child: Text(
                              'Laptop Speakers',
                              style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // System Info Card
          NeuEntrance(
            delayMs: 220,
            child: NeuCard(
              borderRadius: 22,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'System Ports & Status',
                    style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Target Address: ${_conn.address}\nControl: TCP 8889 · Discovery: UDP 8890 · Audio: TCP 8891',
                    style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectPresetTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return NeuButton(
      borderRadius: 20,
      padding: const EdgeInsets.all(15),
      onTap: onTap,
      child: Row(
        children: [
          NeuWell(
            borderRadius: 12,
            padding: const EdgeInsets.all(10),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(subtitle, style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: NeuColors.textSecondary, size: 20),
        ],
      ),
    );
  }

  // ===========================================================================
  // FLOATING BOTTOM NAVIGATION BAR:
  // Option 1: Unified Glass Dock with Hairline Dividers & Fluid Pill Slide
  // [Menu (Left)]  |  Connect (Center, No Circle)  |  [Settings (Right)]
  // ===========================================================================
  Widget _buildFloatingBottomNav() {
    final bool isConn = _conn.isConnected;
    final bool isConnecting = _conn.state == ConnectionStateEnum.connecting;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: NeuCard(
        borderRadius: 28,
        padding: const EdgeInsets.all(6),
        child: AnimatedBuilder(
          animation: _pageController,
          builder: (context, _) {
            double page = _activeNavIndex.toDouble();
            if (_pageController.hasClients &&
                _pageController.position.hasContentDimensions &&
                _pageController.page != null) {
              page = _pageController.page!.clamp(0.0, 1.0);
            }

            return LayoutBuilder(
              builder: (context, constraints) {
                final double totalW = constraints.maxWidth;
                // Two vertical divider slots (each 1px divider + 6px horizontal margin each side = 13px)
                const double dividerSlotW = 13.0;
                final double flexW = (totalW - dividerSlotW * 2).clamp(0.0, double.infinity);
                final double tabW = flexW * (9.0 / 29.0);
                final double rightStart = totalW - tabW;

                // Subtle fluid stretch while gliding across the dock
                final double stretch = math.sin(page * math.pi) * 20.0;
                final double pillW = tabW + stretch;
                final double pillLeft = (rightStart * page - stretch * 0.5)
                    .clamp(0.0, (totalW - pillW).clamp(0.0, totalW));

                return SizedBox(
                  height: 50,
                  child: Stack(
                    children: [
                      // Fluid gliding obsidian glass capsule behind Menu <-> Settings
                      Positioned(
                        left: pillLeft,
                        top: 0,
                        bottom: 0,
                        width: pillW,
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              gradient: const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0xFF282832),
                                  Color(0xFF141419),
                                  Color(0xFF1E1E24),
                                ],
                              ),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.28),
                                width: 1.0,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Foreground dock items
                      Row(
                        children: [
                          Expanded(
                            flex: 9,
                            child: _buildNavItem(
                              index: 0,
                              icon: Icons.apps_rounded,
                              label: 'Menu',
                              activeStrength: (1.0 - page).clamp(0.0, 1.0),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 22,
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                          Expanded(
                            flex: 11,
                            child: _buildCenterConnectAction(
                              isConn: isConn,
                              isConnecting: isConnecting,
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 22,
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                          Expanded(
                            flex: 9,
                            child: _buildNavItem(
                              index: 1,
                              icon: Icons.settings_rounded,
                              label: 'Settings',
                              activeStrength: page.clamp(0.0, 1.0),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildCenterConnectAction({
    required bool isConn,
    required bool isConnecting,
  }) {
    final bool lit = isConn || isConnecting;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _connectPressed = true),
      onTapUp: (_) => setState(() => _connectPressed = false),
      onTapCancel: () => setState(() => _connectPressed = false),
      onTap: _onQuickConnectPressed,
      onLongPress: () => _selectNavTab(1),
      child: AnimatedScale(
        scale: _connectPressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: Container(
          color: Colors.transparent,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isConnecting
                          ? Icons.wifi_tethering_rounded
                          : Icons.power_rounded,
                      color: lit ? Colors.white : Colors.white.withValues(alpha: 0.85),
                      size: 17,
                      shadows: lit
                          ? [
                              Shadow(
                                color: Colors.white.withValues(alpha: 0.55),
                                blurRadius: 8,
                              ),
                            ]
                          : null,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isConnecting ? 'Linking...' : 'Connect',
                      style: TextStyle(
                        color: lit ? Colors.white : Colors.white.withValues(alpha: 0.88),
                        fontSize: 12.5,
                        fontWeight: lit ? FontWeight.w800 : FontWeight.w700,
                        letterSpacing: 0.3,
                        shadows: lit
                            ? [
                                Shadow(
                                  color: Colors.white.withValues(alpha: 0.45),
                                  blurRadius: 8,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  ],
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  margin: const EdgeInsets.only(top: 4),
                  height: 2,
                  width: isConn ? 24 : (isConnecting ? 14 : 0),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    color: Colors.white,
                    boxShadow: lit
                        ? [
                            BoxShadow(
                              color: Colors.white.withValues(alpha: 0.75),
                              blurRadius: 6,
                            ),
                          ]
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem({
    required int index,
    required IconData icon,
    required String label,
    required double activeStrength,
  }) {
    final Color fgColor = Color.lerp(
      NeuColors.textSecondary,
      Colors.white,
      activeStrength,
    )!;
    final double scale = 0.96 + (0.04 * activeStrength);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectNavTab(index),
      child: Center(
        child: Transform.scale(
          scale: scale,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: fgColor, size: 19),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    color: fgColor,
                    fontSize: 10.5,
                    fontWeight: activeStrength > 0.5 ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: NeuBackground(
        child: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              // Fluid swipeable PageView between Menu (Left) & Settings (Right)
              Positioned.fill(
                child: PageView(
                  controller: _pageController,
                  physics: const BouncingScrollPhysics(),
                  onPageChanged: (index) {
                    if (_activeNavIndex != index) {
                      HapticFeedback.selectionClick();
                      setState(() => _activeNavIndex = index);
                      if (index == 1) {
                        _conn.sendDiscoveryProbe();
                      }
                    }
                  },
                  children: [
                    _buildMenuTab(context),
                    _buildSettingsTab(context),
                  ],
                ),
              ),

              // Floating Bottom Navigation Dock
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: _buildFloatingBottomNav(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dark Neumorphic scaffold wrapper for Trackpad & Media screens
class _NeuWrapperScreen extends StatelessWidget {
  final String title;
  final Widget child;

  const _NeuWrapperScreen({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: NeuBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                child: NeuCard(
                  borderRadius: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      NeuButton(
                        borderRadius: 14,
                        padding: const EdgeInsets.all(8),
                        onTap: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 18),
                      ),
                      Expanded(
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                      const SizedBox(width: 36),
                    ],
                  ),
                ),
              ),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}
