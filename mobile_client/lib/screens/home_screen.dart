import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/connection_service.dart';
import '../services/audio_service.dart';
import '../services/clipboard_sync_service.dart';
import '../widgets/neumorphic.dart';
import 'audio_controller_screen.dart';
import 'car_racing_screen.dart';
import 'dual_monitor_screen.dart';
import 'file_transfer_screen.dart';
import 'game_console_screen.dart';
import 'media_screen.dart';
import 'trackpad_screen.dart';
import 'truck_controller_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  final ConnectionService _conn = ConnectionService();
  final AudioRelayService _audio = AudioRelayService();
  final ClipboardSyncService _clip = ClipboardSyncService();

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
  Timer? _autoReconnectTimer;
  double _sleepHoldProgress = 0.0;
  bool _isHoldingSleep = false;

  // Local slider drag overrides + throttle timestamps for live simultaneous sync
  double? _draggingVolume;
  double? _draggingBrightness;
  DateTime _lastVolSendTime = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastBriSendTime = DateTime.fromMillisecondsSinceEpoch(0);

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
    _clip.ensureInitialized();
    _clip.addListener(_onServiceUpdated);

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.35, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _pageController = PageController(initialPage: _activeNavIndex);

    _conn.sendDiscoveryProbe();
    _autoReconnectTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      if (!_conn.isConnected &&
          _conn.state == ConnectionStateEnum.disconnected &&
          _conn.autoConnect &&
          !_conn.userPausedAutoConnect) {
        _conn.ensureConnected();
      }
    });
  }

  @override
  void dispose() {
    _sleepHoldTimer?.cancel();
    _autoReconnectTimer?.cancel();
    _audio.removeListener(_onServiceUpdated);
    _conn.removeListener(_onServiceUpdated);
    _clip.removeListener(_onServiceUpdated);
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
                        icon: _conn.isPcSleeping ? Icons.wb_sunny_outlined : Icons.bedtime_outlined,
                        label: _conn.isPcSleeping ? 'Wake PC' : 'Sleep PC',
                        action: _conn.isPcSleeping ? 'wake' : 'sleep',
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
        if (action == 'wake') {
          _conn.wakePc();
          _showToast('Sending wake signal to ${_conn.pcHostname}...');
          return;
        }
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
            : (_conn.autoConnect
                ? 'Searching for running PC  •  ${_conn.address}'
                : '${_conn.address}  •  Tap to connect'));
    final String pingValue = isConn
        ? (isUsb ? '<1 ms' : '${_conn.latencyMs} ms')
        : '-- ms';

    final bool isSleeping = _conn.isPcSleeping;

    // Battery & Power telemetry (Battery Health removed per clean layout)
    final bool hasBatt = isConn && _conn.pcHasBattery && _conn.pcBatteryPct != null;
    final int battPct = hasBatt ? _conn.pcBatteryPct! : 0;
    final String battText = hasBatt ? '$battPct%' : (isConn ? 'AC' : '--%');
    final String battSub = isSleeping
        ? 'PC Asleep • Standby'
        : (!isConn
            ? 'Offline • Standby'
            : (hasBatt
                ? '${_conn.pcIsCharging ? "Charging" : "On Battery"}  •  ${_conn.pcAcPower ? "AC Power" : "Battery"}'
                : 'Desktop  •  AC Power'));
    final String sourceText = isSleeping
        ? 'Sleep'
        : (isConn ? (_conn.pcAcPower ? 'AC Power' : 'Battery') : 'Standby');

    // System Volume & Display Brightness telemetry
    final int displayVol = _draggingVolume?.round() ?? _conn.pcVolume;
    final bool isMuted = _conn.pcMuted;
    final int displayBrightness = (_draggingBrightness?.round() ?? _conn.pcBrightness).clamp(0, 100);

    // Audio Controller grid icon state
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

          // 3. CLEAN BATTERY & POWER TELEMETRY CARD (No Battery Health)
          NeuEntrance(
            delayMs: 80,
            child: NeuCard(
              borderRadius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        isConn && _conn.pcIsCharging
                            ? Icons.battery_charging_full_rounded
                            : Icons.battery_std_rounded,
                        color: Colors.white,
                        size: 36,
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
                                fontSize: 25,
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
                      const SizedBox(width: 10),
                      NeuWell(
                        borderRadius: 16,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.power_rounded, color: Colors.white, size: 15),
                            const SizedBox(width: 7),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sourceText,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Text(
                                  'Power Source',
                                  style: TextStyle(
                                    color: NeuColors.textSecondary,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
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
          ),

          const SizedBox(height: 12),

          // 4. SYSTEM VOLUME & BRIGHTNESS SPLIT ROW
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
                                size: 26,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isConn ? '$displayVol%' : '--%',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 19,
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
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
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
                                    final int prevPct = (_draggingVolume ?? _conn.pcVolume).round();
                                    final int nextPct = val.round();
                                    setState(() => _draggingVolume = val);
                                    final now = DateTime.now();
                                    if (_conn.isConnected &&
                                        nextPct != prevPct &&
                                        now.difference(_lastVolSendTime).inMilliseconds >= 50) {
                                      _lastVolSendTime = now;
                                      _conn.setPcVolume(nextPct, mute: false);
                                    }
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

                  // Right Card: Display Brightness + Live Slider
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
                              const Icon(
                                Icons.brightness_6_rounded,
                                color: Colors.white,
                                size: 25,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isConn ? '$displayBrightness%' : '--%',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 19,
                                        fontWeight: FontWeight.w700,
                                        height: 1.05,
                                      ),
                                    ),
                                    const Text(
                                      'Brightness',
                                      style: TextStyle(
                                        color: NeuColors.textSecondary,
                                        fontSize: 10.5,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(
                                child: NeuSlider(
                                  value: displayBrightness.toDouble(),
                                  min: 0,
                                  max: 100,
                                  onChanged: (val) {
                                    final int prevPct = (_draggingBrightness ?? _conn.pcBrightness).round();
                                    final int nextPct = val.round();
                                    setState(() => _draggingBrightness = val);
                                    final now = DateTime.now();
                                    if (_conn.isConnected &&
                                        nextPct != prevPct &&
                                        now.difference(_lastBriSendTime).inMilliseconds >= 45) {
                                      _lastBriSendTime = now;
                                      _conn.setPcBrightness(nextPct);
                                    }
                                  },
                                  onChangeEnd: (val) {
                                    final int pct = val.round();
                                    setState(() => _draggingBrightness = null);
                                    if (_conn.isConnected) {
                                      _conn.setPcBrightness(pct);
                                    } else {
                                      _showToast('Connect to PC to adjust brightness');
                                    }
                                  },
                                ),
                              ),
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  if (_conn.isConnected) {
                                    final int next = displayBrightness < 50
                                        ? 80
                                        : (displayBrightness < 95 ? 100 : 30);
                                    _conn.setPcBrightness(next);
                                    _showToast('Brightness set to $next%');
                                  } else {
                                    _showToast('Connect to PC to adjust brightness');
                                  }
                                },
                                child: const Padding(
                                  padding: EdgeInsets.only(right: 4),
                                  child: Icon(
                                    Icons.wb_sunny_outlined,
                                    color: NeuColors.textSecondary,
                                    size: 17,
                                  ),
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
            ),
          ),

          const SizedBox(height: 12),

          // 5. SMART SLEEP / WAKE UP + POWER ACTION STRIP
          NeuEntrance(
            delayMs: 160,
            child: NeuCard(
              borderRadius: 22,
              highlighted: isSleeping,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
              child: Row(
                children: [
                  // Left Half: Hold to Sleep -> switches to Tap to Wake Up when asleep (long-press resets)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPressStart: isSleeping ? null : (_) => _startHoldToSleep(),
                      onLongPressEnd: isSleeping ? null : (_) => _cancelHoldToSleep(),
                      onLongPressCancel: isSleeping ? null : _cancelHoldToSleep,
                      onLongPress: isSleeping
                          ? () {
                              HapticFeedback.selectionClick();
                              _conn.clearSleepFlag();
                              _showToast('Reset to Sleep mode');
                            }
                          : null,
                      onTap: () {
                        if (isSleeping) {
                          HapticFeedback.mediumImpact();
                          _conn.wakePc();
                          _showToast('Sending wake signal to ${_conn.pcHostname}...');
                        } else {
                          _showToast('Hold "Sleep" to put PC to sleep');
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              alignment: Alignment.center,
                              children: [
                                if (_isHoldingSleep && !isSleeping)
                                  SizedBox(
                                    width: 32,
                                    height: 32,
                                    child: CircularProgressIndicator(
                                      value: _sleepHoldProgress.clamp(0.0, 1.0),
                                      strokeWidth: 2.2,
                                      color: Colors.white,
                                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                                    ),
                                  ),
                                if (isSleeping)
                                  Container(
                                    padding: const EdgeInsets.all(4.5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFDCDCE4),
                                      borderRadius: BorderRadius.circular(7),
                                    ),
                                    child: const Icon(
                                      Icons.wb_sunny_rounded,
                                      color: Color(0xFF09090B),
                                      size: 15,
                                    ),
                                  )
                                else
                                  const Icon(Icons.nightlight_round, color: Colors.white, size: 21),
                              ],
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  isSleeping ? 'Wake Up' : 'Sleep',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  isSleeping ? 'Tap to wake PC' : 'Hold to sleep',
                                  style: const TextStyle(
                                    color: NeuColors.textSecondary,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  Container(
                    width: 1,
                    height: 38,
                    color: Colors.white.withValues(alpha: 0.12),
                  ),

                  // Right Half: Power More Options
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _openPowerOptionsSheet,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.power_settings_new_rounded, color: Colors.white, size: 21),
                            SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Power',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  'More options',
                                  style: TextStyle(
                                    color: NeuColors.textSecondary,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 6. CONTROLLER MODES 3x2 GRID CARD (Audio stays inside Modes)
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
                              '8 Modes',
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
                  const SizedBox(height: 10),
                  NeuButton(
                    borderRadius: 16,
                    height: 62,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    onTap: () => _openScreen(const TruckControllerScreen()),
                    child: Row(
                      children: const [
                        Icon(Icons.local_shipping_rounded, color: Colors.white, size: 22),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'ETS2 TruckPad',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Truck Cockpit, 12-Speed Shifter, Pedals & CB Radio',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: NeuColors.textSecondary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: NeuColors.textSecondary, size: 18),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  NeuButton(
                    borderRadius: 16,
                    height: 62,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    onTap: () => _openScreen(const FileTransferScreen()),
                    child: Row(
                      children: const [
                        Icon(Icons.folder_shared_rounded, color: Colors.white, size: 22),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'File Share',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Two-Way Shared Folder · Documents & Heavy Files',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: NeuColors.textSecondary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: NeuColors.textSecondary, size: 18),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 7. TWO-WAY CLIPBOARD SYNC STRIP (Phone <-> PC)
          NeuEntrance(
            delayMs: 240,
            child: _buildClipboardQuickCard(isConn),
          ),
        ],
      ),
    );
  }

  Widget _buildClipboardQuickCard(bool isConn) {
    final enabled = _conn.clipboardSyncEnabled;
    final history = _clip.history;
    final previewItems = history.take(3).toList(growable: false);

    return NeuCard(
      borderRadius: 22,
      highlighted: enabled && isConn,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NeuWell(
                borderRadius: 14,
                lit: enabled && isConn,
                padding: const EdgeInsets.all(9),
                child: Icon(
                  Icons.content_paste_go_rounded,
                  color: enabled ? Colors.white : NeuColors.textMuted,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Clipboard Sync',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          enabled
                              ? (isConn ? 'LIVE (${history.length})' : 'READY')
                              : 'OFF',
                          style: TextStyle(
                            color: enabled && isConn ? Colors.white : NeuColors.textMuted,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      enabled
                          ? (isConn
                              ? 'Sharing copy history between Phone & PC'
                              : 'Connect to PC to share copy history')
                          : 'Turn ON to share Phone & PC copy history',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: NeuColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: enabled,
                activeThumbColor: Colors.black,
                activeTrackColor: Colors.white,
                inactiveThumbColor: NeuColors.textSecondary,
                inactiveTrackColor: const Color(0xFF1A1A20),
                onChanged: (val) {
                  HapticFeedback.selectionClick();
                  _conn.setClipboardSyncEnabled(val);
                  if (val && isConn) {
                    _conn.requestClipboardHistory();
                  }
                },
              ),
            ],
          ),
          if (enabled) ...[
            const SizedBox(height: 10),
            if (previewItems.isNotEmpty)
              Column(
                children: previewItems.map((entry) {
                  final snippet = entry.text.replaceAll(RegExp(r'\s+'), ' ').trim();
                  final tag = entry.source == 'phone' ? 'PHONE' : 'PC';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: NeuButton(
                      borderRadius: 12,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      onTap: () async {
                        HapticFeedback.selectionClick();
                        await _clip.selectAndSyncHistoryItem(entry);
                        if (mounted) {
                          _showToast('Copied to Phone & PC clipboard');
                        }
                      },
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tag,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              snippet,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.copy_rounded, color: NeuColors.textSecondary, size: 14),
                        ],
                      ),
                    ),
                  );
                }).toList(growable: false),
              ),
            Row(
              children: [
                Expanded(
                  child: NeuButton(
                    borderRadius: 12,
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      if (isConn) {
                        _conn.requestClipboardHistory();
                      }
                      _showClipboardHistorySheet();
                    },
                    child: Text(
                      'Copy History (${history.length})',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                NeuButton(
                  borderRadius: 12,
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  onTap: !isConn
                      ? null
                      : () async {
                          HapticFeedback.selectionClick();
                          final pushed = await _clip.checkAndSyncLocalToPc(force: true);
                          _conn.requestClipboardHistory();
                          if (!mounted) return;
                          _showToast(
                            pushed != null && pushed.isNotEmpty
                                ? 'Synced clipboard & history with ${_conn.pcHostname}'
                                : 'Synced PC clipboard history',
                          );
                        },
                  child: Text(
                    'Sync Now',
                    style: TextStyle(
                      color: !isConn ? NeuColors.textMuted : Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _showClipboardHistorySheet() {
    final quickPasteCtrl = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: AnimatedBuilder(
            animation: Listenable.merge([_clip, _conn]),
            builder: (context, _) {
              final items = _clip.history;
              final isConn = _conn.isConnected;
              return Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.78,
                ),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                decoration: const BoxDecoration(
                  color: Color(0xFF0A0A0D),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  border: Border(top: BorderSide(color: Color(0x26FFFFFF))),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Shared Clipboard History',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Tap any item to copy to Phone & PC',
                                style: TextStyle(color: NeuColors.textSecondary, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        NeuButton(
                          borderRadius: 10,
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onTap: items.isEmpty
                              ? null
                              : () {
                                  _conn.clearClipboardHistory();
                                },
                          child: Text(
                            'Clear',
                            style: TextStyle(
                              color: items.isEmpty ? NeuColors.textMuted : Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        NeuButton(
                          borderRadius: 10,
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onTap: !isConn ? null : () => _conn.requestClipboardHistory(),
                          child: Icon(
                            Icons.refresh_rounded,
                            color: isConn ? Colors.white : NeuColors.textMuted,
                            size: 16,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: NeuWell(
                            borderRadius: 12,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                            child: TextField(
                              controller: quickPasteCtrl,
                              style: const TextStyle(color: Colors.white, fontSize: 12.5),
                              decoration: const InputDecoration(
                                isDense: true,
                                border: InputBorder.none,
                                hintText: 'Paste from phone keyboard to PC clipboard...',
                                hintStyle: TextStyle(color: NeuColors.textMuted, fontSize: 11.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        NeuButton(
                          borderRadius: 12,
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          highlighted: isConn,
                          onTap: !isConn
                              ? null
                              : () async {
                                  final txt = quickPasteCtrl.text;
                                  if (txt.isEmpty) {
                                    await _clip.checkAndSyncLocalToPc(force: true);
                                  } else {
                                    await _clip.pushTextToPc(txt);
                                    quickPasteCtrl.clear();
                                  }
                                  if (mounted) {
                                    _showToast('Copied to Windows PC clipboard');
                                  }
                                },
                          child: Text(
                            'Send',
                            style: TextStyle(
                              color: isConn ? Colors.white : NeuColors.textMuted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  if (items.isEmpty)
                    NeuWell(
                      borderRadius: 16,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                      child: Text(
                        isConn
                            ? 'No copied items yet. Copy text on Phone or PC (Ctrl+C) to sync here.'
                            : 'Connect to your PC to load its Windows clipboard history.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: NeuColors.textSecondary, fontSize: 12),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final entry = items[idx];
                          final tag = entry.source == 'phone' ? 'PHONE' : 'PC';
                          return NeuButton(
                            borderRadius: 14,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              await _clip.selectAndSyncHistoryItem(entry);
                              if (ctx.mounted) Navigator.of(ctx).pop();
                              if (mounted) {
                                _showToast('Copied to Phone & PC clipboard');
                              }
                            },
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  margin: const EdgeInsets.only(top: 2),
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    tag,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    entry.text,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Icon(Icons.copy_rounded, color: NeuColors.textSecondary, size: 15),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        );
      },
    ).whenComplete(quickPasteCtrl.dispose);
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
                          'Connect automatically to running PC every time app opens',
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

          // Two-Way Clipboard Sync Card
          NeuEntrance(
            delayMs: 160,
            child: NeuCard(
              borderRadius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Two-Way Clipboard Sync',
                              style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Auto-sync copied text between Phone and Windows PC',
                              style: TextStyle(color: NeuColors.textSecondary, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _conn.clipboardSyncEnabled,
                        activeThumbColor: Colors.black,
                        activeTrackColor: Colors.white,
                        inactiveThumbColor: NeuColors.textSecondary,
                        inactiveTrackColor: const Color(0xFF1A1A20),
                        onChanged: (val) {
                          HapticFeedback.selectionClick();
                          _conn.setClipboardSyncEnabled(val);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: NeuButton(
                          borderRadius: 12,
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onTap: (!_conn.isConnected || !_conn.clipboardSyncEnabled)
                              ? null
                              : () async {
                                  HapticFeedback.selectionClick();
                                  final txt = await _clip.checkAndSyncLocalToPc(force: true);
                                  if (mounted) {
                                    _showToast(
                                      txt != null && txt.isNotEmpty
                                          ? 'Sent phone clipboard to PC'
                                          : 'Phone clipboard is empty',
                                    );
                                  }
                                },
                          child: Text(
                            'Push to PC',
                            style: TextStyle(
                              color: (!_conn.isConnected || !_conn.clipboardSyncEnabled)
                                  ? NeuColors.textMuted
                                  : Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: NeuButton(
                          borderRadius: 12,
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onTap: (!_conn.isConnected || !_conn.clipboardSyncEnabled)
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  _conn.requestPcClipboard();
                                  _showToast('Fetched PC clipboard');
                                },
                          child: Text(
                            'Pull from PC',
                            style: TextStyle(
                              color: (!_conn.isConnected || !_conn.clipboardSyncEnabled)
                                  ? NeuColors.textMuted
                                  : Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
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
                    !_conn.isConnected
                        ? 'Connect to PC to configure outputs'
                        : (_audio.isAudioModeEnabled || _conn.pcAudioModeEnabled)
                            ? _audio.activePcDevice
                            : 'Off — Turn on Audio Mode to manage outputs',
                    style: const TextStyle(color: NeuColors.textSecondary, fontSize: 11.5),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: NeuButton(
                          borderRadius: 14,
                          highlighted: isVirt && (_audio.isAudioModeEnabled || _conn.pcAudioModeEnabled),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          onTap: () {
                            if (!_conn.isConnected) {
                              _showToast('Connect to PC first');
                              return;
                            }
                            if (!_audio.isAudioModeEnabled && !_conn.pcAudioModeEnabled) {
                              _showToast('Turn on Audio Sharing in Audio Controller first');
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
                          highlighted: !isVirt && _conn.isConnected && (_audio.isAudioModeEnabled || _conn.pcAudioModeEnabled),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          onTap: () {
                            if (!_conn.isConnected) {
                              _showToast('Connect to PC first');
                              return;
                            }
                            if (!_audio.isAudioModeEnabled && !_conn.pcAudioModeEnabled) {
                              _showToast('Turn on Audio Sharing in Audio Controller first');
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
  // Model 5 — Split Adaptive Pills (Dual Floating Islands)
  // Left expanding [Menu / Settings] pill + detached [Connect] island
  // ===========================================================================
  Widget _buildFloatingBottomNav() {
    final bool isConn = _conn.isConnected;
    final bool isConnecting = _conn.state == ConnectionStateEnum.connecting;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
      child: Row(
        children: [
          // Left Island: Expanding Adaptive [Menu / Settings] Pill
          Expanded(
            child: Container(
              height: 54,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(27),
                color: const Color(0xEB101014),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.11),
                  width: 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.88),
                    offset: const Offset(0, 14),
                    blurRadius: 30,
                  ),
                ],
              ),
              child: AnimatedBuilder(
                animation: _pageController,
                builder: (context, _) {
                  double page = _activeNavIndex.toDouble();
                  if (_pageController.hasClients &&
                      _pageController.position.hasContentDimensions &&
                      _pageController.page != null) {
                    page = _pageController.page!.clamp(0.0, 1.0);
                  }

                  final double menuStrength = (1.0 - page).clamp(0.0, 1.0);
                  final double settingsStrength = page.clamp(0.0, 1.0);

                  return Row(
                    children: [
                      Expanded(
                        flex: (1000 + (550 * menuStrength)).round(),
                        child: _buildNavItem(
                          index: 0,
                          icon: Icons.apps_rounded,
                          label: 'Menu',
                          activeStrength: menuStrength,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        flex: (1000 + (550 * settingsStrength)).round(),
                        child: _buildNavItem(
                          index: 1,
                          icon: Icons.settings_rounded,
                          label: 'Settings',
                          activeStrength: settingsStrength,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),

          const SizedBox(width: 10),

          // Detached Right/Action Island: Connect Floating Capsule
          _buildDetachedConnectIsland(
            isConn: isConn,
            isConnecting: isConnecting,
          ),
        ],
      ),
    );
  }

  Widget _buildDetachedConnectIsland({
    required bool isConn,
    required bool isConnecting,
  }) {
    const Color textColor = Color(0xFFE8E8F0);
    final String label = isConn ? 'Connected' : (isConnecting ? 'Linking...' : 'Connect');

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _connectPressed = true),
      onTapUp: (_) => setState(() => _connectPressed = false),
      onTapCancel: () => setState(() => _connectPressed = false),
      onTap: _onQuickConnectPressed,
      onLongPress: () => _selectNavTab(1),
      child: AnimatedScale(
        scale: _connectPressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: AnimatedBuilder(
          animation: _pulseAnimation,
          builder: (context, child) {
            return AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(27),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isConn
                      ? const [Color(0xFF22222B), Color(0xFF111116)]
                      : const [Color(0xFF1B1B22), Color(0xFF0E0E12)],
                ),
                border: Border.all(
                  color: Colors.white.withValues(
                    alpha: isConn ? 0.28 : (isConnecting ? 0.36 : 0.15),
                  ),
                  width: 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.88),
                    offset: const Offset(0, 14),
                    blurRadius: 30,
                  ),
                  if (isConnecting)
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.18 * _pulseAnimation.value),
                      spreadRadius: 2.0 * _pulseAnimation.value,
                      blurRadius: 10,
                    ),
                ],
              ),
              child: child,
            );
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Invert only the connected symbol inside a soft-white mini badge so the button stays eye-friendly dark
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.all(isConn ? 3.0 : 0.0),
                decoration: BoxDecoration(
                  color: isConn ? const Color(0xFFDCDCE4) : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(
                  isConnecting
                      ? Icons.wifi_tethering_rounded
                      : Icons.power_rounded,
                  color: isConn ? const Color(0xFF09090B) : textColor,
                  size: isConn ? 13 : 17,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: isConn ? Colors.white : textColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ],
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
      const Color(0xFF6A6A76),
      Colors.white,
      activeStrength,
    )!;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectNavTab(index),
      child: Container(
        height: 44,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: activeStrength > 0.02
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0xFF25252D).withValues(alpha: activeStrength),
                    const Color(0xFF15151A).withValues(alpha: activeStrength),
                  ],
                )
              : null,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.20 * activeStrength),
            width: 1.0,
          ),
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: fgColor, size: 18),
                  ClipRect(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: activeStrength.clamp(0.0, 1.0),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Opacity(
                          opacity: activeStrength.clamp(0.0, 1.0),
                          child: Text(
                            label,
                            maxLines: 1,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.15,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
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
