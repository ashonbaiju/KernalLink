import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/connection_service.dart';
import '../services/truck_sound_service.dart';
import 'neumorphic.dart';
import 'truck_cockpit_widgets.dart';

enum XboxGearPaddleMode {
  rbLb('RB / LB', 'RB', 'LB'),
  forzaBx('B / X (Forza)', 'B', 'X'),
  arcadeYa('Y / A', 'Y', 'A');

  final String label;
  final String upButton;
  final String downButton;
  const XboxGearPaddleMode(this.label, this.upButton, this.downButton);

  XboxGearPaddleMode next() =>
      XboxGearPaddleMode.values[(index + 1) % XboxGearPaddleMode.values.length];
}

enum XboxDriveOutputMode {
  xboxOnly('XBOX 360'),
  hybrid('HYBRID'),
  pwmKeys('PWM KEYS');

  final String label;
  const XboxDriveOutputMode(this.label);

  XboxDriveOutputMode next() =>
      XboxDriveOutputMode.values[(index + 1) % XboxDriveOutputMode.values.length];
}

/// Universal Xbox Console Driving Cockpit matching TruckPad ergonomics and Home monochrome dark neumorphic UI.
class XboxDriveCockpit extends StatefulWidget {
  final ConnectionService conn;
  final int wheelMaxAngle;
  final int autoCenterSpring;
  final int deadzone;
  final double nonLinearity;
  final int brakeStrength;
  final bool tiltSteering;
  final bool snapCenterOnRelease;
  final ValueNotifier<double> tiltWheelAngle;
  final bool hapticsEnabled;
  final int hapticIntensity;
  final bool soundEnabled;
  final XboxGearPaddleMode paddleMode;
  final XboxDriveOutputMode outputMode;
  final VoidCallback onToggleTilt;
  final VoidCallback onRecenter;
  final VoidCallback onCyclePaddleMode;
  final VoidCallback onCycleOutputMode;
  final VoidCallback onOpenSettings;

  const XboxDriveCockpit({
    super.key,
    required this.conn,
    required this.wheelMaxAngle,
    required this.autoCenterSpring,
    required this.deadzone,
    required this.nonLinearity,
    required this.brakeStrength,
    required this.tiltSteering,
    this.snapCenterOnRelease = true,
    required this.tiltWheelAngle,
    required this.hapticsEnabled,
    required this.hapticIntensity,
    required this.soundEnabled,
    required this.paddleMode,
    required this.outputMode,
    required this.onToggleTilt,
    required this.onRecenter,
    required this.onCyclePaddleMode,
    required this.onCycleOutputMode,
    required this.onOpenSettings,
  });

  @override
  State<XboxDriveCockpit> createState() => XboxDriveCockpitState();
}

class XboxDriveCockpitState extends State<XboxDriveCockpit> {
  final TruckSoundService _sound = TruckSoundService.instance;
  final GlobalKey<TruckSteeringWheelState> _wheelKey = GlobalKey<TruckSteeringWheelState>();
  final ValueNotifier<Offset> _lookNotifier = ValueNotifier<Offset>(Offset.zero);

  double _steeringAngle = 0.0;
  double _steeringNorm = 0.0;
  double _gas = 0.0; // 0..100
  double _brake = 0.0; // 0..100 (effective after strength scale)
  double _lookX = 0.0;
  double _lookY = 0.0;
  int _gear = 0; // -1 = R, 0 = N, 1..8

  bool _handbrakeLocked = false;
  bool _hornHeld = false;
  final Set<String> _heldButtons = <String>{};
  final Set<String> _pulseButtons = <String>{};

  int _reportsThisSec = 0;
  int _reportRateHz = 0;
  int _lastAxisSendMs = 0;
  int _pwmTick = 0;
  bool _pwmGasKeyDown = false;
  bool _pwmBrakeKeyDown = false;
  bool _pwmLeftKeyDown = false;
  bool _pwmRightKeyDown = false;

  Timer? _axisFlushTimer;
  Timer? _rateTimer;
  Timer? _pwmTimer;
  final Map<String, Timer> _pulseTimers = <String, Timer>{};

  String get _gearText {
    if (_gear < 0) return 'R';
    if (_gear == 0) return 'N';
    return '$_gear';
  }

  @override
  void initState() {
    super.initState();
    _rateTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _reportRateHz = _reportsThisSec;
        _reportsThisSec = 0;
      });
    });
    _pwmTimer = Timer.periodic(const Duration(milliseconds: 40), (_) => _onPwmTick());
  }

  @override
  void dispose() {
    _axisFlushTimer?.cancel();
    _rateTimer?.cancel();
    _pwmTimer?.cancel();
    for (final t in _pulseTimers.values) {
      t.cancel();
    }
    _pulseTimers.clear();
    _releaseKeyboardFallbacks();
    neutralizeAll();
    _lookNotifier.dispose();
    super.dispose();
  }

  void recenterWheel() {
    _wheelKey.currentState?.resetToCenter();
    widget.onRecenter();
  }

  void neutralizeAll() {
    _wheelKey.currentState?.resetToCenter();
    _gas = 0.0;
    _brake = 0.0;
    _lookX = 0.0;
    _lookY = 0.0;
    _hornHeld = false;
    _handbrakeLocked = false;
    _heldButtons.clear();
    _pulseButtons.clear();
    _releaseKeyboardFallbacks();
    if (widget.conn.isConnected) {
      widget.conn.sendGamepad(lx: 0, ly: 0, rx: 0, ry: 0, lt: 0, rt: 0, buttons: const <String>{});
    }
  }

  void _releaseKeyboardFallbacks() {
    if (!widget.conn.isConnected) return;
    if (_pwmGasKeyDown) {
      widget.conn.sendKey('up', action: 'up');
      _pwmGasKeyDown = false;
    }
    if (_pwmBrakeKeyDown) {
      widget.conn.sendKey('down', action: 'up');
      _pwmBrakeKeyDown = false;
    }
    if (_pwmLeftKeyDown) {
      widget.conn.sendKey('left', action: 'up');
      _pwmLeftKeyDown = false;
    }
    if (_pwmRightKeyDown) {
      widget.conn.sendKey('right', action: 'up');
      _pwmRightKeyDown = false;
    }
  }

  void _hapticLight() {
    if (!widget.hapticsEnabled) return;
    if (widget.hapticIntensity >= 70) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.lightImpact();
    }
  }

  void _hapticHeavy() {
    if (!widget.hapticsEnabled) return;
    HapticFeedback.heavyImpact();
  }

  void _scheduleSync({bool immediate = false}) {
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (immediate || _steeringNorm == 0.0 || now - _lastAxisSendMs >= 8) {
      _axisFlushTimer?.cancel();
      _axisFlushTimer = null;
      _sendNow();
    } else if (_axisFlushTimer == null || !_axisFlushTimer!.isActive) {
      _axisFlushTimer = Timer(const Duration(milliseconds: 8), _sendNow);
    }
  }

  void _sendNow() {
    _lastAxisSendMs = DateTime.now().millisecondsSinceEpoch;
    if (!widget.conn.isConnected) return;

    if (widget.outputMode == XboxDriveOutputMode.pwmKeys) {
      return; // Handled via proportional PWM keyboard modulation
    }

    final Set<String> btns = <String>{
      ..._heldButtons,
      ..._pulseButtons,
      if (_handbrakeLocked) 'A',
      if (_hornHeld) 'LS',
    };

    widget.conn.sendGamepad(
      lx: _steeringNorm.clamp(-1.0, 1.0),
      ly: 0.0,
      rx: _lookX.clamp(-1.0, 1.0),
      ry: (-_lookY).clamp(-1.0, 1.0),
      lt: (_brake / 100.0).clamp(0.0, 1.0),
      rt: (_gas / 100.0).clamp(0.0, 1.0),
      buttons: btns,
    );
    _reportsThisSec++;
  }

  /// Proportional duty-cycle pulses for mechanical keyboard-style 50% throttle/brake control in PC KEYS / HYBRID mode
  void _onPwmTick() {
    if (!widget.conn.isConnected) return;
    if (widget.outputMode == XboxDriveOutputMode.xboxOnly) {
      _releaseKeyboardFallbacks();
      return;
    }

    _pwmTick = (_pwmTick + 1) % 5; // 5 slots per 200ms cycle -> 20%, 40%, 60%, 80%, 100%

    final bool wantGas = _gas >= ((_pwmTick * 20) + 10);
    if (wantGas != _pwmGasKeyDown) {
      _pwmGasKeyDown = wantGas;
      widget.conn.sendKey('up', action: wantGas ? 'down' : 'up');
    }

    final bool wantBrake = _brake >= ((_pwmTick * 20) + 10);
    if (wantBrake != _pwmBrakeKeyDown) {
      _pwmBrakeKeyDown = wantBrake;
      widget.conn.sendKey('down', action: wantBrake ? 'down' : 'up');
    }

    final double steerPct = _steeringNorm.abs() * 100.0;
    final bool wantLeft = _steeringNorm < -0.05 && steerPct >= ((_pwmTick * 20) + 10);
    final bool wantRight = _steeringNorm > 0.05 && steerPct >= ((_pwmTick * 20) + 10);
    if (wantLeft != _pwmLeftKeyDown) {
      _pwmLeftKeyDown = wantLeft;
      widget.conn.sendKey('left', action: wantLeft ? 'down' : 'up');
    }
    if (wantRight != _pwmRightKeyDown) {
      _pwmRightKeyDown = wantRight;
      widget.conn.sendKey('right', action: wantRight ? 'down' : 'up');
    }
  }

  void _setButtonHeld(String xboxBtn, bool down) {
    if (down) {
      _hapticLight();
      if (widget.soundEnabled) _sound.playClick();
      _heldButtons.add(xboxBtn);
    } else {
      _heldButtons.remove(xboxBtn);
    }
    setState(() {});
    _sendNow();

    if (widget.outputMode != XboxDriveOutputMode.xboxOnly && widget.conn.isConnected) {
      final String? kb = _fallbackKeyForXbox(xboxBtn);
      if (kb != null) {
        widget.conn.sendKey(kb, action: down ? 'down' : 'up');
      }
    }
  }

  void _pulseButton(String xboxBtn) {
    _hapticLight();
    if (widget.soundEnabled) _sound.playClick();
    _pulseTimers[xboxBtn]?.cancel();
    setState(() => _pulseButtons.add(xboxBtn));
    _sendNow();
    _pulseTimers[xboxBtn] = Timer(const Duration(milliseconds: 110), () {
      if (!mounted) return;
      setState(() => _pulseButtons.remove(xboxBtn));
      _sendNow();
    });
  }

  void _shiftGear(bool up) {
    _hapticHeavy();
    if (widget.soundEnabled) _sound.playGearShift();
    setState(() {
      if (up && _gear < 8) _gear++;
      if (!up && _gear > -1) _gear--;
    });
    final String btn = up ? widget.paddleMode.upButton : widget.paddleMode.downButton;
    _pulseButton(btn);
    if (widget.outputMode != XboxDriveOutputMode.xboxOnly && widget.conn.isConnected) {
      widget.conn.sendKey(up ? 'e' : 'q', action: 'press');
    }
  }

  String? _fallbackKeyForXbox(String btn) {
    switch (btn) {
      case 'A':
        return 'space';
      case 'B':
        return 'shift';
      case 'X':
        return 'c';
      case 'Y':
        return 'v';
      case 'LS':
        return 'h';
      case 'START':
        return 'esc';
      case 'BACK':
        return 'm';
      default:
        return null;
    }
  }

  void _applyBrake(double pedalPct) {
    final double eff = ((pedalPct / 100.0) * (widget.brakeStrength / 100.0) * 100.0).clamp(0.0, 100.0);
    setState(() => _brake = eff);
    _scheduleSync();
  }

  @override
  Widget build(BuildContext context) {
    final bool isConn = widget.conn.isConnected;
    final bool isUsb = widget.conn.address.startsWith('127.0.0.1');

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // LEFT: BACK/START + Realistic Steering Wheel + Tilt/Lock Bar
                Expanded(
                  flex: 96,
                  child: _buildWheelColumn(),
                ),
                const SizedBox(width: 8),

                // CENTER: Standard Xbox Console Button Deck + D-Pad + Lock/Trigger Strip
                Expanded(
                  flex: 150,
                  child: _buildCenterXboxConsole(),
                ),
                const SizedBox(width: 8),

                // VERTICAL GEAR PADDLE SHIFTER
                Expanded(
                  flex: 32,
                  child: _buildPaddleColumn(),
                ),
                const SizedBox(width: 8),

                // RIGHT: LOOK/PAN (RS) + Proportional BRAKE (LT) & GAS (RT) Pedals
                Expanded(
                  flex: 64,
                  child: _buildPedalsColumn(),
                ),
              ],
            ),
          ),
        ),
        Container(height: 1, color: TruckColors.divider),
        _buildStatusBar(isConn, isUsb),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 1. WHEEL COLUMN
  // ---------------------------------------------------------------------------
  Widget _buildWheelColumn() {
    final int angleDeg = _steeringAngle.round();
    final String angleStr = angleDeg > 0 ? '+$angleDeg°' : '$angleDeg°';
    final int outPct = (_steeringNorm.abs() * 100).round();
    final String turnsText = formatWheelTurns(widget.wheelMaxAngle);

    return Column(
      children: [
        SizedBox(
          height: 36,
          child: Row(
            children: [
              Expanded(
                child: _XboxTopPillBtn(
                  badge: 'BACK',
                  label: 'VIEW',
                  active: _heldButtons.contains('BACK'),
                  onHoldChanged: (d) => _setButtonHeld('BACK', d),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: _XboxTopPillBtn(
                  badge: 'LS',
                  label: 'HORN',
                  active: _hornHeld || _heldButtons.contains('LS'),
                  onHoldChanged: (d) {
                    setState(() => _hornHeld = d);
                    if (d) {
                      _hapticHeavy();
                      if (widget.soundEnabled) _sound.startHorn();
                    } else {
                      _sound.stopHorn();
                    }
                    _sendNow();
                  },
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: _XboxTopPillBtn(
                  badge: 'START',
                  label: 'MENU',
                  active: _heldButtons.contains('START'),
                  onHoldChanged: (d) => _setButtonHeld('START', d),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: TruckSteeringWheel(
            key: _wheelKey,
            maxDegrees: widget.wheelMaxAngle.toDouble(),
            springStrength: widget.autoCenterSpring / 100.0,
            deadzone: widget.deadzone / 100.0,
            nonLinearity: widget.nonLinearity,
            displayText: _gearText,
            hubSubtitle: 'LS HORN',
            tiltMode: widget.tiltSteering,
            snapOutputOnRelease: widget.snapCenterOnRelease,
            externalAngleNotifier: widget.tiltWheelAngle,
            onGrab: _hapticLight,
            onWheelLockHit: _hapticHeavy,
            onAngleChanged: (angle, normalized) {
              if (!mounted) return;
              setState(() {
                _steeringAngle = angle;
                _steeringNorm = normalized;
              });
              _scheduleSync(immediate: normalized == 0.0);
              if (normalized == 0.0 && widget.outputMode != XboxDriveOutputMode.xboxOnly) {
                if (_pwmLeftKeyDown && widget.conn.isConnected) {
                  widget.conn.sendKey('left', action: 'up');
                  _pwmLeftKeyDown = false;
                }
                if (_pwmRightKeyDown && widget.conn.isConnected) {
                  widget.conn.sendKey('right', action: 'up');
                  _pwmRightKeyDown = false;
                }
              }
            },
            onHornChanged: (pressed) {
              setState(() => _hornHeld = pressed);
              if (pressed) {
                _hapticHeavy();
                if (widget.soundEnabled) _sound.startHorn();
              } else {
                _sound.stopHorn();
              }
              _sendNow();
            },
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 26,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              children: [
                Text(
                  angleStr,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: recenterWheel,
                  child: Container(
                    height: 24,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      color: TruckColors.stepBg,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: TruckColors.border),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.rotate_left_rounded, color: Colors.white, size: 13),
                        SizedBox(width: 2),
                        Text('0°', style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: Colors.white, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                GestureDetector(
                  onTap: widget.onToggleTilt,
                  child: Container(
                    height: 24,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: widget.tiltSteering ? Colors.white : TruckColors.stepBg,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: widget.tiltSteering ? Colors.white : TruckColors.border),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'TILT',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: widget.tiltSteering ? Colors.black : TruckColors.slate300,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: GestureDetector(
                    onTap: widget.onOpenSettings,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '${turnsText}T · $outPct%',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: TruckColors.slate300,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 2. CENTER: UNIVERSAL XBOX 360 CONSOLE DECK & D-PAD
  // ---------------------------------------------------------------------------
  Widget _buildCenterXboxConsole() {
    final String turnsText = formatWheelTurns(widget.wheelMaxAngle);

    return Column(
      children: [
        // Row 1: Wheel Lock Telemetry Strip + Quick Mode Chips
        SizedBox(
          height: 46,
          child: _PanelFrame(
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: widget.onOpenSettings,
                    child: NeuWell(
                      borderRadius: 10,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Row(
                        children: [
                          const Icon(Icons.sync_rounded, color: Colors.white, size: 15),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'LOCK ${turnsText}T · ${widget.wheelMaxAngle}°',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const Icon(Icons.tune_rounded, color: TruckColors.slate400, size: 13),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: widget.onCycleOutputMode,
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: TruckColors.stepBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: TruckColors.border),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      widget.outputMode.label,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 7),

        // Row 2: Xbox Face Cluster (Y, X, B, A) + Camera Rear (RS)
        Expanded(
          flex: 100,
          child: _PanelFrame(
            child: Row(
              children: [
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'Y',
                    label: 'CAM',
                    icon: Icons.videocam_outlined,
                    accentColor: Colors.white,
                    isActive: _heldButtons.contains('Y') || _pulseButtons.contains('Y'),
                    onHoldChanged: (d) => _setButtonHeld('Y', d),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'X',
                    label: 'CLUTCH',
                    icon: Icons.settings_input_component_rounded,
                    accentColor: Colors.white,
                    isActive: _heldButtons.contains('X') || _pulseButtons.contains('X'),
                    onHoldChanged: (d) => _setButtonHeld('X', d),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'B',
                    label: 'BOOST',
                    icon: Icons.bolt_rounded,
                    accentColor: Colors.white,
                    isActive: _heldButtons.contains('B') || _pulseButtons.contains('B'),
                    onHoldChanged: (d) => _setButtonHeld('B', d),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'A',
                    label: 'E-BRAKE',
                    icon: Icons.adjust_rounded,
                    accentColor: Colors.white,
                    isActive: _heldButtons.contains('A') || _pulseButtons.contains('A') || _handbrakeLocked,
                    onHoldChanged: (d) => _setButtonHeld('A', d),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'HB',
                    label: _handbrakeLocked ? 'LOCKED' : 'HOLD HB',
                    icon: _handbrakeLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
                    accentColor: TruckColors.red500,
                    isActive: _handbrakeLocked,
                    onTap: () {
                      _hapticHeavy();
                      if (widget.soundEnabled) _sound.playAirBrake();
                      setState(() => _handbrakeLocked = !_handbrakeLocked);
                      _sendNow();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 7),

        // Row 3: Shoulders (LB, RB) + RS + Compact Xbox D-Pad
        Expanded(
          flex: 108,
          child: _PanelFrame(
            child: Row(
              children: [
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'LB',
                    label: 'L-BUMP',
                    icon: Icons.keyboard_arrow_left_rounded,
                    accentColor: Colors.white,
                    isActive: _heldButtons.contains('LB') || _pulseButtons.contains('LB'),
                    onHoldChanged: (d) => _setButtonHeld('LB', d),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'RB',
                    label: 'R-BUMP',
                    icon: Icons.keyboard_arrow_right_rounded,
                    accentColor: Colors.white,
                    isActive: _heldButtons.contains('RB') || _pulseButtons.contains('RB'),
                    onHoldChanged: (d) => _setButtonHeld('RB', d),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    badge: 'RS',
                    label: 'REAR',
                    icon: Icons.flip_camera_android_rounded,
                    accentColor: Colors.white,
                    isActive: _heldButtons.contains('RS') || _pulseButtons.contains('RS'),
                    onHoldChanged: (d) => _setButtonHeld('RS', d),
                  ),
                ),
                const SizedBox(width: 6),
                // Compact Tactile D-Pad Cross
                Expanded(
                  flex: 2,
                  child: _buildCompactDpad(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactDpad() {
    Widget dirCell(String btn, IconData icon) {
      final bool active = _heldButtons.contains(btn);
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _setButtonHeld(btn, true),
        onPointerUp: (_) => _setButtonHeld(btn, false),
        onPointerCancel: (_) => _setButtonHeld(btn, false),
        child: Container(
          decoration: BoxDecoration(
            color: active ? Colors.white : TruckColors.stepBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: active ? Colors.white : TruckColors.border),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 15, color: active ? Colors.black : TruckColors.slate300),
        ),
      );
    }

    return NeuWell(
      borderRadius: 12,
      padding: const EdgeInsets.all(4),
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                const Spacer(),
                Expanded(child: dirCell('UP', Icons.keyboard_arrow_up_rounded)),
                const Spacer(),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Expanded(
            child: Row(
              children: [
                Expanded(child: dirCell('LEFT', Icons.keyboard_arrow_left_rounded)),
                const Expanded(
                  child: Center(
                    child: Text(
                      'D',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: TruckColors.slate500,
                      ),
                    ),
                  ),
                ),
                Expanded(child: dirCell('RIGHT', Icons.keyboard_arrow_right_rounded)),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Expanded(
            child: Row(
              children: [
                const Spacer(),
                Expanded(child: dirCell('DOWN', Icons.keyboard_arrow_down_rounded)),
                const Spacer(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 3. VERTICAL SHIFTER PADDLE COLUMN
  // ---------------------------------------------------------------------------
  Widget _buildPaddleColumn() {
    return _PanelFrame(
      child: Column(
        children: [
          Expanded(
            child: _PaddleBtn(
              icon: Icons.keyboard_arrow_up_rounded,
              badge: widget.paddleMode.upButton,
              onTap: () => _shiftGear(true),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            height: 54,
            width: double.infinity,
            decoration: BoxDecoration(
              color: TruckColors.lcdBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: TruckColors.border),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text(
                  'GEAR',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    color: TruckColors.slate500,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _gearText,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    shadows: [
                      Shadow(color: Colors.white.withValues(alpha: 0.35), blurRadius: 8),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Expanded(
            child: _PaddleBtn(
              icon: Icons.keyboard_arrow_down_rounded,
              badge: widget.paddleMode.downButton,
              onTap: () => _shiftGear(false),
            ),
          ),
          const SizedBox(height: 5),
          GestureDetector(
            onTap: () {
              _hapticLight();
              widget.onCyclePaddleMode();
            },
            child: Container(
              height: 30,
              width: double.infinity,
              decoration: BoxDecoration(
                color: TruckColors.stepBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: TruckColors.border),
              ),
              alignment: Alignment.center,
              child: Text(
                '${widget.paddleMode.downButton}/${widget.paddleMode.upButton}',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: TruckColors.slate300,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 4. LOOK/PAN PAD + PROPORTIONAL BRAKE (LT) & GAS (RT) PEDALS
  // ---------------------------------------------------------------------------
  Widget _buildPedalsColumn() {
    return Column(
      children: [
        SizedBox(
          height: 76,
          width: 76,
          child: LookPanPad(
            externalLookNotifier: _lookNotifier,
            onGrab: _hapticLight,
            onTap: () => _pulseButton('RS'),
            onLookChanged: (x, y) {
              setState(() {
                _lookX = x;
                _lookY = y;
              });
              _scheduleSync();
            },
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'LOOK / RS',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
            color: TruckColors.slate500,
          ),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: Row(
            children: [
              // BRAKE (LT) Pedal
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: TruckPedal(
                        isGas: false,
                        onPressed: _hapticLight,
                        onValueChanged: _applyBrake,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'BRAKE · LT',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: TruckColors.slate300,
                      ),
                    ),
                    Text(
                      '${_brake.round()}%',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // GAS (RT) Pedal
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: TruckPedal(
                        isGas: true,
                        onPressed: _hapticLight,
                        onValueChanged: (pct) {
                          setState(() => _gas = pct);
                          _scheduleSync();
                        },
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'GAS · RT',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      '${_gas.round()}%',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBar(bool isConn, bool isUsb) {
    final String linkName = isConn ? (isUsb ? 'USB LINK' : 'WI-FI LINK') : 'OFFLINE';
    final String turnsText = formatWheelTurns(widget.wheelMaxAngle);
    return Container(
      height: 24,
      color: TruckColors.statusBg,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Expanded(
            child: RichText(
              overflow: TextOverflow.ellipsis,
              text: TextSpan(
                style: const TextStyle(fontFamily: 'monospace', fontSize: 10, color: TruckColors.slate400),
                children: [
                  const TextSpan(text: 'PROFILE: '),
                  TextSpan(
                    text: widget.outputMode.label,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  const TextSpan(text: '   |   LOCK: '),
                  TextSpan(
                    text: '${turnsText}T (${widget.wheelMaxAngle}°)',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  const TextSpan(text: '   |   PADDLES: '),
                  TextSpan(
                    text: '${widget.paddleMode.downButton}/${widget.paddleMode.upButton}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
          RichText(
            text: TextSpan(
              style: const TextStyle(fontFamily: 'monospace', fontSize: 10, color: TruckColors.slate400),
              children: [
                const TextSpan(text: 'LINK: '),
                TextSpan(
                  text: linkName,
                  style: TextStyle(
                    color: isConn ? Colors.white : TruckColors.slate500,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(text: '   |   RATE: '),
                TextSpan(
                  text: '$_reportRateHz Hz',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PanelFrame extends StatelessWidget {
  final Widget child;
  const _PanelFrame({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF15151B), Color(0xFF0A0A0E)],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TruckColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.7),
            offset: const Offset(2, 4),
            blurRadius: 10,
          ),
        ],
      ),
      child: child,
    );
  }
}

class _XboxTopPillBtn extends StatelessWidget {
  final String badge;
  final String label;
  final bool active;
  final void Function(bool down) onHoldChanged;

  const _XboxTopPillBtn({
    required this.badge,
    required this.label,
    required this.active,
    required this.onHoldChanged,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => onHoldChanged(true),
      onTapUp: (_) => onHoldChanged(false),
      onTapCancel: () => onHoldChanged(false),
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(
          color: active ? Colors.white : TruckColors.tileBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? Colors.white : TruckColors.border),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$badge · $label',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: active ? Colors.black : TruckColors.slate300,
            ),
          ),
        ),
      ),
    );
  }
}

class _PaddleBtn extends StatelessWidget {
  final IconData icon;
  final String badge;
  final VoidCallback onTap;

  const _PaddleBtn({
    required this.icon,
    required this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: TruckColors.stepBg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: TruckColors.border),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 22),
              Text(
                badge,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  color: TruckColors.slate400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
