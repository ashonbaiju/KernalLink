import 'dart:async';
import 'package:flutter/services.dart';

/// Bridge to Android procedural diesel/air-brake/horn SoundEngine + hardware gravity TiltSensor.
class TruckSoundService {
  TruckSoundService._internal();
  static final TruckSoundService instance = TruckSoundService._internal();

  static const MethodChannel _method = MethodChannel('com.touchcontroller.mobile_client/truckpad');
  static const EventChannel _tiltEvents = EventChannel('com.touchcontroller.mobile_client/tilt');

  StreamSubscription<dynamic>? _tiltSub;

  Future<void> _invoke(String name, [Map<String, dynamic>? args]) async {
    try {
      await _method.invokeMethod(name, args);
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms
    } catch (_) {}
  }

  Future<void> setConfig({bool? enabled, double? volume, bool? muted}) => _invoke('setConfig', {
        'enabled': ?enabled,
        'volume': ?volume,
        'muted': ?muted,
      });

  Future<void> playClick() => _invoke('playClick');
  Future<void> playRetarderClick() => _invoke('playRetarderClick');
  Future<void> playGearShift() => _invoke('playGearShift');
  Future<void> playAirBrake() => _invoke('playAirBrake');
  Future<void> playTurnSignal(bool isTock) => _invoke('playTurnSignal', {'tock': isTock});
  Future<void> playCbSquelch() => _invoke('playCbSquelch');
  Future<void> startHorn() => _invoke('startHorn');
  Future<void> stopHorn() => _invoke('stopHorn');
  Future<void> startEngine() => _invoke('startEngine');
  Future<void> stopEngine() => _invoke('stopEngine');
  Future<void> updateEngineRpm(double rpm) => _invoke('updateEngineRpm', {'rpm': rpm});

  Future<bool> isTiltAvailable() async {
    try {
      final res = await _method.invokeMethod<bool>('isTiltAvailable');
      return res == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  void startTilt(void Function(double degrees) onAngle) {
    _tiltSub?.cancel();
    try {
      _tiltSub = _tiltEvents.receiveBroadcastStream().listen(
        (event) {
          if (event is num) onAngle(event.toDouble());
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  void stopTilt() {
    _tiltSub?.cancel();
    _tiltSub = null;
  }
}
