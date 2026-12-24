import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/connection_service.dart';
import '../services/truck_sound_service.dart';
import '../widgets/neumorphic.dart';
import '../widgets/truck_cockpit_widgets.dart';
import '../widgets/xbox_drive_cockpit.dart';
import 'truck_controller_screen.dart';

enum RacingPreset {
  racingStick,    // Preset 1: Car Racing with Left Analog Joystick
  racingArrows,   // Preset 2: Custom Car Racing with Discrete < and > Arrows
  racingWheel,    // Preset 3: Interactive Steering Wheel Disc
  xboxDrive,      // Preset 4: Universal Xbox Console Driving Cockpit
  xboxFull,       // Preset 5: Full Standard Xbox 360 Controller
}

enum RacingInputMode { hybrid, keyboard, gamepad }

class CarRacingScreen extends StatefulWidget {
  final RacingPreset? initialPreset;
  const CarRacingScreen({super.key, this.initialPreset});

  @override
  State<CarRacingScreen> createState() => _CarRacingScreenState();
}

class _CarRacingScreenState extends State<CarRacingScreen> with SingleTickerProviderStateMixin {
  final ConnectionService _conn = ConnectionService();
  final TruckSoundService _sound = TruckSoundService.instance;
  final GlobalKey<XboxDriveCockpitState> _xboxDriveKey = GlobalKey<XboxDriveCockpitState>();
  final ValueNotifier<double> _tiltWheelAngle = ValueNotifier<double>(0.0);

  // Active Controller Preset & Input Mode
  RacingPreset _preset = RacingPreset.xboxDrive;
  RacingInputMode _inputMode = RacingInputMode.hybrid;

  // Custom Layout / Edit Mode
  bool _isEditMode = false;
  bool _skipOrientationRestore = false;
  static const String _prefsLayoutKey = 'racing_custom_layout_v3';
  static const String _prefsSettingsKey = 'racing_cockpit_settings_v2';
  static const String _prefsPresetKey = 'racing_selected_preset_v2';

  // Customizable Element Offsets (default coordinates on 840x390 virtual canvas matching Images 1 & 2)
  late Map<String, Offset> _positions;
  final Map<String, Offset> _defaultPositions = {
    'lb': const Offset(22, 16),
    'nitro': const Offset(22, 92),
    'steering': const Offset(22, 215),
    'clutch': const Offset(186, 260),
    'center_actions': const Offset(335, 110),
    'touchpad': const Offset(310, 185),
    'shifters': const Offset(565, 246),
    'brake': const Offset(626, 215),
    'gas': const Offset(732, 195),
    'handbrake': const Offset(748, 92),
    'rb': const Offset(748, 16),
    'q_menu': const Offset(230, 92),
    'zoom': const Offset(538, 92),
    'cam_view': const Offset(632, 92),
    // Full Xbox Preset Specific Positions
    'xbox_dpad': const Offset(36, 175),
    'xbox_rstick': const Offset(560, 195),
    'xbox_abxy': const Offset(685, 140),
  };

  bool _gyroEnabled = false;
  int _wheelMaxAngle = 900; // Customizable lock-to-lock (180..2160 deg / 0.5..6.0 turns)
  int _autoCenterSpring = 75;
  int _deadzone = 2;
  double _nonLinearity = 1.2;
  int _brakeStrength = 100;
  int _tiltRange = 90;
  double _tiltCenter = 0.0;
  double _latestRawTilt = 0.0;
  bool _hapticsEnabled = true;
  int _hapticIntensity = 85;
  bool _soundEnabled = true;
  int _soundVolume = 80;
  bool _snapCenterOnRelease = true;
  XboxGearPaddleMode _paddleMode = XboxGearPaddleMode.rbLb;
  XboxDriveOutputMode _driveOutputMode = XboxDriveOutputMode.xboxOnly;

  // Progressive Ramping Sensitivity (0.30 light tap -> 1.00 heavy hold over 380ms)
  static const double _initialIntensity = 0.30;
  static const double _rampDurationMs = 380.0;

  bool _steerLeftPressed = false;
  double _steerLeftIntensity = 0.0;

  bool _steerRightPressed = false;
  double _steerRightIntensity = 0.0;

  bool _gasPressed = false;
  double _gasIntensity = 0.0;

  bool _brakePressed = false;
  double _brakeIntensity = 0.0;

  bool _clutchPressed = false;
  bool _handbrakePressed = false;
  bool _nitroPressed = false;
  bool _handbrakeLocked = false;

  int _gear = 1;
  final Set<String> _gamepadButtons = <String>{};

  // Joystick state (Mode: racingStick & xboxFull)
  Offset _leftStickOffset = Offset.zero;
  Offset _rightStickOffset = Offset.zero;
  static const double _stickRadius = 45.0;

  // Wheel spring back (Mode: racingWheel)
  double _steeringAngleDeg = 0.0;
  late AnimationController _springAnimCtrl;
  late Animation<double> _springAnim;
  bool _isSteeringTouched = false;
  bool _isWheelSpringing = false;
  double _lastTouchAngle = 0.0;
  bool _stickLeftKeyDown = false;
  bool _stickRightKeyDown = false;

  // Center Touchpad State (Mouse / Camera Look)
  bool _touchpadIsMouse = false; // false = Right Stick Camera Look, true = PC Mouse
  Offset _lastTouchpadPos = Offset.zero;
  int _touchpadStartTime = 0;

  // 60Hz Progressive Ramping Timer
  Timer? _rampTimer;

  @override
  void initState() {
    super.initState();
    if (widget.initialPreset != null) {
      _preset = widget.initialPreset!;
    }
    _positions = Map<String, Offset>.from(_defaultPositions);
    _conn.addListener(_onConnChanged);
    _loadCustomLayout();
    _loadCockpitSettings();

    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _springAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _springAnim = const AlwaysStoppedAnimation<double>(0.0);
    _springAnimCtrl.addListener(() {
      if (!_isSteeringTouched && _preset == RacingPreset.racingWheel) {
        setState(() {
          _steeringAngleDeg = _springAnim.value;
        });
        if (!_snapCenterOnRelease) {
          _sendCarState();
        }
      }
    });
    _springAnimCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_isSteeringTouched && _preset == RacingPreset.racingWheel) {
        setState(() {
          _steeringAngleDeg = 0.0;
          _isWheelSpringing = false;
        });
        _sendCarState(overrideZeroWheel: true);
      }
    });
  }

  void _onConnChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _rampTimer?.cancel();
    _springAnimCtrl.dispose();
    _sound.stopTilt();
    _sound.stopHorn();
    _sound.stopEngine();
    _conn.removeListener(_onConnChanged);
    _tiltWheelAngle.dispose();
    _releaseAllActiveKeys();
    if (!_skipOrientationRestore) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  Future<void> _loadCockpitSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (widget.initialPreset == null) {
        final savedPresetIdx = prefs.getInt(_prefsPresetKey);
        if (savedPresetIdx != null && savedPresetIdx >= 0 && savedPresetIdx < RacingPreset.values.length) {
          setState(() => _preset = RacingPreset.values[savedPresetIdx]);
        }
      }
      final raw = prefs.getString(_prefsSettingsKey);
      if (raw != null) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        setState(() {
          _wheelMaxAngle = ((map['wheelMaxAngle'] as num?)?.toInt() ?? 900).clamp(180, 2160);
          _autoCenterSpring = ((map['autoCenterSpring'] as num?)?.toInt() ?? 75).clamp(0, 100);
          _deadzone = ((map['deadzone'] as num?)?.toInt() ?? 2).clamp(0, 15);
          _nonLinearity = ((map['nonLinearity'] as num?)?.toDouble() ?? 1.2).clamp(1.0, 2.5);
          _brakeStrength = ((map['brakeStrength'] as num?)?.toInt() ?? 100).clamp(20, 100);
          _tiltRange = ((map['tiltRange'] as num?)?.toInt() ?? 90).clamp(30, 180);
          _tiltCenter = (map['tiltCenter'] as num?)?.toDouble() ?? 0.0;
          _hapticsEnabled = (map['hapticsEnabled'] as bool?) ?? true;
          _hapticIntensity = ((map['hapticIntensity'] as num?)?.toInt() ?? 85).clamp(0, 100);
          _soundEnabled = (map['soundEnabled'] as bool?) ?? true;
          _soundVolume = ((map['soundVolume'] as num?)?.toInt() ?? 80).clamp(0, 100);
          _snapCenterOnRelease = (map['snapCenterOnRelease'] as bool?) ?? true;
          final pIdx = (map['paddleMode'] as num?)?.toInt() ?? 0;
          _paddleMode = XboxGearPaddleMode.values[pIdx.clamp(0, XboxGearPaddleMode.values.length - 1)];
          final oIdx = (map['driveOutputMode'] as num?)?.toInt() ?? 0;
          _driveOutputMode = XboxDriveOutputMode.values[oIdx.clamp(0, XboxDriveOutputMode.values.length - 1)];
        });
      }
      await _sound.setConfig(enabled: _soundEnabled, volume: _soundVolume / 100.0);
    } catch (_) {}
  }

  Future<void> _saveCockpitSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefsPresetKey, _preset.index);
      await prefs.setString(
        _prefsSettingsKey,
        jsonEncode({
          'wheelMaxAngle': _wheelMaxAngle,
          'autoCenterSpring': _autoCenterSpring,
          'deadzone': _deadzone,
          'nonLinearity': _nonLinearity,
          'brakeStrength': _brakeStrength,
          'tiltRange': _tiltRange,
          'tiltCenter': _tiltCenter,
          'hapticsEnabled': _hapticsEnabled,
          'hapticIntensity': _hapticIntensity,
          'soundEnabled': _soundEnabled,
          'soundVolume': _soundVolume,
          'snapCenterOnRelease': _snapCenterOnRelease,
          'paddleMode': _paddleMode.index,
          'driveOutputMode': _driveOutputMode.index,
        }),
      );
    } catch (_) {}
  }

  Future<void> _toggleTiltSteering() async {
    HapticFeedback.mediumImpact();
    if (!_gyroEnabled) {
      final avail = await _sound.isTiltAvailable();
      if (!avail) {
        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No gravity/motion sensor detected on this device'),
              duration: Duration(milliseconds: 1200),
              backgroundColor: Color(0xFF141418),
            ),
          );
        }
        return;
      }
      setState(() => _gyroEnabled = true);
      _sound.startTilt((rawDeg) {
        _latestRawTilt = rawDeg;
        if (!_gyroEnabled || !mounted) return;
        double delta = rawDeg - _tiltCenter;
        if (delta > 180.0) delta -= 360.0;
        if (delta < -180.0) delta += 360.0;
        final double frac = (delta / _tiltRange).clamp(-1.0, 1.0);
        final double halfLock = _wheelMaxAngle / 2.0;
        _tiltWheelAngle.value = frac * halfLock;

        if (_preset == RacingPreset.racingWheel) {
          setState(() => _steeringAngleDeg = frac * halfLock);
          _sendCarState();
        } else if (_preset == RacingPreset.racingStick) {
          setState(() => _leftStickOffset = Offset(frac * _stickRadius, _leftStickOffset.dy));
          _sendCarState();
        }
      });
    } else {
      _sound.stopTilt();
      setState(() {
        _gyroEnabled = false;
        _steeringAngleDeg = 0.0;
      });
      _tiltWheelAngle.value = 0.0;
    }
  }

  void _recenterTilt() {
    _tiltCenter = _latestRawTilt;
    _tiltWheelAngle.value = 0.0;
    setState(() => _steeringAngleDeg = 0.0);
    _saveCockpitSettings();
  }

  void _switchToEts2Cockpit() {
    HapticFeedback.mediumImpact();
    _skipOrientationRestore = true;
    _sound.stopTilt();
    _releaseAllActiveKeys();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const TruckControllerScreen()),
    );
  }

  // ---------------------------------------------------------------------------
  // Layout Persistence (SharedPreferences)
  // ---------------------------------------------------------------------------
  Future<void> _loadCustomLayout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsLayoutKey);
      if (raw != null) {
        final Map<String, dynamic> decoded = jsonDecode(raw);
        setState(() {
          decoded.forEach((key, val) {
            if (val is List && val.length >= 2) {
              final double dx = (val[0] as num).toDouble();
              final double dy = (val[1] as num).toDouble();
              _positions[key] = Offset(dx.clamp(0.0, 760.0), dy.clamp(0.0, 320.0));
            }
          });
        });
      }
    } catch (_) {}
  }

  Future<void> _saveCustomLayout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final Map<String, List<double>> data = {};
      _positions.forEach((k, v) {
        data[k] = [v.dx, v.dy];
      });
      await prefs.setString(_prefsLayoutKey, jsonEncode(data));
    } catch (_) {}
  }

  void _resetLayoutToDefaults() {
    HapticFeedback.mediumImpact();
    setState(() {
      _positions = Map<String, Offset>.from(_defaultPositions);
    });
    _saveCustomLayout();
  }

  void _releaseAllActiveKeys() {
    _stickLeftKeyDown = false;
    _stickRightKeyDown = false;
    if (_conn.isConnected) {
      _conn.sendKey('left', action: 'up');
      _conn.sendKey('right', action: 'up');
      _conn.sendKey('up', action: 'up');
      _conn.sendKey('down', action: 'up');
      _conn.sendKey('space', action: 'up');
      _conn.sendKey('shift', action: 'up');
      _conn.sendKey('c', action: 'up');
      _conn.sendGamepad(lx: 0, ly: 0, rx: 0, ry: 0, lt: 0, rt: 0, buttons: {});
    }
  }

  // ---------------------------------------------------------------------------
  // Progressive Ramping Ticker (~60Hz)
  // ---------------------------------------------------------------------------
  void _checkStartRampTimer() {
    if (_rampTimer != null && _rampTimer!.isActive) return;
    _rampTimer = Timer.periodic(const Duration(milliseconds: 16), (_) => _onRampTick());
  }

  void _checkStopRampTimer() {
    if (!_steerLeftPressed && !_steerRightPressed && !_gasPressed && !_brakePressed) {
      _rampTimer?.cancel();
      _rampTimer = null;
    }
  }

  void _onRampTick() {
    bool changed = false;
    const double step = (1.0 - _initialIntensity) * (16.0 / _rampDurationMs);

    if (_steerLeftPressed && _steerLeftIntensity < 1.0) {
      _steerLeftIntensity = min(1.0, _steerLeftIntensity + step);
      changed = true;
    }
    if (_steerRightPressed && _steerRightIntensity < 1.0) {
      _steerRightIntensity = min(1.0, _steerRightIntensity + step);
      changed = true;
    }
    if (_gasPressed && _gasIntensity < 1.0) {
      _gasIntensity = min(1.0, _gasIntensity + step);
      changed = true;
    }
    if (_brakePressed && _brakeIntensity < 1.0) {
      _brakeIntensity = min(1.0, _brakeIntensity + step);
      changed = true;
    }

    if (changed) {
      if (mounted) setState(() {});
      _sendCarState();
    }
  }

  // ---------------------------------------------------------------------------
  // State Dispatcher (XInput Gamepad + PC Keyboard)
  // ---------------------------------------------------------------------------
  void _sendCarState({bool overrideZeroWheel = false}) {
    if (!_conn.isConnected) return;

    double lx = 0.0;
    double ly = 0.0;
    double rx = 0.0;
    double ry = 0.0;

    if (_preset == RacingPreset.racingStick) {
      lx = (_leftStickOffset.dx / _stickRadius).clamp(-1.0, 1.0);
      ly = -(_leftStickOffset.dy / _stickRadius).clamp(-1.0, 1.0);
    } else if (_preset == RacingPreset.racingWheel) {
      if (overrideZeroWheel || (_isWheelSpringing && _snapCenterOnRelease && !_isSteeringTouched)) {
        lx = 0.0;
      } else {
        final halfLock = max(1.0, _wheelMaxAngle / 2.0);
        final raw = (_steeringAngleDeg / halfLock).clamp(-1.0, 1.0);
        final dz = _deadzone / 100.0;
        final mag = raw.abs();
        lx = mag <= dz
            ? 0.0
            : raw.sign * pow(((mag - dz) / (1.0 - dz)).clamp(0.0, 1.0), _nonLinearity).toDouble();
      }
    } else if (_preset == RacingPreset.racingArrows) {
      if (_steerLeftPressed && !_steerRightPressed) {
        lx = -_steerLeftIntensity;
      } else if (_steerRightPressed && !_steerLeftPressed) {
        lx = _steerRightIntensity;
      } else {
        lx = 0.0;
      }
    } else if (_preset == RacingPreset.xboxFull) {
      lx = (_leftStickOffset.dx / _stickRadius).clamp(-1.0, 1.0);
      ly = -(_leftStickOffset.dy / _stickRadius).clamp(-1.0, 1.0);
      rx = (_rightStickOffset.dx / _stickRadius).clamp(-1.0, 1.0);
      ry = -(_rightStickOffset.dy / _stickRadius).clamp(-1.0, 1.0);
    }

    final double rt = _gasPressed ? _gasIntensity : 0.0;
    final double lt = _brakePressed ? _brakeIntensity : 0.0;

    if (_inputMode == RacingInputMode.gamepad || _inputMode == RacingInputMode.hybrid) {
      final Set<String> btns = Set<String>.from(_gamepadButtons);
      if (_handbrakePressed || _handbrakeLocked) btns.add('A');
      if (_nitroPressed) btns.add('B');
      if (_clutchPressed) btns.add('X');

      _conn.sendGamepad(
        lx: lx,
        ly: ly,
        rx: rx,
        ry: ry,
        lt: lt,
        rt: rt,
        buttons: btns,
      );
    }

    // Keyboard mode left/right arrow simulation for joystick
    if ((_preset == RacingPreset.racingStick || _preset == RacingPreset.xboxFull) &&
        (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid)) {
      if (lx < -0.3 && !_stickLeftKeyDown) {
        _stickLeftKeyDown = true;
        _conn.sendKey('left', action: 'down');
      } else if (lx >= -0.3 && _stickLeftKeyDown) {
        _stickLeftKeyDown = false;
        _conn.sendKey('left', action: 'up');
      }
      if (lx > 0.3 && !_stickRightKeyDown) {
        _stickRightKeyDown = true;
        _conn.sendKey('right', action: 'down');
      } else if (lx <= 0.3 && _stickRightKeyDown) {
        _stickRightKeyDown = false;
        _conn.sendKey('right', action: 'up');
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Input Handlers: Pedals, Steering, Shifters, Zoom, Camera
  // ---------------------------------------------------------------------------
  void _onLeftSteerDown() {
    HapticFeedback.lightImpact();
    setState(() {
      _steerLeftPressed = true;
      _steerLeftIntensity = _initialIntensity;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('left', action: 'down');
    }
    _checkStartRampTimer();
    _sendCarState();
  }

  void _onLeftSteerUp() {
    setState(() {
      _steerLeftPressed = false;
      _steerLeftIntensity = 0.0;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('left', action: 'up');
    }
    _checkStopRampTimer();
    _sendCarState();
  }

  void _onRightSteerDown() {
    HapticFeedback.lightImpact();
    setState(() {
      _steerRightPressed = true;
      _steerRightIntensity = _initialIntensity;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('right', action: 'down');
    }
    _checkStartRampTimer();
    _sendCarState();
  }

  void _onRightSteerUp() {
    setState(() {
      _steerRightPressed = false;
      _steerRightIntensity = 0.0;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('right', action: 'up');
    }
    _checkStopRampTimer();
    _sendCarState();
  }

  void _onGasDown() {
    HapticFeedback.lightImpact();
    setState(() {
      _gasPressed = true;
      _gasIntensity = _initialIntensity;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('up', action: 'down');
    }
    _checkStartRampTimer();
    _sendCarState();
  }

  void _onGasUp() {
    setState(() {
      _gasPressed = false;
      _gasIntensity = 0.0;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('up', action: 'up');
    }
    _checkStopRampTimer();
    _sendCarState();
  }

  void _onBrakeDown() {
    HapticFeedback.lightImpact();
    setState(() {
      _brakePressed = true;
      _brakeIntensity = _initialIntensity;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('down', action: 'down');
    }
    _checkStartRampTimer();
    _sendCarState();
  }

  void _onBrakeUp() {
    setState(() {
      _brakePressed = false;
      _brakeIntensity = 0.0;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('down', action: 'up');
    }
    _checkStopRampTimer();
    _sendCarState();
  }

  void _onHandbrakeDown() {
    HapticFeedback.mediumImpact();
    setState(() => _handbrakePressed = true);
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('space', action: 'down');
    }
    _sendCarState();
  }

  void _onHandbrakeUp() {
    setState(() => _handbrakePressed = false);
    if (!_handbrakeLocked) {
      if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
        _conn.sendKey('space', action: 'up');
      }
    }
    _sendCarState();
  }

  void _onNitroDown() {
    HapticFeedback.mediumImpact();
    setState(() => _nitroPressed = true);
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('shift', action: 'down');
    }
    _sendCarState();
  }

  void _onNitroUp() {
    setState(() => _nitroPressed = false);
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('shift', action: 'up');
    }
    _sendCarState();
  }

  void _onClutchDown() {
    HapticFeedback.lightImpact();
    setState(() => _clutchPressed = true);
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('c', action: 'down');
    }
    _sendCarState();
  }

  void _onClutchUp() {
    setState(() => _clutchPressed = false);
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('c', action: 'up');
    }
    _sendCarState();
  }

  void _shiftGear(bool up) {
    HapticFeedback.selectionClick();
    setState(() {
      if (up && _gear < 6) _gear++;
      if (!up && _gear > 1) _gear--;
    });
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey(up ? 'e' : 'q', action: 'press');
    }
    final btn = up ? 'RB' : 'LB';
    _gamepadButtons.add(btn);
    _sendCarState();
    Future.delayed(const Duration(milliseconds: 120), () {
      _gamepadButtons.remove(btn);
      _sendCarState();
    });
  }

  void _onShoulder(String btn, bool isDown) {
    if (isDown) {
      HapticFeedback.lightImpact();
      _gamepadButtons.add(btn);
      if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
        _conn.sendKey(btn == 'LB' ? 'q' : 'e', action: 'down');
      }
    } else {
      _gamepadButtons.remove(btn);
      if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
        _conn.sendKey(btn == 'LB' ? 'q' : 'e', action: 'up');
      }
    }
    _sendCarState();
    if (mounted) setState(() {});
  }

  // Camera Actions & Zoom
  void _onZoom(bool zoomIn) {
    HapticFeedback.selectionClick();
    _conn.sendZoom(zoomIn ? 'in' : 'out', amount: 120);
    _conn.sendMouseScroll(zoomIn ? 120 : -120);
  }

  void _onCameraViewCycle() {
    HapticFeedback.mediumImpact();
    if (_inputMode == RacingInputMode.keyboard || _inputMode == RacingInputMode.hybrid) {
      _conn.sendKey('c', action: 'press'); // Standard PC racing camera switch
    }
    _gamepadButtons.add('Y');
    _sendCarState();
    Future.delayed(const Duration(milliseconds: 120), () {
      _gamepadButtons.remove('Y');
      _sendCarState();
    });
  }

  void _onRearCamera() {
    HapticFeedback.mediumImpact();
    _conn.sendGamepad(
      lx: 0,
      ly: 0,
      rx: 0,
      ry: -1.0, // Look back
      lt: _brakeIntensity,
      rt: _gasIntensity,
      buttons: {'R3'},
    );
    Future.delayed(const Duration(milliseconds: 350), () {
      _sendCarState();
    });
  }

  // ---------------------------------------------------------------------------
  // Center Touchpad (Mouse Rub / 360 Camera Look)
  // ---------------------------------------------------------------------------
  void _onTouchpadPointerDown(PointerDownEvent e) {
    _lastTouchpadPos = e.localPosition;
    _touchpadStartTime = DateTime.now().millisecondsSinceEpoch;
  }

  void _onTouchpadPointerMove(PointerMoveEvent e) {
    final delta = e.localPosition - _lastTouchpadPos;
    _lastTouchpadPos = e.localPosition;

    if (_touchpadIsMouse) {
      // Smooth PC Mouse Cursor
      _conn.sendMouseMove(delta.dx * 1.6, delta.dy * 1.6);
    } else {
      // Right Stick Camera Angle Rotation
      final rx = (delta.dx * 0.12).clamp(-1.0, 1.0);
      final ry = (-delta.dy * 0.12).clamp(-1.0, 1.0);
      _conn.sendGamepad(
        lx: (_preset == RacingPreset.racingStick)
            ? (_leftStickOffset.dx / _stickRadius).clamp(-1.0, 1.0)
            : (_steerLeftPressed ? -_steerLeftIntensity : (_steerRightPressed ? _steerRightIntensity : 0.0)),
        ly: 0.0,
        rx: rx,
        ry: ry,
        lt: _brakeIntensity,
        rt: _gasIntensity,
        buttons: _gamepadButtons,
      );
    }
  }

  void _onTouchpadPointerUp(PointerUpEvent e) {
    final duration = DateTime.now().millisecondsSinceEpoch - _touchpadStartTime;
    if (duration < 160) {
      if (_touchpadIsMouse) {
        _conn.sendMouseClick('left');
      }
    }
    if (!_touchpadIsMouse) {
      _sendCarState(); // Reset camera stick to center
    }
  }

  // ---------------------------------------------------------------------------
  // Quick Actions "Q" Radial / Options Menu
  // ---------------------------------------------------------------------------
  void _openQuickActionsMenu() {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF09090B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFF27272A), width: 1.5),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'VEHICLE & COCKPIT ACTIONS (Q)',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                        InkWell(
                          onTap: () => Navigator.of(ctx).pop(),
                          child: const Icon(Icons.close, color: Color(0xFF71717A), size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Actions Grid
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        _buildQuickActionTile(
                          icon: Icons.lightbulb,
                          label: 'HEADLIGHTS (L)',
                          onTap: () {
                            _conn.sendKey('l', action: 'press');
                            Navigator.of(ctx).pop();
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.volume_up,
                          label: 'HORN (H)',
                          onTap: () {
                            _conn.sendKey('h', action: 'press');
                            Navigator.of(ctx).pop();
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.replay,
                          label: 'RESET / FLIP (F)',
                          onTap: () {
                            _conn.sendKey('f', action: 'press');
                            _conn.sendKey('backspace', action: 'press');
                            Navigator.of(ctx).pop();
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.alt_route,
                          label: 'AWD / DIFF (V)',
                          onTap: () {
                            _conn.sendKey('v', action: 'press');
                            Navigator.of(ctx).pop();
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.lock,
                          label: _handbrakeLocked ? 'UNLOCK BRAKE' : 'LOCK BRAKE',
                          color: _handbrakeLocked ? const Color(0xFFEF4444) : null,
                          onTap: () {
                            setState(() {
                              _handbrakeLocked = !_handbrakeLocked;
                            });
                            setModalState(() {});
                            _sendCarState();
                            Navigator.of(ctx).pop();
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.power_settings_new,
                          label: 'ENGINE (E)',
                          onTap: () {
                            _conn.sendKey('e', action: 'press');
                            Navigator.of(ctx).pop();
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.map,
                          label: 'TELEMETRY (M)',
                          onTap: () {
                            _conn.sendKey('m', action: 'press');
                            Navigator.of(ctx).pop();
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.zoom_in,
                          label: 'ZOOM IN (+)',
                          onTap: () {
                            _onZoom(true);
                          },
                        ),
                        _buildQuickActionTile(
                          icon: Icons.zoom_out,
                          label: 'ZOOM OUT (-)',
                          onTap: () {
                            _onZoom(false);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildQuickActionTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 116,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF191920), Color(0xFF0C0C10)],
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color ?? Colors.white.withValues(alpha: 0.14), width: 1.1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color ?? Colors.white, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: color ?? Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // MAIN BUILD ROOT (Unified Home Dark Neumorphic Frame + Top-Right Presets)
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: NeuColors.bgBottom,
      body: NeuBackground(
        child: SafeArea(
          child: Column(
            children: [
              _buildTopHeader(),
              Container(height: 1, color: Colors.white.withValues(alpha: 0.08)),
              Expanded(
                child: _preset == RacingPreset.xboxDrive
                    ? XboxDriveCockpit(
                        key: _xboxDriveKey,
                        conn: _conn,
                        wheelMaxAngle: _wheelMaxAngle,
                        autoCenterSpring: _autoCenterSpring,
                        deadzone: _deadzone,
                        nonLinearity: _nonLinearity,
                        brakeStrength: _brakeStrength,
                        tiltSteering: _gyroEnabled,
                        snapCenterOnRelease: _snapCenterOnRelease,
                        tiltWheelAngle: _tiltWheelAngle,
                        hapticsEnabled: _hapticsEnabled,
                        hapticIntensity: _hapticIntensity,
                        soundEnabled: _soundEnabled,
                        paddleMode: _paddleMode,
                        outputMode: _driveOutputMode,
                        onToggleTilt: _toggleTiltSteering,
                        onRecenter: _recenterTilt,
                        onCyclePaddleMode: () {
                          setState(() => _paddleMode = _paddleMode.next());
                          _saveCockpitSettings();
                        },
                        onCycleOutputMode: () {
                          setState(() => _driveOutputMode = _driveOutputMode.next());
                          _releaseAllActiveKeys();
                          _saveCockpitSettings();
                        },
                        onOpenSettings: _showCockpitSettingsDialog,
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          return FittedBox(
                            fit: BoxFit.contain,
                            alignment: Alignment.center,
                            child: SizedBox(
                              width: 840,
                              height: 390,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  // ================= DRAGGABLE / CUSTOMIZABLE ELEMENTS =================
                                  // 1. Steering Cluster (Stick, Arrows, or Wheel)
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'steering',
                                      child: _buildSteeringSection(),
                                    ),

                                  // 2. Clutch / Secondary Pedal
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'clutch',
                                      child: _buildClutchPedalButton(),
                                    ),

                                  // 3. Nitro / Boost Lightning Button
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'nitro',
                                      child: _buildRoundButton(
                                        size: 60,
                                        icon: Icons.bolt,
                                        iconColor: _nitroPressed ? Colors.black : const Color(0xFFD4D4DC),
                                        isPressed: _nitroPressed,
                                        glowColor: Colors.white,
                                        onDown: _onNitroDown,
                                        onUp: _onNitroUp,
                                      ),
                                    ),

                                  // 4. LB Shoulder Button
                                  _buildDraggableWidget(
                                    keyId: 'lb',
                                    child: _buildRoundButton(
                                      size: 56,
                                      label: 'LB',
                                      isPressed: _gamepadButtons.contains('LB'),
                                      onDown: () => _onShoulder('LB', true),
                                      onUp: () => _onShoulder('LB', false),
                                    ),
                                  ),

                                  // 5. RB Shoulder Button
                                  _buildDraggableWidget(
                                    keyId: 'rb',
                                    child: _buildRoundButton(
                                      size: 56,
                                      label: 'RB',
                                      isPressed: _gamepadButtons.contains('RB'),
                                      onDown: () => _onShoulder('RB', true),
                                      onUp: () => _onShoulder('RB', false),
                                    ),
                                  ),

                                  // 6. Handbrake / Drift Lever Button
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'handbrake',
                                      child: _buildHandbrakeButton(),
                                    ),

                                  // 7. Gear Shifters (Shift Up & Shift Down)
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'shifters',
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _buildMicroGearButton(
                                            icon: Icons.keyboard_arrow_up,
                                            onTap: () => _shiftGear(true),
                                          ),
                                          const SizedBox(height: 12),
                                          _buildMicroGearButton(
                                            icon: Icons.keyboard_arrow_down,
                                            onTap: () => _shiftGear(false),
                                          ),
                                        ],
                                      ),
                                    ),

                                  // 8. Progressive Brake Pedal
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'brake',
                                      child: _buildProgressiveBrakePedal(),
                                    ),

                                  // 9. Progressive Accelerator / Gas Pedal
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'gas',
                                      child: _buildProgressiveGasPedal(),
                                    ),

                                  // 10. Center Navigation & Gyro Action Buttons
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'center_actions',
                                      child: _buildCenterActionButtons(),
                                    ),

                                  // 11. Center Touchpad (Mouse Rub / 360 Camera Look Surface)
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'touchpad',
                                      child: _buildCenterTouchpad(),
                                    ),

                                  // 12. Quick Actions "Q" Button
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'q_menu',
                                      child: _buildQuickMenuTrigger(),
                                    ),

                                  // 13. Camera Zoom Cluster (+ and -)
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'zoom',
                                      child: _buildZoomCluster(),
                                    ),

                                  // 14. Camera Angle View Switcher (Y) & Rear Cam
                                  if (_preset != RacingPreset.xboxFull)
                                    _buildDraggableWidget(
                                      keyId: 'cam_view',
                                      child: _buildCameraAngleCluster(),
                                    ),

                                  // ================= FULL XBOX CONTROLLER PRESET ELEMENTS =================
                                  if (_preset == RacingPreset.xboxFull) ...[
                                    _buildDraggableWidget(
                                      keyId: 'steering',
                                      child: _buildXboxStick(isLeft: true),
                                    ),
                                    _buildDraggableWidget(
                                      keyId: 'xbox_dpad',
                                      child: _buildXboxDpad(),
                                    ),
                                    _buildDraggableWidget(
                                      keyId: 'xbox_rstick',
                                      child: _buildXboxStick(isLeft: false),
                                    ),
                                    _buildDraggableWidget(
                                      keyId: 'xbox_abxy',
                                      child: _buildXboxAbxyCluster(),
                                    ),
                                    _buildDraggableWidget(
                                      keyId: 'brake',
                                      child: _buildRoundButton(
                                        size: 64,
                                        label: 'LT',
                                        isPressed: _brakePressed,
                                        onDown: _onBrakeDown,
                                        onUp: _onBrakeUp,
                                      ),
                                    ),
                                    _buildDraggableWidget(
                                      keyId: 'gas',
                                      child: _buildRoundButton(
                                        size: 64,
                                        label: 'RT',
                                        isPressed: _gasPressed,
                                        onDown: _onGasDown,
                                        onUp: _onGasUp,
                                      ),
                                    ),
                                  ],

                                  // Top Status HUD
                                  Positioned(
                                    top: 10,
                                    left: 270,
                                    right: 270,
                                    child: _buildCenterHud(),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Top Header: Monochrome Dark Neumorphic + Top-Right Preset Selector Pills
  // ---------------------------------------------------------------------------
  Widget _buildTopHeader() {
    final bool isConn = _conn.isConnected;

    return Container(
      height: 46,
      color: TruckColors.headerBg,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          // Back / Home Pill
          GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: NeuWell(
              borderRadius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 12),
                  SizedBox(width: 5),
                  Text(
                    'EXIT',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Monochrome Connection / Latency Pill
          NeuWell(
            borderRadius: 12,
            lit: isConn,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isConn ? Colors.white : NeuColors.textMuted,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  isConn ? '${_conn.latencyMs}ms' : 'OFFLINE',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: isConn ? Colors.white : NeuColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Top-Right Scrollable Preset Bar + Tools
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Preset Switcher Pill Group (STICK · ARROWS · WHEEL · DRIVE · PAD · ETS2)
                    NeuWell(
                      borderRadius: 12,
                      padding: const EdgeInsets.all(3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildPresetPill(RacingPreset.racingStick, 'STICK'),
                          _buildPresetPill(RacingPreset.racingArrows, 'ARROWS'),
                          _buildPresetPill(RacingPreset.racingWheel, 'WHEEL'),
                          _buildPresetPill(RacingPreset.xboxDrive, 'DRIVE'),
                          _buildPresetPill(RacingPreset.xboxFull, 'PAD'),
                          _buildEts2Pill(),
                        ],
                      ),
                    ),

                    if (_preset != RacingPreset.xboxDrive) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.mediumImpact();
                          setState(() => _isEditMode = !_isEditMode);
                          if (!_isEditMode) _saveCustomLayout();
                        },
                        child: Container(
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: _isEditMode ? Colors.white : TruckColors.stepBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _isEditMode ? Colors.white : TruckColors.border,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _isEditMode ? Icons.check : Icons.open_with_rounded,
                                color: _isEditMode ? Colors.black : Colors.white,
                                size: 12,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _isEditMode ? 'SAVE' : 'EDIT',
                                style: TextStyle(
                                  color: _isEditMode ? Colors.black : Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_isEditMode) ...[
                        const SizedBox(width: 5),
                        GestureDetector(
                          onTap: _resetLayoutToDefaults,
                          child: Container(
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 9),
                            decoration: BoxDecoration(
                              color: const Color(0xFF201014),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: TruckColors.red500),
                            ),
                            alignment: Alignment.center,
                            child: const Text(
                              'RESET',
                              style: TextStyle(
                                color: TruckColors.red500,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            if (_inputMode == RacingInputMode.hybrid) {
                              _inputMode = RacingInputMode.keyboard;
                            } else if (_inputMode == RacingInputMode.keyboard) {
                              _inputMode = RacingInputMode.gamepad;
                            } else {
                              _inputMode = RacingInputMode.hybrid;
                            }
                          });
                          _releaseAllActiveKeys();
                        },
                        child: Container(
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          decoration: BoxDecoration(
                            color: TruckColors.stepBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: TruckColors.border),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            _inputMode == RacingInputMode.hybrid
                                ? 'HYBRID'
                                : _inputMode == RacingInputMode.keyboard
                                    ? 'KEYS'
                                    : 'XBOX',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'Wheel Lock & Driving Settings',
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _showCockpitSettingsDialog();
                        },
                        child: Container(
                          width: 32,
                          height: 30,
                          decoration: BoxDecoration(
                            color: TruckColors.stepBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: TruckColors.border),
                          ),
                          child: const Icon(Icons.settings_outlined, color: Colors.white, size: 16),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPresetPill(RacingPreset p, String label) {
    final bool isActive = _preset == p;
    return GestureDetector(
      onTap: () {
        if (_preset == p) return;
        HapticFeedback.selectionClick();
        setState(() {
          _preset = p;
          _isEditMode = false;
          _leftStickOffset = Offset.zero;
          _rightStickOffset = Offset.zero;
          _steeringAngleDeg = 0.0;
          _steerLeftPressed = false;
          _steerRightPressed = false;
          _steerLeftIntensity = 0.0;
          _steerRightIntensity = 0.0;
        });
        _tiltWheelAngle.value = 0.0;
        _xboxDriveKey.currentState?.neutralizeAll();
        _releaseAllActiveKeys();
        _saveCockpitSettings();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        margin: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(
          color: isActive ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            color: isActive ? Colors.black : NeuColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildEts2Pill() {
    return GestureDetector(
      onTap: _switchToEts2Cockpit,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        margin: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
        ),
        child: const Text(
          'ETS2',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            color: NeuColors.textSecondary,
          ),
        ),
      ),
    );
  }

  void _showCockpitSettingsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: TruckColors.panelBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
          ),
          title: const Text(
            'Driving & Wheel Lock Settings',
            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: 450,
            height: 310,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  WheelLockSelector(
                    wheelMaxAngle: _wheelMaxAngle,
                    onChanged: (deg) {
                      final double halfLock = deg / 2.0;
                      setState(() {
                        _wheelMaxAngle = deg;
                        _steeringAngleDeg = _steeringAngleDeg.clamp(-halfLock, halfLock);
                      });
                      setDlg(() {});
                      _saveCockpitSettings();
                    },
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'GEAR SHIFT PADDLE MAPPING (XBOX)',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: XboxGearPaddleMode.values.map((m) {
                      final bool sel = m == _paddleMode;
                      return ChoiceChip(
                        label: Text(
                          m.label,
                          style: TextStyle(
                            color: sel ? Colors.black : TruckColors.slate300,
                            fontSize: 10.5,
                            fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                          ),
                        ),
                        selected: sel,
                        selectedColor: Colors.white,
                        backgroundColor: TruckColors.stepBg,
                        onSelected: (_) {
                          setState(() => _paddleMode = m);
                          setDlg(() {});
                          _saveCockpitSettings();
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'PEDAL & OUTPUT MODE',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: XboxDriveOutputMode.values.map((m) {
                      final bool sel = m == _driveOutputMode;
                      return ChoiceChip(
                        label: Text(
                          m.label,
                          style: TextStyle(
                            color: sel ? Colors.black : TruckColors.slate300,
                            fontSize: 10.5,
                            fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                          ),
                        ),
                        selected: sel,
                        selectedColor: Colors.white,
                        backgroundColor: TruckColors.stepBg,
                        onSelected: (_) {
                          setState(() => _driveOutputMode = m);
                          setDlg(() {});
                          _releaseAllActiveKeys();
                          _saveCockpitSettings();
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Text('Auto-center spring: $_autoCenterSpring%', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _autoCenterSpring.toDouble(),
                    min: 0,
                    max: 100,
                    activeColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _autoCenterSpring = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveCockpitSettings(),
                  ),
                  Text('Center deadzone: $_deadzone%', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _deadzone.toDouble(),
                    min: 0,
                    max: 15,
                    activeColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _deadzone = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveCockpitSettings(),
                  ),
                  Text('Steering curve: ${_nonLinearity.toStringAsFixed(1)}x', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _nonLinearity,
                    min: 1.0,
                    max: 2.5,
                    divisions: 15,
                    activeColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _nonLinearity = v);
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveCockpitSettings(),
                  ),
                  Text('Max Brake Strength: $_brakeStrength%', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _brakeStrength.toDouble(),
                    min: 20,
                    max: 100,
                    divisions: 16,
                    activeColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _brakeStrength = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveCockpitSettings(),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Straighten In-Game Tires on Release', style: TextStyle(color: Colors.white, fontSize: 13)),
                    subtitle: const Text(
                      'Immediately center PC steering axis when letting go of the wheel',
                      style: TextStyle(color: TruckColors.slate400, fontSize: 10.5),
                    ),
                    value: _snapCenterOnRelease,
                    activeThumbColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _snapCenterOnRelease = v);
                      setDlg(() {});
                      _saveCockpitSettings();
                    },
                  ),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: Text(
                      'ETS2 Note: Set PC game Controller Subtype to "Wheel" and Steering Axis to Joy X so in-game tires return 1:1 to center.',
                      style: TextStyle(color: TruckColors.slate400, fontSize: 10),
                    ),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tilt Steering (Gravity Sensor)', style: TextStyle(color: Colors.white, fontSize: 13)),
                    value: _gyroEnabled,
                    activeThumbColor: Colors.white,
                    onChanged: (_) async {
                      await _toggleTiltSteering();
                      setDlg(() {});
                    },
                  ),
                  Text('Tilt range: ±$_tiltRange° phone rotation', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _tiltRange.toDouble(),
                    min: 30,
                    max: 180,
                    divisions: 30,
                    activeColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _tiltRange = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveCockpitSettings(),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Haptic Feedback', style: TextStyle(color: Colors.white, fontSize: 13)),
                    value: _hapticsEnabled,
                    activeThumbColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _hapticsEnabled = v);
                      setDlg(() {});
                      _saveCockpitSettings();
                    },
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Cockpit Sound Effects', style: TextStyle(color: Colors.white, fontSize: 13)),
                    value: _soundEnabled,
                    activeThumbColor: Colors.white,
                    onChanged: (v) {
                      setState(() => _soundEnabled = v);
                      _sound.setConfig(enabled: v);
                      setDlg(() {});
                      _saveCockpitSettings();
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                setState(() {
                  _wheelMaxAngle = 900;
                  _autoCenterSpring = 75;
                  _deadzone = 2;
                  _nonLinearity = 1.2;
                  _brakeStrength = 100;
                  _tiltRange = 90;
                  _hapticsEnabled = true;
                  _soundEnabled = true;
                  _snapCenterOnRelease = true;
                  _paddleMode = XboxGearPaddleMode.rbLb;
                  _driveOutputMode = XboxDriveOutputMode.xboxOnly;
                });
                setDlg(() {});
                _saveCockpitSettings();
              },
              child: const Text('Reset Defaults', style: TextStyle(color: TruckColors.slate400)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Draggable Customizable Widget Wrapper
  // ---------------------------------------------------------------------------
  Widget _buildDraggableWidget({
    required String keyId,
    required Widget child,
  }) {
    final offset = _positions[keyId] ?? _defaultPositions[keyId] ?? Offset.zero;

    if (!_isEditMode) {
      return Positioned(
        left: offset.dx,
        top: offset.dy,
        child: child,
      );
    }

    // Edit Mode: draggable container with accent bounding outline
    return Positioned(
      left: offset.dx,
      top: offset.dy,
      child: GestureDetector(
        onPanUpdate: (details) {
          setState(() {
            final newX = (offset.dx + details.delta.dx).clamp(0.0, 780.0);
            final newY = (offset.dy + details.delta.dy).clamp(30.0, 320.0);
            _positions[keyId] = Offset(newX, newY);
          });
        },
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white, width: 1.5),
            borderRadius: BorderRadius.circular(10),
            color: Colors.white.withValues(alpha: 0.08),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              child,
              Positioned(
                top: -8,
                right: -8,
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.drag_indicator, color: Colors.black, size: 10),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Center HUD (Cockpit display)
  // ---------------------------------------------------------------------------
  Widget _buildCenterHud() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF09090B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF1E1E24)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'GEAR: $_gear',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Center(
              child: Text(
                _gasPressed
                    ? 'THROTTLE: ${(_gasIntensity * 100).toInt()}%'
                    : _brakePressed
                        ? 'BRAKE: ${(_brakeIntensity * 100).toInt()}%'
                        : _steerLeftPressed
                            ? 'STEER LEFT: ${(_steerLeftIntensity * 100).toInt()}%'
                            : _steerRightPressed
                                ? 'STEER RIGHT: ${(_steerRightIntensity * 100).toInt()}%'
                                : 'LOCK: ${formatWheelTurns(_wheelMaxAngle)}T ($_wheelMaxAngle°)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: (_gasPressed || _brakePressed || _steerLeftPressed || _steerRightPressed)
                      ? Colors.white
                      : NeuColors.textSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${_conn.latencyMs}ms',
            style: const TextStyle(
              color: Color(0xFF71717A),
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Steering Control Selector (Stick, Wheel, or Discrete Arrows)
  // ---------------------------------------------------------------------------
  Widget _buildSteeringSection() {
    if (_preset == RacingPreset.racingStick) {
      return _buildAnalogJoystick();
    } else if (_preset == RacingPreset.racingWheel) {
      return _buildInteractiveWheelDisc();
    } else {
      return _buildSteeringArrowButtons();
    }
  }

  // Analog Joystick Steering
  Widget _buildAnalogJoystick() {
    const double outerSize = 126.0;
    const double knobSize = 56.0;
    const center = Offset(outerSize / 2, outerSize / 2);

    return Listener(
      onPointerDown: (e) {
        HapticFeedback.selectionClick();
        _updateLeftStick(e.localPosition - center);
      },
      onPointerMove: (e) => _updateLeftStick(e.localPosition - center),
      onPointerUp: (_) {
        setState(() => _leftStickOffset = Offset.zero);
        _sendCarState();
      },
      onPointerCancel: (_) {
        setState(() => _leftStickOffset = Offset.zero);
        _sendCarState();
      },
      child: Container(
        width: outerSize,
        height: outerSize,
        decoration: BoxDecoration(
          color: const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF3F3F46), width: 3.0),
        ),
        alignment: Alignment.center,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: outerSize - 32,
              height: outerSize - 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF27272A), width: 1.5),
              ),
            ),
            Transform.translate(
              offset: _leftStickOffset,
              child: Container(
                width: knobSize,
                height: knobSize,
                decoration: BoxDecoration(
                  color: const Color(0xFF3F3F46),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF71717A), width: 2.0),
                ),
                alignment: Alignment.center,
                child: Container(
                  width: knobSize * 0.45,
                  height: knobSize * 0.45,
                  decoration: const BoxDecoration(
                    color: Color(0xFF27272A),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _updateLeftStick(Offset rawDelta) {
    final dist = rawDelta.distance;
    final clamped = dist > _stickRadius ? rawDelta * (_stickRadius / dist) : rawDelta;
    setState(() => _leftStickOffset = clamped);
    _sendCarState();
  }

  // Interactive Wheel Disc (Synced with Customizable Wheel Rotation Lock & Tilt)
  Widget _buildInteractiveWheelDisc() {
    const double size = 126.0;
    final double halfLock = _wheelMaxAngle / 2.0;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if (_gyroEnabled) return;
        _springAnimCtrl.stop();
        _isWheelSpringing = false;
        _isSteeringTouched = true;
        final center = Offset(size / 2, size / 2);
        final touch = e.localPosition - center;
        _lastTouchAngle = atan2(touch.dy, touch.dx);
        HapticFeedback.selectionClick();
      },
      onPointerMove: (e) {
        if (!_isSteeringTouched || _gyroEnabled) return;
        final center = Offset(size / 2, size / 2);
        final touch = e.localPosition - center;
        final currentTouchAngle = atan2(touch.dy, touch.dx);

        double delta = currentTouchAngle - _lastTouchAngle;
        if (delta > pi) delta -= 2 * pi;
        if (delta < -pi) delta += 2 * pi;

        final degDelta = delta * (180.0 / pi);
        setState(() {
          _steeringAngleDeg = (_steeringAngleDeg + degDelta).clamp(-halfLock, halfLock);
          _lastTouchAngle = currentTouchAngle;
        });
        _sendCarState();
      },
      onPointerUp: (_) => _releaseWheelDisc(),
      onPointerCancel: (_) => _releaseWheelDisc(),
      child: SizedBox(
        width: size,
        height: size,
        child: Transform.rotate(
          angle: _steeringAngleDeg * (pi / 180.0),
          child: CustomPaint(
            painter: _RealisticSteeringWheelPainter(),
          ),
        ),
      ),
    );
  }

  void _releaseWheelDisc() {
    if (_gyroEnabled) return;
    _isSteeringTouched = false;
    if (_autoCenterSpring <= 0) return;
    _isWheelSpringing = true;
    if (_snapCenterOnRelease) {
      _sendCarState(overrideZeroWheel: true);
    }
    _springAnim = Tween<double>(begin: _steeringAngleDeg, end: 0.0).animate(
      CurvedAnimation(parent: _springAnimCtrl, curve: Curves.easeOutCubic),
    );
    _springAnimCtrl.forward(from: 0.0);
  }

  // Dedicated Left & Right Arrow Buttons with Progressive Sensitivity
  Widget _buildSteeringArrowButtons() {
    const double btnSize = 74.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Listener(
          onPointerDown: (_) => _onLeftSteerDown(),
          onPointerUp: (_) => _onLeftSteerUp(),
          onPointerCancel: (_) => _onLeftSteerUp(),
          child: _buildProgressiveDirectionButton(
            size: btnSize,
            isLeft: true,
            isPressed: _steerLeftPressed,
            intensity: _steerLeftIntensity,
          ),
        ),
        const SizedBox(width: 14),
        Listener(
          onPointerDown: (_) => _onRightSteerDown(),
          onPointerUp: (_) => _onRightSteerUp(),
          onPointerCancel: (_) => _onRightSteerUp(),
          child: _buildProgressiveDirectionButton(
            size: btnSize,
            isLeft: false,
            isPressed: _steerRightPressed,
            intensity: _steerRightIntensity,
          ),
        ),
      ],
    );
  }

  Widget _buildProgressiveDirectionButton({
    required double size,
    required bool isLeft,
    required bool isPressed,
    required double intensity,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 60),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isPressed
            ? Color.lerp(const Color(0xFF27272A), const Color(0xFF3F3F46), intensity)
            : const Color(0xFF1C1C21),
        shape: BoxShape.circle,
        border: Border.all(
          color: isPressed
              ? Color.lerp(const Color(0xFF71717A), Colors.white, intensity)!
              : const Color(0xFF3F3F46),
          width: isPressed ? 2.5 : 2.0,
        ),
        boxShadow: isPressed
            ? [
                BoxShadow(
                  color: Colors.white.withAlpha((intensity * 80).toInt()),
                  blurRadius: 10 + (intensity * 6),
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: size - 18,
            height: size - 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: isPressed ? const Color(0xFF52525B) : const Color(0xFF27272A),
                width: 1.2,
              ),
            ),
          ),
          Icon(
            isLeft ? Icons.arrow_back_ios_new : Icons.arrow_forward_ios,
            size: size * 0.36,
            color: isPressed
                ? Color.lerp(const Color(0xFFE4E4E7), Colors.white, intensity)
                : const Color(0xFFA1A1AA),
          ),
          if (isPressed && intensity > 0.35)
            Positioned(
              bottom: 6,
              child: Text(
                '${(intensity * 100).toInt()}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 7.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Center Touchpad (Mouse Rub Area / 360 Camera Rotation Surface)
  // ---------------------------------------------------------------------------
  Widget _buildCenterTouchpad() {
    const double width = 190.0;
    const double height = 125.0;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF0D0D10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF27272A), width: 1.5),
      ),
      child: Stack(
        children: [
          // Touch surface listener
          Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onTouchpadPointerDown,
            onPointerMove: _onTouchpadPointerMove,
            onPointerUp: _onTouchpadPointerUp,
            child: SizedBox(
              width: width,
              height: height,
              child: CustomPaint(
                painter: _TouchpadGridPainter(),
              ),
            ),
          ),

          // Header Mode Switcher (CAM LOOK vs MOUSE)
          Positioned(
            top: 4,
            left: 6,
            right: 6,
            child: Row(
              children: [
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _touchpadIsMouse = !_touchpadIsMouse;
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1C1C21),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF3F3F46)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _touchpadIsMouse ? Icons.mouse : Icons.threed_rotation,
                          size: 10,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _touchpadIsMouse ? 'MOUSE LOOK' : 'CAM LOOK (RS)',
                          style: const TextStyle(
                            color: Color(0xFFE4E4E7),
                            fontSize: 7.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                const Expanded(
                  child: Text(
                    'RUB TO ROTATE',
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFF52525B),
                      fontSize: 7.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Quick Actions "Q" Trigger Button (Monochrome Dark Neumorphic)
  // ---------------------------------------------------------------------------
  Widget _buildQuickMenuTrigger() {
    return InkWell(
      onTap: _openQuickActionsMenu,
      borderRadius: BorderRadius.circular(25),
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1A1A22), Color(0xFF0A0A0E)],
          ),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.45), width: 1.6),
          boxShadow: [
            BoxShadow(
              color: Colors.white.withValues(alpha: 0.08),
              blurRadius: 8,
            ),
          ],
        ),
        alignment: Alignment.center,
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Q',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 16,
                letterSpacing: 0.5,
              ),
            ),
            Text(
              'MENU',
              style: TextStyle(
                color: NeuColors.textSecondary,
                fontWeight: FontWeight.bold,
                fontSize: 6.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Camera Zoom Cluster (+ and - buttons)
  // ---------------------------------------------------------------------------
  Widget _buildZoomCluster() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => _onZoom(true),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(
                color: Color(0xFF1C1C21),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.zoom_in, color: Colors.white, size: 16),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: () => _onZoom(false),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(
                color: Color(0xFF1C1C21),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.zoom_out, color: Colors.white, size: 16),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Camera Angle Cluster (Cycle View Y & Rear Camera)
  // ---------------------------------------------------------------------------
  Widget _buildCameraAngleCluster() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Camera View Cycle (Y button / C key)
        InkWell(
          onTap: _onCameraViewCycle,
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C21),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF3F3F46), width: 1.5),
            ),
            alignment: Alignment.center,
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.videocam, color: Color(0xFFE4E4E7), size: 16),
                Text(
                  'CAM (Y)',
                  style: TextStyle(
                    color: Color(0xFFA1A1AA),
                    fontSize: 6.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Rear View Camera
        InkWell(
          onTap: _onRearCamera,
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C21),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF3F3F46), width: 1.5),
            ),
            alignment: Alignment.center,
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.flip_camera_android, color: Color(0xFFE4E4E7), size: 16),
                Text(
                  'REAR',
                  style: TextStyle(
                    color: Color(0xFFA1A1AA),
                    fontSize: 6.5,
                    fontWeight: FontWeight.bold,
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
  // Pedals & Buttons (Clutch, Handbrake, Micro Shifters, Progressive Pedals)
  // ---------------------------------------------------------------------------
  Widget _buildClutchPedalButton() {
    const double size = 56.0;

    return Listener(
      onPointerDown: (_) => _onClutchDown(),
      onPointerUp: (_) => _onClutchUp(),
      onPointerCancel: (_) => _onClutchUp(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 60),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: _clutchPressed ? const Color(0xFF3F3F46) : const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(
            color: _clutchPressed ? Colors.white : const Color(0xFF3F3F46),
            width: 2.0,
          ),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (int i = 0; i < 3; i++)
              Container(
                width: 24,
                height: 3,
                margin: const EdgeInsets.symmetric(vertical: 2),
                decoration: BoxDecoration(
                  color: _clutchPressed ? Colors.white : const Color(0xFF71717A),
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHandbrakeButton() {
    const double size = 64.0;
    final bool active = _handbrakePressed || _handbrakeLocked;

    return Listener(
      onPointerDown: (_) => _onHandbrakeDown(),
      onPointerUp: (_) => _onHandbrakeUp(),
      onPointerCancel: (_) => _onHandbrakeUp(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 60),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: active ? const Color(0xFF3F3F46) : const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(
            color: active ? const Color(0xFFEF4444) : const Color(0xFF3F3F46),
            width: 2.0,
          ),
          boxShadow: active
              ? const [
                  BoxShadow(
                    color: Color(0x66EF4444),
                    blurRadius: 10,
                    spreadRadius: 2,
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: CustomPaint(
          size: const Size(32, 32),
          painter: _HandbrakeIconPainter(
            color: active ? const Color(0xFFEF4444) : const Color(0xFFD4D4D8),
          ),
        ),
      ),
    );
  }

  Widget _buildMicroGearButton({required IconData icon, required VoidCallback onTap}) {
    const double size = 36.0;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(size / 2),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF3F3F46), width: 1.5),
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: const Color(0xFFD4D4D8), size: 20),
      ),
    );
  }

  Widget _buildProgressiveBrakePedal() {
    const double size = 88.0;

    return Listener(
      onPointerDown: (_) => _onBrakeDown(),
      onPointerUp: (_) => _onBrakeUp(),
      onPointerCancel: (_) => _onBrakeUp(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 60),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: _brakePressed
              ? Color.lerp(const Color(0xFF27272A), const Color(0xFF3F3F46), _brakeIntensity)
              : const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(
            color: _brakePressed
                ? Color.lerp(const Color(0xFF71717A), const Color(0xFFEF4444), _brakeIntensity)!
                : const Color(0xFF3F3F46),
            width: _brakePressed ? 2.5 : 2.0,
          ),
          boxShadow: _brakePressed
              ? [
                  BoxShadow(
                    color: const Color(0xFFEF4444).withAlpha((_brakeIntensity * 100).toInt()),
                    blurRadius: 10 + (_brakeIntensity * 6),
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: size - 22,
              height: size - 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: _brakePressed ? const Color(0xFF52525B) : const Color(0xFF27272A),
                  width: 1.2,
                ),
              ),
            ),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < 3; i++)
                  Container(
                    width: 38,
                    height: 5,
                    margin: const EdgeInsets.symmetric(vertical: 2.5),
                    decoration: BoxDecoration(
                      color: _brakePressed
                          ? Color.lerp(const Color(0xFFA1A1AA), Colors.white, _brakeIntensity)
                          : const Color(0xFF71717A),
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                if (_brakePressed)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '${(_brakeIntensity * 100).toInt()}%',
                      style: TextStyle(
                        color: _brakeIntensity > 0.8 ? const Color(0xFFEF4444) : Colors.white,
                        fontSize: 8,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressiveGasPedal() {
    const double width = 80.0;
    const double height = 114.0;

    return Listener(
      onPointerDown: (_) => _onGasDown(),
      onPointerUp: (_) => _onGasUp(),
      onPointerCancel: (_) => _onGasUp(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 60),
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: _gasPressed
              ? Color.lerp(const Color(0xFF27272A), const Color(0xFF3F3F46), _gasIntensity)
              : const Color(0xFF1C1C21),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(24),
            topRight: Radius.circular(38),
            bottomLeft: Radius.circular(38),
            bottomRight: Radius.circular(38),
          ),
          border: Border.all(
            color: _gasPressed
                ? Color.lerp(const Color(0xFF71717A), const Color(0xFF10B981), _gasIntensity)!
                : const Color(0xFF3F3F46),
            width: _gasPressed ? 2.5 : 2.0,
          ),
          boxShadow: _gasPressed
              ? [
                  BoxShadow(
                    color: const Color(0xFF10B981).withAlpha((_gasIntensity * 100).toInt()),
                    blurRadius: 10 + (_gasIntensity * 6),
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (int i = 0; i < 5; i++)
              Container(
                width: 36,
                height: 4.5,
                margin: const EdgeInsets.symmetric(vertical: 2.5),
                decoration: BoxDecoration(
                  color: _gasPressed
                      ? Color.lerp(const Color(0xFFA1A1AA), Colors.white, _gasIntensity)
                      : const Color(0xFF71717A),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            if (_gasPressed)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '${(_gasIntensity * 100).toInt()}%',
                  style: TextStyle(
                    color: _gasIntensity > 0.8 ? const Color(0xFF10B981) : Colors.white,
                    fontSize: 8.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Full Xbox Controller Specific Widgets
  // ---------------------------------------------------------------------------
  Widget _buildXboxStick({required bool isLeft}) {
    const double size = 110.0;
    const double knobSize = 50.0;
    const center = Offset(size / 2, size / 2);
    final offset = isLeft ? _leftStickOffset : _rightStickOffset;

    return Listener(
      onPointerDown: (e) {
        HapticFeedback.selectionClick();
        _updateXboxStick(isLeft, e.localPosition - center);
      },
      onPointerMove: (e) => _updateXboxStick(isLeft, e.localPosition - center),
      onPointerUp: (_) {
        setState(() {
          if (isLeft) {
            _leftStickOffset = Offset.zero;
          } else {
            _rightStickOffset = Offset.zero;
          }
        });
        _sendCarState();
      },
      onPointerCancel: (_) {
        setState(() {
          if (isLeft) {
            _leftStickOffset = Offset.zero;
          } else {
            _rightStickOffset = Offset.zero;
          }
        });
        _sendCarState();
      },
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF3F3F46), width: 2.5),
        ),
        alignment: Alignment.center,
        child: Transform.translate(
          offset: offset,
          child: Container(
            width: knobSize,
            height: knobSize,
            decoration: BoxDecoration(
              color: const Color(0xFF3F3F46),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF71717A), width: 2.0),
            ),
            alignment: Alignment.center,
            child: Text(
              isLeft ? 'LS' : 'RS',
              style: const TextStyle(
                color: Color(0xFFD4D4D8),
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _updateXboxStick(bool isLeft, Offset rawDelta) {
    final dist = rawDelta.distance;
    final clamped = dist > _stickRadius ? rawDelta * (_stickRadius / dist) : rawDelta;
    setState(() {
      if (isLeft) {
        _leftStickOffset = clamped;
      } else {
        _rightStickOffset = clamped;
      }
    });
    _sendCarState();
  }

  Widget _buildXboxDpad() {
    const double btnSize = 34.0;

    return SizedBox(
      width: btnSize * 3,
      height: btnSize * 3,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: btnSize,
            child: _buildDpadBtn('UP', Icons.arrow_drop_up, btnSize),
          ),
          Positioned(
            bottom: 0,
            left: btnSize,
            child: _buildDpadBtn('DOWN', Icons.arrow_drop_down, btnSize),
          ),
          Positioned(
            top: btnSize,
            left: 0,
            child: _buildDpadBtn('LEFT', Icons.arrow_left, btnSize),
          ),
          Positioned(
            top: btnSize,
            right: 0,
            child: _buildDpadBtn('RIGHT', Icons.arrow_right, btnSize),
          ),
        ],
      ),
    );
  }

  Widget _buildDpadBtn(String id, IconData icon, double size) {
    final isDown = _gamepadButtons.contains(id);

    return Listener(
      onPointerDown: (_) {
        HapticFeedback.selectionClick();
        _gamepadButtons.add(id);
        _sendCarState();
        setState(() {});
      },
      onPointerUp: (_) {
        _gamepadButtons.remove(id);
        _sendCarState();
        setState(() {});
      },
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isDown ? const Color(0xFF3F3F46) : const Color(0xFF1C1C21),
          border: Border.all(color: const Color(0xFF3F3F46)),
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }

  Widget _buildXboxAbxyCluster() {
    const double btnSize = 42.0;

    return SizedBox(
      width: btnSize * 3,
      height: btnSize * 3,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: btnSize,
            child: _buildAbxyBtn('Y', const Color(0xFFFBBF24), btnSize),
          ),
          Positioned(
            bottom: 0,
            left: btnSize,
            child: _buildAbxyBtn('A', const Color(0xFF10B981), btnSize),
          ),
          Positioned(
            top: btnSize,
            left: 0,
            child: _buildAbxyBtn('X', const Color(0xFF38BDF8), btnSize),
          ),
          Positioned(
            top: btnSize,
            right: 0,
            child: _buildAbxyBtn('B', const Color(0xFFEF4444), btnSize),
          ),
        ],
      ),
    );
  }

  Widget _buildAbxyBtn(String label, Color color, double size) {
    final isDown = _gamepadButtons.contains(label);

    return Listener(
      onPointerDown: (_) {
        HapticFeedback.lightImpact();
        _gamepadButtons.add(label);
        _sendCarState();
        setState(() {});
      },
      onPointerUp: (_) {
        _gamepadButtons.remove(label);
        _sendCarState();
        setState(() {});
      },
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isDown ? color : const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 2.0),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: isDown ? Colors.black : color,
            fontSize: 14,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }

  // 3 Center Action Buttons (Matching Reference Images 1 & 2: Back, Gyro Toggle, Play/Start)
  Widget _buildCenterActionButtons() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. Rear View / Look Back
        _buildRoundButton(
          size: 46,
          icon: Icons.arrow_back,
          onDown: _onRearCamera,
          onUp: () {},
        ),
        const SizedBox(width: 18),

        // 2. Gyroscope / Real Gravity Tilt Steering Toggle
        _buildRoundButton(
          size: 46,
          icon: Icons.screen_rotation,
          isPressed: _gyroEnabled,
          onDown: _toggleTiltSteering,
          onUp: () {},
        ),
        const SizedBox(width: 18),

        // 3. Play / Pause / Start Button
        _buildRoundButton(
          size: 46,
          icon: Icons.play_arrow,
          onDown: () {
            HapticFeedback.lightImpact();
            _conn.sendGamepad(
              lx: 0,
              ly: 0,
              rx: 0,
              ry: 0,
              lt: _brakeIntensity,
              rt: _gasIntensity,
              buttons: {'START'},
            );
            _conn.sendKey('enter', action: 'press');
          },
          onUp: () {},
        ),
      ],
    );
  }

  Widget _buildRoundButton({
    required double size,
    String? label,
    IconData? icon,
    Color? iconColor,
    double? iconSize,
    bool isPressed = false,
    Color? glowColor,
    required VoidCallback onDown,
    required VoidCallback onUp,
  }) {
    return Listener(
      onPointerDown: (_) => onDown(),
      onPointerUp: (_) => onUp(),
      onPointerCancel: (_) => onUp(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 60),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isPressed ? const Color(0xFF3F3F46) : const Color(0xFF1C1C21),
          shape: BoxShape.circle,
          border: Border.all(
            color: isPressed ? (glowColor ?? Colors.white) : const Color(0xFF3F3F46),
            width: isPressed ? 2.5 : 2.0,
          ),
        ),
        alignment: Alignment.center,
        child: label != null
            ? Text(
                label,
                style: TextStyle(
                  color: isPressed ? Colors.white : const Color(0xFFE4E4E7),
                  fontWeight: FontWeight.w900,
                  fontSize: size * 0.35,
                  letterSpacing: 0.5,
                ),
              )
            : Icon(
                icon,
                color: isPressed ? Colors.white : (iconColor ?? const Color(0xFFD4D4D8)),
                size: iconSize ?? (size * 0.44),
              ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Custom Painters (Touchpad Grid, Handbrake Silhouette, Realistic Steering Wheel)
// ---------------------------------------------------------------------------
class _TouchpadGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF1E1E24)
      ..strokeWidth = 1.0;

    // Subtle center crosshair
    final center = Offset(size.width / 2, size.height / 2 + 6);
    canvas.drawLine(Offset(center.dx - 12, center.dy), Offset(center.dx + 12, center.dy), paint);
    canvas.drawLine(Offset(center.dx, center.dy - 12), Offset(center.dx, center.dy + 12), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _HandbrakeIconPainter extends CustomPainter {
  final Color color;
  const _HandbrakeIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawLine(Offset(size.width * 0.2, size.height * 0.8), Offset(size.width * 0.85, size.height * 0.8), paint);

    final pivotPath = Path()
      ..moveTo(size.width * 0.25, size.height * 0.8)
      ..lineTo(size.width * 0.35, size.height * 0.6)
      ..lineTo(size.width * 0.45, size.height * 0.8)
      ..close();
    canvas.drawPath(pivotPath, fillPaint);

    canvas.drawLine(Offset(size.width * 0.35, size.height * 0.65), Offset(size.width * 0.72, size.height * 0.22), paint..strokeWidth = 3.2);

    canvas.drawLine(
      Offset(size.width * 0.62, size.height * 0.34),
      Offset(size.width * 0.76, size.height * 0.17),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(Offset(size.width * 0.79, size.height * 0.13), 2.2, fillPaint);
  }

  @override
  bool shouldRepaint(covariant _HandbrakeIconPainter oldDelegate) => oldDelegate.color != color;
}

class _RealisticSteeringWheelPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = size.width / 2 - 3;
    final innerRadius = outerRadius - 18;

    final rimPaint = Paint()
      ..color = const Color(0xFF18181B)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, outerRadius, rimPaint);

    final rimBorder = Paint()
      ..color = const Color(0xFF3F3F46)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawCircle(center, outerRadius, rimBorder);

    final innerHole = Paint()
      ..color = const Color(0xFF000000)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, innerRadius, innerHole);

    final innerBorder = Paint()
      ..color = const Color(0xFF27272A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, innerRadius, innerBorder);

    final stripePaint = Paint()
      ..color = const Color(0xFFD4D4D8)
      ..style = PaintingStyle.fill;
    final stripeRect = Rect.fromCenter(
      center: Offset(center.dx, center.dy - outerRadius + 9),
      width: 10,
      height: 18,
    );
    canvas.drawRect(stripeRect, stripePaint);

    final spokePaint = Paint()
      ..color = const Color(0xFF27272A)
      ..style = PaintingStyle.fill;

    canvas.drawRect(Rect.fromLTRB(center.dx - innerRadius, center.dy - 8, center.dx - 18, center.dy + 8), spokePaint);
    canvas.drawRect(Rect.fromLTRB(center.dx + 18, center.dy - 8, center.dx + innerRadius, center.dy + 8), spokePaint);
    canvas.drawRect(Rect.fromLTRB(center.dx - 8, center.dy + 18, center.dx + 8, center.dy + innerRadius), spokePaint);

    final hubFill = Paint()
      ..color = const Color(0xFF18181B)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 22, hubFill);

    final hubBorder = Paint()
      ..color = const Color(0xFF52525B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    canvas.drawCircle(center, 22, hubBorder);

    final emblemPaint = Paint()
      ..color = const Color(0xFFD4D4D8)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 6, emblemPaint);
  }

  @override
  bool shouldRepaint(covariant _RealisticSteeringWheelPainter oldDelegate) => false;
}
