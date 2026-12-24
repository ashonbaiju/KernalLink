import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/connection_service.dart';
import '../services/truck_sound_service.dart';
import '../widgets/truck_cockpit_widgets.dart';
import 'car_racing_screen.dart';

enum TruckShifterMode {
  sequential('SEQUENTIAL'),
  rangeSplitter('RANGE-SPLITTER'),
  hShifter('H-SHIFTER'),
  automatic('AUTOMATIC');

  final String label;
  const TruckShifterMode(this.label);

  TruckShifterMode next() =>
      TruckShifterMode.values[(index + 1) % TruckShifterMode.values.length];
}

enum _TurnSignal { off, left, right }

class _CbPreset {
  final int preset;
  final int channel;
  final String name;
  final String frequency;
  const _CbPreset(this.preset, this.channel, this.name, this.frequency);
}

const List<_CbPreset> _cbPresets = [
  _CbPreset(1, 19, 'HIGHWAY', '27.185 MHz'),
  _CbPreset(2, 9, 'EMERGENCY', '27.065 MHz'),
  _CbPreset(3, 10, 'CONVOY', '27.085 MHz'),
  _CbPreset(4, 12, 'LOGISTICS', '27.125 MHz'),
  _CbPreset(5, 15, 'FERRY/PORT', '27.165 MHz'),
  _CbPreset(6, 18, 'CHATTER', '27.205 MHz'),
];

const List<String> _lightLabels = ['LIGHT', 'PARK', 'LOW', 'HIGH'];
const List<String> _wiperLabels = ['WIPERS', 'INT', 'SLOW', 'FAST'];
const List<int> _signalBarHeights = [3, 4, 5, 4, 5, 4];

class _TruckActionSpec {
  final int id;
  final String keyId;
  final String name;
  final String category;
  final String defaultKey;
  final String description;
  final bool holdable;

  const _TruckActionSpec({
    required this.id,
    required this.keyId,
    required this.name,
    required this.category,
    required this.defaultKey,
    required this.description,
    this.holdable = false,
  });
}

const List<_TruckActionSpec> _truckActions = [
  _TruckActionSpec(id: 1, keyId: 'gear_up', name: 'Shift Gear Up', category: 'Transmission', defaultKey: 'shift', description: 'Shift up one gear sequentially or splitter'),
  _TruckActionSpec(id: 2, keyId: 'gear_down', name: 'Shift Gear Down', category: 'Transmission', defaultKey: 'ctrl', description: 'Shift down one gear'),
  _TruckActionSpec(id: 3, keyId: 'splitter', name: 'Shifter Splitter Toggle', category: 'Transmission', defaultKey: 'capslock', description: 'Toggle Low/High split for 12/16/18-speed boxes'),
  _TruckActionSpec(id: 4, keyId: 'range', name: 'Shifter Range Toggle', category: 'Transmission', defaultKey: 'tab', description: 'Toggle Low/High range (Gears 1-6 / 7-12)'),
  _TruckActionSpec(id: 5, keyId: 'engine', name: 'Engine Start / Stop', category: 'Drive', defaultKey: 'e', description: 'Ignition electrics and diesel starter'),
  _TruckActionSpec(id: 6, keyId: 'parking_brake', name: 'Parking Brake', category: 'Drive', defaultKey: 'space', description: 'Pneumatic handbrake locking drive axles'),
  _TruckActionSpec(id: 7, keyId: 'retarder_up', name: 'Retarder Increase', category: 'Drive', defaultKey: "'", description: 'Increase engine retarder braking step (1-5)'),
  _TruckActionSpec(id: 8, keyId: 'retarder_down', name: 'Retarder Decrease', category: 'Drive', defaultKey: ';', description: 'Decrease retarder braking step'),
  _TruckActionSpec(id: 9, keyId: 'horn', name: 'Truck Air Horn', category: 'Drive', defaultKey: 'h', description: 'Sound dual roof trumpet air horn (held)', holdable: true),
  _TruckActionSpec(id: 10, keyId: 'trailer', name: 'Attach / Detach Trailer', category: 'Drive', defaultKey: 't', description: 'Fifth wheel coupling lock'),
  _TruckActionSpec(id: 11, keyId: 'diff_lock', name: 'Differential Lock', category: 'Drive', defaultKey: 'v', description: 'Lock rear axle differentials for mud/gravel'),
  _TruckActionSpec(id: 12, keyId: 'axle_lift', name: 'Lift / Lower Axle', category: 'Drive', defaultKey: 'u', description: 'Pneumatic lift of rear tag or pusher axle'),
  _TruckActionSpec(id: 13, keyId: 'turn_left', name: 'Left Blinker', category: 'Lighting', defaultKey: '[', description: 'Turn indicator left'),
  _TruckActionSpec(id: 14, keyId: 'turn_right', name: 'Right Blinker', category: 'Lighting', defaultKey: ']', description: 'Turn indicator right'),
  _TruckActionSpec(id: 15, keyId: 'hazards', name: 'Hazard Lights', category: 'Lighting', defaultKey: 'f', description: 'Emergency 4-way flashers'),
  _TruckActionSpec(id: 16, keyId: 'lights', name: 'Headlight Modes', category: 'Lighting', defaultKey: 'l', description: 'Cycle Off -> Parking -> Low -> High'),
  _TruckActionSpec(id: 17, keyId: 'beacon', name: 'Roof Warning Beacon', category: 'Lighting', defaultKey: 'o', description: 'Amber flashing roof hazard beacons'),
  _TruckActionSpec(id: 18, keyId: 'high_beam', name: 'High Beam', category: 'Lighting', defaultKey: 'k', description: 'Toggle the high beam headlights'),
  _TruckActionSpec(id: 19, keyId: 'wipers', name: 'Windshield Wipers', category: 'Cabin', defaultKey: 'p', description: 'Cycle wiper speed modes'),
  _TruckActionSpec(id: 20, keyId: 'cruise_toggle', name: 'Cruise Control', category: 'Drive', defaultKey: 'c', description: 'Engage / disengage automatic cruise control'),
  _TruckActionSpec(id: 21, keyId: 'cruise_up', name: 'Cruise Speed (+)', category: 'Drive', defaultKey: '+', description: 'Increase cruise setpoint by 5 km/h'),
  _TruckActionSpec(id: 22, keyId: 'cruise_down', name: 'Cruise Speed (-)', category: 'Drive', defaultKey: '-', description: 'Decrease cruise setpoint by 5 km/h'),
  _TruckActionSpec(id: 23, keyId: 'camera', name: 'Camera Viewpoint', category: 'Camera', defaultKey: '1', description: 'Interior / chase / top camera'),
  _TruckActionSpec(id: 24, keyId: 'look_left', name: 'Look Left 90', category: 'Camera', defaultKey: 'num4', description: 'Quick mirror and shoulder glance'),
  _TruckActionSpec(id: 25, keyId: 'look_right', name: 'Look Right 90', category: 'Camera', defaultKey: 'num6', description: 'Quick mirror and window glance'),
  _TruckActionSpec(id: 26, keyId: 'cb_ptt', name: 'CB Radio Push-To-Talk', category: 'Cabin', defaultKey: 'x', description: 'Broadcast on CB Radio (held)', holdable: true),
];

/// Full Euro Truck Simulator 2 (ETS2) Cockpit Controller modeled directly on PhoneDeck TruckPad.
class TruckControllerScreen extends StatefulWidget {
  const TruckControllerScreen({super.key});

  @override
  State<TruckControllerScreen> createState() => _TruckControllerScreenState();
}

class _TruckControllerScreenState extends State<TruckControllerScreen> with WidgetsBindingObserver {
  static const String _prefsSettingsKey = 'truckpad_settings_v1';
  static const String _prefsMappingsKey = 'truckpad_mappings_v1';
  static const String _prefsCbVisibleKey = 'truckpad_cb_visible_v1';
  static const String _prefsTiltCenterKey = 'truckpad_tilt_center_v1';
  static const double _brakeCurve = 1.6;

  final ConnectionService _conn = ConnectionService();
  final TruckSoundService _sound = TruckSoundService.instance;
  final GlobalKey<TruckSteeringWheelState> _wheelKey = GlobalKey<TruckSteeringWheelState>();
  final ValueNotifier<double> _tiltWheelAngle = ValueNotifier<double>(0.0);
  final ValueNotifier<Offset> _quickLookNotifier = ValueNotifier<Offset>(Offset.zero);
  final math.Random _rnd = math.Random();

  // Configurable Settings (matching ControllerSettings.kt)
  int _wheelMaxAngle = 900;
  int _autoCenterSpring = 75;
  int _deadzone = 2;
  double _nonLinearity = 1.2;
  bool _hapticsEnabled = true;
  int _hapticIntensity = 85;
  bool _soundEnabled = true;
  int _soundVolume = 80;
  TruckShifterMode _shifterMode = TruckShifterMode.sequential;
  bool _tiltSteering = false;
  bool _snapCenterOnRelease = true;
  int _tiltRange = 90;
  int _brakeStrength = 60;
  double _tiltCenter = 0.0;
  double _latestRawTilt = 0.0;

  // Cockpit Live State (matching ControllerState.kt)
  double _steeringAngle = 0.0;
  double _steeringNormalized = 0.0;
  double _gas = 0.0;
  double _brake = 0.0;
  int _gear = 0; // -2 = R2, -1 = R1, 0 = N, 1..12
  bool _engineRunning = false;
  bool _parkingBrake = true;
  bool _trailerAttached = true;
  int _retarderLevel = 0; // 0..5
  int _lightMode = 0; // 0..3
  bool _beaconActive = false;
  bool _highBeam = false;
  bool _hazardActive = false;
  _TurnSignal _turnSignal = _TurnSignal.off;
  int _wiperSpeed = 0; // 0..3
  bool _diffLock = false;
  bool _axleLift = false;
  int _cameraView = 1; // 1..5
  bool _cruiseControlActive = false;
  int _cruiseControlSpeed = 80;
  bool _hornActive = false;
  double _lookPanX = 0.0;
  double _lookPanY = 0.0;

  // CB Radio State
  bool _cbVisible = false;
  int _cbPresetIdx = 0;
  bool _cbMuted = false;
  bool _cbTransmitting = false;
  String _cbClock = '00:00';
  List<int> _signalHeights = List<int>.from(_signalBarHeights);

  // Header & Rate Telemetry
  bool _fullscreen = true;
  bool _blinkOn = true;
  bool _skipOrientationRestore = false;
  int _reportsThisSec = 0;
  int _reportRateHz = 0;
  int _lastAxisSendMs = 0;
  Timer? _blinkTimer;
  Timer? _statusTimer;
  Timer? _quickLookTimer;
  Timer? _axisFlushTimer;

  // Custom key mappings
  late Map<String, String> _keyBindings;

  String get _gearText {
    if (_gear == 0) return 'N';
    if (_gear == -1) return 'R1';
    if (_gear == -2) return 'R2';
    return _gear.toString();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _keyBindings = {for (final a in _truckActions) a.keyId: a.defaultKey};

    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _conn.addListener(_onConnChanged);
    _loadPrefs();
    _startTickers();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _safeNeutralizeOnPause();
    } else if (state == AppLifecycleState.resumed && _tiltSteering) {
      _startTiltStream();
    }
  }

  void _safeNeutralizeOnPause() {
    _sound.stopTilt();
    _wheelKey.currentState?.resetToCenter();
    _gas = 0.0;
    _brake = 0.0;
    _hornActive = false;
    _cbTransmitting = false;
    _sound.stopHorn();
    if (_conn.isConnected) {
      _conn.sendKey(_keyFor('horn'), action: 'up');
      _conn.sendKey(_keyFor('cb_ptt'), action: 'up');
      _conn.sendGamepad(lx: 0, ly: 0, rx: 0, ry: 0, lt: 0, rt: 0, buttons: {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _blinkTimer?.cancel();
    _statusTimer?.cancel();
    _quickLookTimer?.cancel();
    _axisFlushTimer?.cancel();
    _sound.stopTilt();
    _sound.stopHorn();
    _sound.stopEngine();
    _safeNeutralizeOnPause();
    _conn.removeListener(_onConnChanged);
    _tiltWheelAngle.dispose();
    _quickLookNotifier.dispose();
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

  void _switchToXboxDrive() {
    _sound.playClick();
    _hapticClick();
    _skipOrientationRestore = true;
    _safeNeutralizeOnPause();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => const CarRacingScreen(initialPreset: RacingPreset.xboxDrive),
      ),
    );
  }

  void _onConnChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawSettings = prefs.getString(_prefsSettingsKey);
      if (rawSettings != null) {
        final map = jsonDecode(rawSettings) as Map<String, dynamic>;
        setState(() {
          _wheelMaxAngle = (map['wheelMaxAngle'] as num?)?.toInt() ?? 900;
          _autoCenterSpring = (map['autoCenterSpring'] as num?)?.toInt() ?? 75;
          _deadzone = (map['deadzone'] as num?)?.toInt() ?? 2;
          _nonLinearity = (map['nonLinearity'] as num?)?.toDouble() ?? 1.2;
          _hapticsEnabled = (map['hapticsEnabled'] as bool?) ?? true;
          _hapticIntensity = (map['hapticIntensity'] as num?)?.toInt() ?? 85;
          _soundEnabled = (map['soundEnabled'] as bool?) ?? true;
          _soundVolume = (map['soundVolume'] as num?)?.toInt() ?? 80;
          final modeIdx = (map['shifterMode'] as num?)?.toInt() ?? 0;
          _shifterMode = TruckShifterMode.values[modeIdx.clamp(0, TruckShifterMode.values.length - 1)];
          _tiltSteering = (map['tiltSteering'] as bool?) ?? false;
          _snapCenterOnRelease = (map['snapCenterOnRelease'] as bool?) ?? true;
          _tiltRange = (map['tiltRange'] as num?)?.toInt() ?? 90;
          _brakeStrength = (map['brakeStrength'] as num?)?.toInt() ?? 60;
        });
      }
      final rawMap = prefs.getString(_prefsMappingsKey);
      if (rawMap != null) {
        final decoded = jsonDecode(rawMap) as Map<String, dynamic>;
        setState(() {
          decoded.forEach((k, v) {
            if (v is String && v.trim().isNotEmpty) _keyBindings[k] = v;
          });
        });
      }
      setState(() {
        _cbVisible = prefs.getBool(_prefsCbVisibleKey) ?? false;
        _tiltCenter = prefs.getDouble(_prefsTiltCenterKey) ?? 0.0;
      });
      await _sound.setConfig(
        enabled: _soundEnabled,
        volume: _soundVolume / 100.0,
        muted: _cbMuted,
      );
      if (_tiltSteering) _startTiltStream();
    } catch (_) {}
  }

  Future<void> _saveSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsSettingsKey,
        jsonEncode({
          'wheelMaxAngle': _wheelMaxAngle,
          'autoCenterSpring': _autoCenterSpring,
          'deadzone': _deadzone,
          'nonLinearity': _nonLinearity,
          'hapticsEnabled': _hapticsEnabled,
          'hapticIntensity': _hapticIntensity,
          'soundEnabled': _soundEnabled,
          'soundVolume': _soundVolume,
          'shifterMode': _shifterMode.index,
          'tiltSteering': _tiltSteering,
          'snapCenterOnRelease': _snapCenterOnRelease,
          'tiltRange': _tiltRange,
          'brakeStrength': _brakeStrength,
        }),
      );
    } catch (_) {}
  }

  Future<void> _saveMappings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsMappingsKey, jsonEncode(_keyBindings));
    } catch (_) {}
  }

  void _startTickers() {
    _updateClock();
    _blinkTimer = Timer.periodic(const Duration(milliseconds: 380), (_) {
      if (!mounted) return;
      setState(() => _blinkOn = !_blinkOn);
      if (_turnSignal != _TurnSignal.off || _hazardActive) {
        _sound.playTurnSignal(!_blinkOn);
      }
    });
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _updateClock();
        _reportRateHz = _reportsThisSec;
        _reportsThisSec = 0;
        _signalHeights = _signalBarHeights
            .map((b) => (b + (_rnd.nextInt(3) - 1)).clamp(2, 6))
            .toList();
      });
    });
  }

  void _updateClock() {
    final now = DateTime.now();
    _cbClock = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  // ---------------------------------------------------------------------------
  // Haptics & Hardware Input Dispatch
  // ---------------------------------------------------------------------------
  void _hapticClick() {
    if (!_hapticsEnabled) return;
    if (_hapticIntensity >= 70) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.lightImpact();
    }
  }

  void _hapticHeavy() {
    if (!_hapticsEnabled) return;
    HapticFeedback.heavyImpact();
  }

  String _keyFor(String actionKeyId) => _keyBindings[actionKeyId] ?? actionKeyId;

  void _sendActionPress(String actionKeyId) {
    final String key = _keyFor(actionKeyId);
    if (_conn.isConnected) {
      _conn.sendKey(key, action: 'press');
      _reportsThisSec++;
    }
  }

  void _sendActionHold(String actionKeyId, bool down) {
    final String key = _keyFor(actionKeyId);
    if (_conn.isConnected) {
      _conn.sendKey(key, action: down ? 'down' : 'up');
      _reportsThisSec++;
    }
  }

  void _scheduleAxesSync({bool immediate = false}) {
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (immediate || _steeringNormalized == 0.0 || now - _lastAxisSendMs >= 8) {
      _axisFlushTimer?.cancel();
      _axisFlushTimer = null;
      _sendAxesNow();
    } else if (_axisFlushTimer == null || !_axisFlushTimer!.isActive) {
      _axisFlushTimer = Timer(const Duration(milliseconds: 8), _sendAxesNow);
    }
  }

  void _sendAxesNow() {
    _lastAxisSendMs = DateTime.now().millisecondsSinceEpoch;
    if (!_conn.isConnected) return;
    _conn.sendGamepad(
      lx: _steeringNormalized.clamp(-1.0, 1.0),
      ly: 0.0,
      rx: _lookPanX.clamp(-1.0, 1.0),
      ry: (-_lookPanY).clamp(-1.0, 1.0),
      lt: (_brake / 100.0).clamp(0.0, 1.0),
      rt: (_gas / 100.0).clamp(0.0, 1.0),
      buttons: const <String>{},
    );
    _reportsThisSec++;
  }

  // ---------------------------------------------------------------------------
  // Tilt Steering
  // ---------------------------------------------------------------------------
  Future<void> _toggleTiltSteering() async {
    _sound.playClick();
    _hapticClick();
    if (!_tiltSteering) {
      final bool avail = await _sound.isTiltAvailable();
      if (!avail && mounted) {
        _showToast('This device has no gravity/motion sensor for tilt steering');
        return;
      }
      setState(() => _tiltSteering = true);
      _startTiltStream();
      _showToast('Tilt steering ON: rotate phone like a wheel. Tap 0 to center.');
    } else {
      _sound.stopTilt();
      setState(() => _tiltSteering = false);
      _wheelKey.currentState?.resetToCenter();
      _showToast('Tilt steering OFF');
    }
    _saveSettings();
  }

  void _startTiltStream() {
    _sound.startTilt((rawDeg) {
      _latestRawTilt = rawDeg;
      if (!_tiltSteering || !mounted) return;
      double delta = rawDeg - _tiltCenter;
      if (delta > 180.0) delta -= 360.0;
      if (delta < -180.0) delta += 360.0;
      final double fraction = (delta / _tiltRange).clamp(-1.0, 1.0);
      _tiltWheelAngle.value = fraction * (_wheelMaxAngle / 2.0);
    });
  }

  Future<void> _recenterWheel() async {
    _sound.playClick();
    _hapticClick();
    if (_tiltSteering) {
      _tiltCenter = _latestRawTilt;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_prefsTiltCenterKey, _tiltCenter);
      _tiltWheelAngle.value = 0.0;
      _showToast('Straight ahead set');
    } else {
      _wheelKey.currentState?.resetToCenter();
    }
  }

  // ---------------------------------------------------------------------------
  // Cockpit Switch Handlers
  // ---------------------------------------------------------------------------
  void _toggleTurnSignal(_TurnSignal sig) {
    _sound.playClick();
    _hapticClick();
    setState(() {
      _turnSignal = (_turnSignal == sig) ? _TurnSignal.off : sig;
      _hazardActive = false;
    });
    _sendActionPress(sig == _TurnSignal.left ? 'turn_left' : 'turn_right');
  }

  void _toggleHazard() {
    _sound.playClick();
    _hapticClick();
    setState(() {
      _hazardActive = !_hazardActive;
      if (_hazardActive) _turnSignal = _TurnSignal.off;
    });
    _sendActionPress('hazards');
  }

  void _changeRetarder(int delta) {
    _sound.playRetarderClick();
    _hapticClick();
    setState(() => _retarderLevel = (_retarderLevel + delta).clamp(0, 5));
    _sendActionPress(delta > 0 ? 'retarder_up' : 'retarder_down');
  }

  void _adjustCruiseSpeed(int delta) {
    _sound.playClick();
    _hapticClick();
    setState(() => _cruiseControlSpeed = (_cruiseControlSpeed + delta).clamp(30, 130));
    _sendActionPress(delta > 0 ? 'cruise_up' : 'cruise_down');
  }

  void _quickLook(double dir) {
    _sound.playClick();
    _hapticClick();
    _sendActionPress(dir < 0 ? 'look_left' : 'look_right');
    setState(() {
      _lookPanX = 0.9 * dir;
      _lookPanY = 0.0;
    });
    _quickLookNotifier.value = Offset(_lookPanX, 0.0);
    _scheduleAxesSync();
    _quickLookTimer?.cancel();
    _quickLookTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      setState(() {
        _lookPanX = 0.0;
        _lookPanY = 0.0;
      });
      _quickLookNotifier.value = Offset.zero;
      _scheduleAxesSync();
    });
  }

  void _shiftGear(int delta) {
    _sound.playGearShift();
    _hapticHeavy();
    setState(() {
      if (delta > 0 && _gear < 12) _gear++;
      if (delta < 0 && _gear > -2) _gear--;
    });
    _sendActionPress(delta > 0 ? 'gear_up' : 'gear_down');
  }

  void _cycleShifterMode() {
    _sound.playClick();
    _hapticClick();
    setState(() => _shifterMode = _shifterMode.next());
    _saveSettings();
  }

  void _toggleEngine() {
    setState(() => _engineRunning = !_engineRunning);
    if (_engineRunning) {
      _hapticHeavy();
      _sound.startEngine();
      _sound.updateEngineRpm(650.0 + _gas * 15.0);
    } else {
      _hapticClick();
      _sound.stopEngine();
    }
    _sendActionPress('engine');
  }

  void _toggleParkingBrake() {
    setState(() => _parkingBrake = !_parkingBrake);
    _hapticHeavy();
    _sound.playAirBrake();
    _sendActionPress('parking_brake');
  }

  void _applyBrake(double pedalPct) {
    final double travel = (pedalPct / 100.0).clamp(0.0, 1.0);
    final double curved = math.pow(travel, _brakeCurve).toDouble() * _brakeStrength;
    setState(() => _brake = curved);
    _scheduleAxesSync();
  }

  void _showToast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 12)),
        backgroundColor: TruckColors.panelBg,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _toggleCbPanel() async {
    _sound.playClick();
    _hapticClick();
    setState(() => _cbVisible = !_cbVisible);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsCbVisibleKey, _cbVisible);
    } catch (_) {}
  }

  void _toggleFullscreen() {
    _sound.playClick();
    _hapticClick();
    setState(() => _fullscreen = !_fullscreen);
    SystemChrome.setEnabledSystemUIMode(
      _fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  // ---------------------------------------------------------------------------
  // Build Root UI (Exact TruckPad Cockpit Layout)
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final bool isConn = _conn.isConnected;
    final bool isUsb = _conn.address.startsWith('127.0.0.1');

    return Scaffold(
      backgroundColor: TruckColors.cockpitBg,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeaderBar(isConn),
            Container(height: 1, color: TruckColors.divider),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // LEFT COLUMN: Turn Signals + Steering Wheel + Readouts
                    Expanded(
                      flex: 95,
                      child: _buildWheelColumn(),
                    ),
                    const SizedBox(width: 8),

                    // CENTER COLUMN: Steppers + Switches + Optional CB Radio
                    Expanded(
                      flex: 150,
                      child: _buildCenterConsole(),
                    ),
                    const SizedBox(width: 8),

                    // VERTICAL SHIFTER COLUMN
                    Expanded(
                      flex: 30,
                      child: _buildShifterColumn(),
                    ),
                    const SizedBox(width: 8),

                    // RIGHT COLUMN: Look / Pan Radar + Brake & Gas Pedals
                    Expanded(
                      flex: 62,
                      child: _buildPedalsColumn(),
                    ),
                  ],
                ),
              ),
            ),
            Container(height: 1, color: TruckColors.divider),
            _buildStatusBar(isConn, isUsb),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 1. HEADER BAR
  // ---------------------------------------------------------------------------
  Widget _buildHeaderBar(bool isConn) {
    final bool isConnecting = _conn.state == ConnectionStateEnum.connecting;
    final Color statusColor = isConn
        ? TruckColors.emerald400
        : (isConnecting ? TruckColors.amber400 : TruckColors.slate500);
    final String statusText = isConn
        ? 'Connected: ${_conn.pcHostname}'
        : (isConnecting ? 'Linking...' : 'Offline');

    return Container(
      height: 44,
      color: TruckColors.headerBg,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          _HeaderIconBtn(
            icon: Icons.home_outlined,
            tooltip: 'Back to Hub',
            onTap: () {
              _sound.playClick();
              Navigator.of(context).pop();
            },
          ),
          const SizedBox(width: 4),
          // Brand icon + TruckPad title
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: TruckColors.panelBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: TruckColors.border),
            ),
            child: const Icon(Icons.local_shipping_rounded, color: TruckColors.accent, size: 15),
          ),
          const SizedBox(width: 7),
          RichText(
            text: const TextSpan(
              children: [
                TextSpan(
                  text: 'Truck',
                  style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                ),
                TextSpan(
                  text: 'Pad',
                  style: TextStyle(color: TruckColors.accent, fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),

          // Connection Pill
          GestureDetector(
            onTap: _openQuickLinkDialog,
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: statusColor.withValues(alpha: 0.45)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: statusColor),
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 150),
                    child: Text(
                      statusText,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Center Shifter/Wheel Mode Info
          Expanded(
            child: GestureDetector(
              onTap: _cycleShifterMode,
              child: Center(
                child: Text(
                  '${_shifterMode.label}  ·  ${formatWheelTurns(_wheelMaxAngle)}T ($_wheelMaxAngle°)',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    color: TruckColors.slate400,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),

          // Preset Switch Pill: DRIVE (Xbox Console) <-> ETS2 Cab
          Container(
            height: 30,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: TruckColors.lcdBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: TruckColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: _switchToXboxDrive,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
                    child: const Text(
                      'DRIVE',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: TruckColors.slate400,
                      ),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'ETS2',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.black,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),

          // Monochrome Home-matched Pair/Linked Pill
          GestureDetector(
            onTap: _openQuickLinkDialog,
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: isConn ? TruckColors.stepBg : Colors.white,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: isConn ? Colors.white.withValues(alpha: 0.25) : Colors.white),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.link_rounded,
                    color: isConn ? Colors.white : Colors.black,
                    size: 14,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isConn ? 'LINKED' : 'LINK',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: isConn ? Colors.white : Colors.black,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),

          _HeaderIconBtn(
            icon: Icons.radio_rounded,
            color: _cbVisible ? TruckColors.amber400 : TruckColors.slate300,
            tooltip: 'Toggle CB Radio',
            onTap: _toggleCbPanel,
          ),
          _HeaderIconBtn(
            icon: Icons.tune_rounded,
            tooltip: 'Key Mappings',
            onTap: () {
              _sound.playClick();
              _showMappingsDialog();
            },
          ),
          _HeaderIconBtn(
            icon: Icons.settings_outlined,
            tooltip: 'Controller Settings',
            onTap: () {
              _sound.playClick();
              _showSettingsDialog();
            },
          ),
          _HeaderIconBtn(
            icon: _fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
            tooltip: 'Fullscreen',
            onTap: _toggleFullscreen,
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 2. LEFT: TURN SIGNALS + STEERING WHEEL + READOUTS
  // ---------------------------------------------------------------------------
  Widget _buildWheelColumn() {
    final int angleDeg = _steeringAngle.round();
    final String angleStr = angleDeg > 0 ? '+$angleDeg°' : '$angleDeg°';
    final int outPct = (_steeringNormalized.abs() * 100).round();

    return Column(
      children: [
        SizedBox(
          height: 36,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 36,
                height: 36,
                child: ConsoleSwitchButton(
                  label: '',
                  icon: Icons.arrow_back_rounded,
                  accentColor: TruckColors.emerald400,
                  shape: ConsoleButtonShape.circleIcon,
                  showLed: false,
                  isActive: _turnSignal == _TurnSignal.left || _hazardActive,
                  blinkOff: !_blinkOn,
                  onTap: () => _toggleTurnSignal(_TurnSignal.left),
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: 48,
                height: 36,
                child: ConsoleSwitchButton(
                  label: '',
                  icon: Icons.warning_amber_rounded,
                  accentColor: TruckColors.red500,
                  idleIconColor: TruckColors.red500,
                  showLed: false,
                  isActive: _hazardActive,
                  blinkOff: !_blinkOn,
                  onTap: _toggleHazard,
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: 36,
                height: 36,
                child: ConsoleSwitchButton(
                  label: '',
                  icon: Icons.arrow_forward_rounded,
                  accentColor: TruckColors.emerald400,
                  shape: ConsoleButtonShape.circleIcon,
                  showLed: false,
                  isActive: _turnSignal == _TurnSignal.right || _hazardActive,
                  blinkOff: !_blinkOn,
                  onTap: () => _toggleTurnSignal(_TurnSignal.right),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: TruckSteeringWheel(
            key: _wheelKey,
            maxDegrees: _wheelMaxAngle.toDouble(),
            springStrength: _autoCenterSpring / 100.0,
            deadzone: _deadzone / 100.0,
            nonLinearity: _nonLinearity,
            displayText: _gearText,
            tiltMode: _tiltSteering,
            snapOutputOnRelease: _snapCenterOnRelease,
            externalAngleNotifier: _tiltWheelAngle,
            onGrab: _hapticClick,
            onWheelLockHit: _hapticHeavy,
            onAngleChanged: (angle, normalized) {
              setState(() {
                _steeringAngle = angle;
                _steeringNormalized = normalized;
              });
              _scheduleAxesSync(immediate: normalized == 0.0);
            },
            onHornChanged: (pressed) {
              setState(() => _hornActive = pressed);
              _sendActionHold('horn', pressed);
              if (pressed) {
                _sound.startHorn();
                _hapticHeavy();
              } else {
                _sound.stopHorn();
              }
            },
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 26,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: RichText(
                    overflow: TextOverflow.ellipsis,
                    text: TextSpan(
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 10.5),
                      children: [
                        const TextSpan(text: 'ANG ', style: TextStyle(color: TruckColors.slate400)),
                        TextSpan(
                          text: angleStr,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: _recenterWheel,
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
                        Icon(Icons.rotate_left_rounded, color: TruckColors.slate300, size: 13),
                        SizedBox(width: 3),
                        Text(
                          '0°',
                          style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: TruckColors.slate300),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                GestureDetector(
                  onTap: _toggleTiltSteering,
                  child: Container(
                    height: 24,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: _tiltSteering ? TruckColors.accent : TruckColors.stepBg,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: _tiltSteering ? TruckColors.accent : TruckColors.border),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'TILT',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: _tiltSteering ? TruckColors.cockpitBg : TruckColors.slate300,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: RichText(
                      overflow: TextOverflow.ellipsis,
                      text: TextSpan(
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 10.5),
                        children: [
                          const TextSpan(text: 'OUT ', style: TextStyle(color: TruckColors.slate400)),
                          TextSpan(
                            text: '$outPct%',
                            style: const TextStyle(color: TruckColors.amber400, fontWeight: FontWeight.w700),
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
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 3. CENTER: STEPPERS, SWITCHES & TOGGLEABLE CB RADIO
  // ---------------------------------------------------------------------------
  Widget _buildCenterConsole() {
    return Column(
      children: [
        // Row 1: Retarder stepper, Cruise stepper, Quick Look stepper
        Expanded(
          flex: 78,
          child: _PanelFrame(
            child: Row(
              children: [
                // Retarder
                Expanded(
                  flex: 100,
                  child: _TileFrame(
                    child: Row(
                      children: [
                        Expanded(
                          child: _StepSquareBtn(
                            icon: Icons.keyboard_arrow_down_rounded,
                            onTap: () => _changeRetarder(-1),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Text(
                                'RET',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w700,
                                  color: TruckColors.slate500,
                                  letterSpacing: 1.0,
                                ),
                              ),
                              Text(
                                '$_retarderLevel',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: _retarderLevel > 0 ? TruckColors.amber400 : TruckColors.slate400,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: _StepSquareBtn(
                            icon: Icons.keyboard_arrow_up_rounded,
                            onTap: () => _changeRetarder(1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 5),

                // Cruise Control
                Expanded(
                  flex: 125,
                  child: _TileFrame(
                    child: Row(
                      children: [
                        Expanded(
                          flex: 8,
                          child: _StepSquareBtn(
                            text: '−',
                            onTap: () => _adjustCruiseSpeed(-5),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          flex: 13,
                          child: ConsoleSwitchButton(
                            label: '$_cruiseControlSpeed',
                            icon: Icons.speed_rounded,
                            accentColor: TruckColors.emerald400,
                            isActive: _cruiseControlActive,
                            onTap: () {
                              _sound.playClick();
                              _hapticClick();
                              setState(() => _cruiseControlActive = !_cruiseControlActive);
                              _sendActionPress('cruise_toggle');
                            },
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          flex: 8,
                          child: _StepSquareBtn(
                            text: '+',
                            onTap: () => _adjustCruiseSpeed(5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 5),

                // Quick Look Left/Right
                Expanded(
                  flex: 95,
                  child: _TileFrame(
                    child: Row(
                      children: [
                        Expanded(
                          child: _StepSquareBtn(
                            icon: Icons.chevron_left_rounded,
                            onTap: () => _quickLook(-1.0),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 2),
                          child: Text(
                            'LOOK',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 8.5,
                              fontWeight: FontWeight.w700,
                              color: TruckColors.slate500,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _StepSquareBtn(
                            icon: Icons.chevron_right_rounded,
                            onTap: () => _quickLook(1.0),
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
        const SizedBox(height: 7),

        // Row 2: Lights, Beacon, Hi-Beam, Wipers, Camera
        Expanded(
          flex: 100,
          child: _PanelFrame(
            child: Row(
              children: [
                Expanded(
                  child: ConsoleSwitchButton(
                    label: _lightLabels[_lightMode],
                    icon: Icons.wb_sunny_outlined,
                    accentColor: TruckColors.cyan400,
                    isActive: _lightMode > 0,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _lightMode = (_lightMode + 1) % 4);
                      _sendActionPress('lights');
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: 'BEACON',
                    icon: Icons.lightbulb_outline_rounded,
                    accentColor: TruckColors.amber400,
                    isActive: _beaconActive,
                    blinkOff: !_blinkOn,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _beaconActive = !_beaconActive);
                      _sendActionPress('beacon');
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: 'HI-BEAM',
                    icon: Icons.wb_sunny_rounded,
                    accentColor: TruckColors.blue400,
                    isActive: _highBeam,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _highBeam = !_highBeam);
                      _sendActionPress('high_beam');
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: _wiperLabels[_wiperSpeed],
                    icon: Icons.cloudy_snowing,
                    accentColor: TruckColors.cyan400,
                    isActive: _wiperSpeed > 0,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _wiperSpeed = (_wiperSpeed + 1) % 4);
                      _sendActionPress('wipers');
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: 'CAM $_cameraView',
                    icon: Icons.photo_camera_outlined,
                    idleIconColor: TruckColors.slate300,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _cameraView = _cameraView >= 5 ? 1 : _cameraView + 1);
                      _sendActionPress('camera');
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 7),

        // Row 3: Engine Start/Stop (Round), Trailer, Diff Lock, Axle Lift, Parking Brake
        Expanded(
          flex: 100,
          child: _PanelFrame(
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Center(
                      child: ConsoleSwitchButton(
                        label: _engineRunning ? 'ENGINE\nSTOP' : 'ENGINE\nSTART',
                        icon: Icons.power_settings_new_rounded,
                        accentColor: TruckColors.emerald400,
                        shape: ConsoleButtonShape.round,
                        showLed: false,
                        isActive: _engineRunning,
                        onTap: _toggleEngine,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: 'TRAILER',
                    icon: Icons.link_rounded,
                    accentColor: TruckColors.amber400,
                    isActive: _trailerAttached,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _trailerAttached = !_trailerAttached);
                      _sendActionPress('trailer');
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: 'DIFF',
                    icon: Icons.lock_outline_rounded,
                    accentColor: TruckColors.amber400,
                    isActive: _diffLock,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _diffLock = !_diffLock);
                      _sendActionPress('diff_lock');
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: 'AXLE',
                    icon: Icons.vertical_align_top_rounded,
                    accentColor: TruckColors.cyan400,
                    isActive: _axleLift,
                    onTap: () {
                      _sound.playClick();
                      _hapticClick();
                      setState(() => _axleLift = !_axleLift);
                      _sendActionPress('axle_lift');
                    },
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: ConsoleSwitchButton(
                    label: 'P-BRAKE',
                    icon: Icons.adjust_rounded,
                    accentColor: TruckColors.red500,
                    isActive: _parkingBrake,
                    onTap: _toggleParkingBrake,
                  ),
                ),
              ],
            ),
          ),
        ),

        // Optional CB Radio Drawer
        if (_cbVisible) ...[
          const SizedBox(height: 7),
          Expanded(
            flex: 125,
            child: _buildCbPanel(),
          ),
        ],
      ],
    );
  }

  Widget _buildCbPanel() {
    final _CbPreset preset = _cbPresets[_cbPresetIdx];
    final Color statusDotColor = _cbTransmitting
        ? (_blinkOn ? TruckColors.red500 : TruckColors.red500.withValues(alpha: 0.32))
        : TruckColors.emerald400;

    return _PanelFrame(
      child: Row(
        children: [
          SizedBox(
            width: 54,
            child: ConsoleSwitchButton(
              label: 'VOL/MUTE',
              icon: _cbMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              accentColor: TruckColors.red400,
              idleIconColor: TruckColors.amber400,
              showLed: false,
              isActive: _cbMuted,
              onTap: () {
                _sound.playClick();
                _hapticClick();
                setState(() => _cbMuted = !_cbMuted);
                _sound.setConfig(muted: _cbMuted);
              },
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: TruckColors.lcdBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: TruckColors.amber500.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: statusDotColor),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'CB CH ${preset.channel} ${preset.name}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: TruckColors.amber400,
                          ),
                        ),
                      ),
                      Text(
                        _cbClock,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: TruckColors.amber300,
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${preset.frequency} · Trucker CB',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 9.5,
                              color: TruckColors.amber500.withValues(alpha: 0.9),
                            ),
                          ),
                        ),
                        Opacity(
                          opacity: _cbMuted ? 0.3 : 1.0,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: _signalHeights
                                .map(
                                  (lv) => Container(
                                    width: 3,
                                    height: lv * 2.3,
                                    margin: const EdgeInsets.only(left: 1.5),
                                    decoration: BoxDecoration(
                                      color: TruckColors.amber400,
                                      borderRadius: BorderRadius.circular(1),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 18,
                    child: Row(
                      children: List.generate(_cbPresets.length, (i) {
                        final bool selected = i == _cbPresetIdx;
                        return Expanded(
                          child: GestureDetector(
                            onTap: () {
                              _sound.playClick();
                              _hapticClick();
                              setState(() => _cbPresetIdx = i);
                            },
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: selected ? TruckColors.amber500 : Colors.black.withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '${_cbPresets[i].preset}',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: selected ? Colors.black : TruckColors.amber400.withValues(alpha: 0.8),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 7),
          SizedBox(
            width: 54,
            child: ConsoleSwitchButton(
              label: _cbTransmitting ? 'TX' : 'PTT',
              icon: Icons.radio_rounded,
              accentColor: TruckColors.red400,
              idleIconColor: TruckColors.slate300,
              showLed: false,
              isActive: _cbTransmitting,
              onHoldChanged: (down) {
                setState(() => _cbTransmitting = down);
                _sound.playCbSquelch();
                if (down) _hapticHeavy();
                _sendActionHold('cb_ptt', down);
              },
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 4. VERTICAL SHIFTER COLUMN
  // ---------------------------------------------------------------------------
  Widget _buildShifterColumn() {
    return _PanelFrame(
      child: Column(
        children: [
          Expanded(
            child: _StepSquareBtn(
              icon: Icons.keyboard_arrow_up_rounded,
              iconColor: TruckColors.emerald400,
              onTap: () => _shiftGear(1),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            height: 54,
            width: double.infinity,
            decoration: BoxDecoration(
              color: TruckColors.lcdBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: TruckColors.amber500.withValues(alpha: 0.35)),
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
                    fontWeight: FontWeight.w800,
                    color: TruckColors.amber400,
                    shadows: [
                      Shadow(color: TruckColors.amber400.withValues(alpha: 0.5), blurRadius: 10),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Expanded(
            child: _StepSquareBtn(
              icon: Icons.keyboard_arrow_down_rounded,
              iconColor: TruckColors.red400,
              onTap: () => _shiftGear(-1),
            ),
          ),
          const SizedBox(height: 5),
          SizedBox(
            height: 32,
            width: double.infinity,
            child: _StepSquareBtn(
              icon: Icons.tune_rounded,
              iconSize: 16,
              onTap: _cycleShifterMode,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 5. RIGHT: LOOK / PAN RADAR + BRAKE & GAS PEDALS
  // ---------------------------------------------------------------------------
  Widget _buildPedalsColumn() {
    return Column(
      children: [
        SizedBox(
          height: 80,
          width: 80,
          child: LookPanPad(
            externalLookNotifier: _quickLookNotifier,
            onGrab: _hapticClick,
            onTap: () {
              _sound.playClick();
              _hapticClick();
              setState(() => _cameraView = 1);
              _sendActionPress('camera');
            },
            onLookChanged: (x, y) {
              _quickLookTimer?.cancel();
              setState(() {
                _lookPanX = x;
                _lookPanY = y;
              });
              _scheduleAxesSync();
            },
          ),
        ),
        const SizedBox(height: 3),
        const Text(
          'LOOK / PAN',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
            color: TruckColors.slate500,
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Row(
            children: [
              // BRAKE Pedal
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: TruckPedal(
                        isGas: false,
                        onPressed: () {
                          _sound.playAirBrake();
                          _hapticClick();
                        },
                        onValueChanged: _applyBrake,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'BRAKE',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: TruckColors.red500,
                      ),
                    ),
                    Text(
                      '${_brake.round()}%',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: TruckColors.slate300,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // GAS Pedal
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: TruckPedal(
                        isGas: true,
                        onPressed: _hapticClick,
                        onValueChanged: (pct) {
                          setState(() => _gas = pct);
                          if (_engineRunning) {
                            _sound.updateEngineRpm(650.0 + pct * 15.0);
                          }
                          _scheduleAxesSync();
                        },
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'GAS',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: TruckColors.emerald400,
                      ),
                    ),
                    Text(
                      '${_gas.round()}%',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: TruckColors.slate300,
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

  // ---------------------------------------------------------------------------
  // 6. BOTTOM STATUS BAR
  // ---------------------------------------------------------------------------
  Widget _buildStatusBar(bool isConn, bool isUsb) {
    final String linkName = isConn ? (isUsb ? 'USB LINK' : 'WI-FI LINK') : 'OFFLINE';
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
                  const TextSpan(text: 'ENGINE: '),
                  TextSpan(
                    text: _engineRunning ? 'RUNNING' : 'STOPPED',
                    style: TextStyle(
                      color: _engineRunning ? TruckColors.emerald400 : TruckColors.slate400,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const TextSpan(text: '   |   P-BRAKE: '),
                  TextSpan(
                    text: _parkingBrake ? 'ENGAGED' : 'RELEASED',
                    style: TextStyle(
                      color: _parkingBrake ? TruckColors.red500 : TruckColors.emerald400,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_hornActive) ...[
                    const TextSpan(text: '   |   '),
                    const TextSpan(
                      text: 'HORN',
                      style: TextStyle(color: TruckColors.amber400, fontWeight: FontWeight.w800),
                    ),
                  ],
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
                    color: isConn ? TruckColors.amber400 : TruckColors.slate500,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(text: '   |   RATE: '),
                TextSpan(
                  text: '$_reportRateHz Hz',
                  style: const TextStyle(color: TruckColors.cyan400, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // DIALOGS: QUICK LINK, MAPPINGS & CONTROLLER SETTINGS
  // ---------------------------------------------------------------------------
  void _openQuickLinkDialog() {
    _sound.playClick();
    final ipCtrl = TextEditingController(text: _conn.address);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: TruckColors.panelBg,
        title: const Text('PC Link Setup', style: TextStyle(color: Colors.white, fontSize: 16)),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _conn.isConnected
                      ? 'Connected to ${_conn.pcHostname} (${_conn.address})'
                      : 'Enter PC IP:Port or tap USB / Discovered host to connect TruckPad.',
                  style: const TextStyle(color: TruckColors.slate400, fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ipCtrl,
                  style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 13),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: TruckColors.tileBg,
                    hintText: '192.168.1.100:8889',
                    hintStyle: const TextStyle(color: TruckColors.slate500),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      backgroundColor: TruckColors.stepBg,
                      label: const Text('USB (127.0.0.1)', style: TextStyle(color: Colors.white, fontSize: 11)),
                      onPressed: () {
                        ipCtrl.text = '127.0.0.1:8889';
                        _conn.connect('127.0.0.1:8889');
                        Navigator.of(ctx).pop();
                      },
                    ),
                    if (_conn.discoveredAddress != null)
                      ActionChip(
                        backgroundColor: TruckColors.stepBg,
                        label: Text(
                          'Wi-Fi (${_conn.discoveredAddress})',
                          style: const TextStyle(color: TruckColors.emerald400, fontSize: 11),
                        ),
                        onPressed: () {
                          ipCtrl.text = _conn.discoveredAddress!;
                          _conn.connect(_conn.discoveredAddress!);
                          Navigator.of(ctx).pop();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (_conn.isConnected)
            TextButton(
              onPressed: () {
                _conn.disconnect();
                Navigator.of(ctx).pop();
              },
              child: const Text('Disconnect', style: TextStyle(color: TruckColors.red400)),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close', style: TextStyle(color: TruckColors.slate400)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: TruckColors.accent,
              foregroundColor: Colors.black,
            ),
            onPressed: () {
              _conn.connect(ipCtrl.text);
              Navigator.of(ctx).pop();
            },
            child: const Text('Connect', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  void _showMappingsDialog() {
    final grouped = <String, List<_TruckActionSpec>>{};
    for (final a in _truckActions) {
      grouped.putIfAbsent(a.category, () => []).add(a);
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: TruckColors.panelBg,
          title: const Text('ETS2 Control Bindings', style: TextStyle(color: Colors.white, fontSize: 16)),
          content: SizedBox(
            width: 440,
            height: 300,
            child: ListView(
              children: [
                const Text(
                  'Default Windows ETS2 keys are pre-mapped. Tap a row to test-send on PC, or tap its key pill to edit.',
                  style: TextStyle(color: TruckColors.slate400, fontSize: 11.5),
                ),
                const SizedBox(height: 8),
                for (final entry in grouped.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Text(
                      entry.key.toUpperCase(),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: TruckColors.accent,
                      ),
                    ),
                  ),
                  for (final act in entry.value)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Material(
                        color: TruckColors.stepBg,
                        borderRadius: BorderRadius.circular(8),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                        dense: true,
                        onTap: () {
                          _hapticClick();
                          _sendActionPress(act.keyId);
                          _showToast(
                            _conn.isConnected
                                ? 'Sent ${act.name} (${_keyFor(act.keyId)})'
                                : 'Not connected to PC',
                          );
                        },
                        leading: Text(
                          'B${act.id.toString().padLeft(2, '0')}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w800,
                            color: TruckColors.amber400,
                          ),
                        ),
                        title: Text(act.name, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
                        subtitle: Text(act.description, style: const TextStyle(color: TruckColors.slate500, fontSize: 10.5)),
                        trailing: GestureDetector(
                          onTap: () async {
                            final kc = TextEditingController(text: _keyFor(act.keyId));
                            final updated = await showDialog<String>(
                              context: ctx,
                              builder: (c2) => AlertDialog(
                                backgroundColor: TruckColors.cockpitBg,
                                title: Text('Key for ${act.name}', style: const TextStyle(color: Colors.white, fontSize: 14)),
                                content: TextField(
                                  controller: kc,
                                  style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
                                  decoration: const InputDecoration(
                                    hintText: 'e.g. e, space, [, shift, num4',
                                    hintStyle: TextStyle(color: TruckColors.slate500, fontSize: 12),
                                  ),
                                ),
                                actions: [
                                  TextButton(onPressed: () => Navigator.of(c2).pop(), child: const Text('Cancel')),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: TruckColors.accent,
                                      foregroundColor: Colors.black,
                                    ),
                                    onPressed: () => Navigator.of(c2).pop(kc.text.trim()),
                                    child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800)),
                                  ),
                                ],
                              ),
                            );
                            if (updated != null && updated.isNotEmpty) {
                              setState(() => _keyBindings[act.keyId] = updated);
                              setDlgState(() {});
                              _saveMappings();
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: TruckColors.tileBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: TruckColors.border),
                            ),
                            child: Text(
                              _keyFor(act.keyId).toUpperCase(),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: TruckColors.cyan400,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                setState(() => _keyBindings = {for (final a in _truckActions) a.keyId: a.defaultKey});
                setDlgState(() {});
                _saveMappings();
              },
              child: const Text('Reset Keys', style: TextStyle(color: TruckColors.slate400)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: TruckColors.accent,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
  }

  void _showSettingsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: TruckColors.panelBg,
          title: const Text('Controller Settings', style: TextStyle(color: Colors.white, fontSize: 16)),
          content: SizedBox(
            width: 440,
            height: 300,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  WheelLockSelector(
                    wheelMaxAngle: _wheelMaxAngle,
                    onChanged: (ang) {
                      setState(() => _wheelMaxAngle = ang);
                      setDlg(() {});
                      _saveSettings();
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('SHIFTER MODE', style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.w800, color: TruckColors.accent)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: TruckShifterMode.values.map((m) {
                      final sel = m == _shifterMode;
                      return ChoiceChip(
                        label: Text(m.label, style: TextStyle(color: sel ? Colors.black : TruckColors.slate300, fontSize: 10.5)),
                        selected: sel,
                        selectedColor: TruckColors.amber400,
                        backgroundColor: TruckColors.stepBg,
                        onSelected: (_) {
                          setState(() => _shifterMode = m);
                          setDlg(() {});
                          _saveSettings();
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Text('Auto-center spring: $_autoCenterSpring%', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _autoCenterSpring.toDouble(),
                    min: 0,
                    max: 100,
                    activeColor: TruckColors.accent,
                    onChanged: (v) {
                      setState(() => _autoCenterSpring = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveSettings(),
                  ),
                  Text('Center deadzone: $_deadzone%', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _deadzone.toDouble(),
                    min: 0,
                    max: 15,
                    activeColor: TruckColors.accent,
                    onChanged: (v) {
                      setState(() => _deadzone = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveSettings(),
                  ),
                  Text('Steering curve: ${_nonLinearity.toStringAsFixed(1)}x', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _nonLinearity,
                    min: 1.0,
                    max: 2.5,
                    divisions: 15,
                    activeColor: TruckColors.accent,
                    onChanged: (v) {
                      setState(() => _nonLinearity = v);
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveSettings(),
                  ),
                  Text('Brake strength: $_brakeStrength% at full pedal', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _brakeStrength.toDouble(),
                    min: 20,
                    max: 100,
                    divisions: 16,
                    activeColor: TruckColors.red500,
                    onChanged: (v) {
                      setState(() => _brakeStrength = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveSettings(),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Straighten In-Game Tires on Release', style: TextStyle(color: Colors.white, fontSize: 13)),
                    subtitle: const Text(
                      'Center PC steering axis immediately when wheel is released',
                      style: TextStyle(color: TruckColors.slate400, fontSize: 10.5),
                    ),
                    value: _snapCenterOnRelease,
                    activeThumbColor: TruckColors.accent,
                    onChanged: (val) {
                      setState(() => _snapCenterOnRelease = val);
                      setDlg(() {});
                      _saveSettings();
                    },
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tilt Steering (Gravity Sensor)', style: TextStyle(color: Colors.white, fontSize: 13)),
                    value: _tiltSteering,
                    activeThumbColor: TruckColors.accent,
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
                    activeColor: TruckColors.accent,
                    onChanged: (v) {
                      setState(() => _tiltRange = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveSettings(),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Haptic Feedback', style: TextStyle(color: Colors.white, fontSize: 13)),
                    value: _hapticsEnabled,
                    activeThumbColor: TruckColors.accent,
                    onChanged: (val) {
                      setState(() => _hapticsEnabled = val);
                      setDlg(() {});
                      _saveSettings();
                    },
                  ),
                  Text('Vibration intensity: $_hapticIntensity%', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _hapticIntensity.toDouble(),
                    min: 0,
                    max: 100,
                    activeColor: TruckColors.accent,
                    onChanged: (v) {
                      setState(() => _hapticIntensity = v.round());
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveSettings(),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Cockpit Sound Effects (Diesel/Horn/Air)', style: TextStyle(color: Colors.white, fontSize: 13)),
                    value: _soundEnabled,
                    activeThumbColor: TruckColors.accent,
                    onChanged: (val) {
                      setState(() => _soundEnabled = val);
                      _sound.setConfig(enabled: val);
                      setDlg(() {});
                      _saveSettings();
                    },
                  ),
                  Text('Sound volume: $_soundVolume%', style: const TextStyle(color: TruckColors.slate300, fontSize: 12)),
                  Slider(
                    value: _soundVolume.toDouble(),
                    min: 0,
                    max: 100,
                    activeColor: TruckColors.accent,
                    onChanged: (v) {
                      setState(() => _soundVolume = v.round());
                      _sound.setConfig(volume: v / 100.0);
                      setDlg(() {});
                    },
                    onChangeEnd: (_) => _saveSettings(),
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
                  _hapticsEnabled = true;
                  _hapticIntensity = 85;
                  _soundEnabled = true;
                  _soundVolume = 80;
                  _shifterMode = TruckShifterMode.sequential;
                  _tiltSteering = false;
                  _snapCenterOnRelease = true;
                  _tiltRange = 90;
                  _brakeStrength = 60;
                });
                _sound.stopTilt();
                _sound.setConfig(enabled: true, volume: 0.8);
                setDlg(() {});
                _saveSettings();
              },
              child: const Text('Reset Defaults', style: TextStyle(color: TruckColors.slate400)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: TruckColors.accent,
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
}

class _HeaderIconBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  const _HeaderIconBtn({
    required this.icon,
    this.color = TruckColors.slate300,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          margin: const EdgeInsets.only(left: 4),
          decoration: BoxDecoration(
            color: TruckColors.stepBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: TruckColors.border),
          ),
          child: Icon(icon, color: color, size: 17),
        ),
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
      padding: const EdgeInsets.all(5),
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

class _TileFrame extends StatelessWidget {
  final Widget child;
  const _TileFrame({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: TruckColors.tileBg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: TruckColors.border),
      ),
      child: child,
    );
  }
}

class _StepSquareBtn extends StatefulWidget {
  final IconData? icon;
  final String? text;
  final Color iconColor;
  final double iconSize;
  final VoidCallback onTap;

  const _StepSquareBtn({
    this.icon,
    this.text,
    this.iconColor = TruckColors.slate300,
    this.iconSize = 20,
    required this.onTap,
  });

  @override
  State<_StepSquareBtn> createState() => _StepSquareBtnState();
}

class _StepSquareBtnState extends State<_StepSquareBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) {
        setState(() => _down = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _down = false),
      child: Container(
        decoration: BoxDecoration(
          color: _down ? TruckColors.stepBgPressed : TruckColors.stepBg,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: TruckColors.border),
        ),
        alignment: Alignment.center,
        child: widget.icon != null
            ? Icon(widget.icon, color: widget.iconColor, size: widget.iconSize)
            : Text(
                widget.text ?? '',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: TruckColors.slate300,
                ),
              ),
      ),
    );
  }
}
