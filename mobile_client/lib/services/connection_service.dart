import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/status.dart' as status;
import 'clipboard_sync_service.dart';

enum ConnectionStateEnum { disconnected, connecting, connected }

class ConnectionService extends ChangeNotifier {
  static final ConnectionService _instance = ConnectionService._internal();
  factory ConnectionService() => _instance;
  ConnectionService._internal();

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _pingTimer;
  Timer? _connectTimeoutTimer;
  Completer<void>? _connectAbortCompleter;
  bool _abortAutoReconnectLoop = false;
  int _connectAttemptId = 0;
  int _manualConnectEpoch = 0;

  ConnectionStateEnum _state = ConnectionStateEnum.disconnected;
  ConnectionStateEnum get state => _state;
  bool get isConnected => _state == ConnectionStateEnum.connected;

  String _host = '127.0.0.1';
  int _port = 8889;
  String get host => _host;
  int get port => _port;
  String get address => '$_host:$_port';

  int _latencyMs = 0;
  int get latencyMs => _latencyMs;

  List<String> _recentHosts = [
    '127.0.0.1:8889', // USB Cable (ADB)
    '192.168.1.3:8889', // Wi-Fi LAN
    '192.168.42.129:8889', // USB Tethering default
  ];
  List<String> get recentHosts => List.unmodifiable(_recentHosts);

  double sensitivity = 1.0;
  double deadzone = 0.08;
  bool autoConnect = true;
  bool clipboardSyncEnabled = true;
  bool _userPausedAutoConnect = false;
  bool get userPausedAutoConnect => _userPausedAutoConnect;
  bool _isAutoConnecting = false;
  DateTime _lastAutoAttempt = DateTime.fromMillisecondsSinceEpoch(0);

  // --- LIVE PC TELEMETRY ---
  String? _pcHostname;
  bool _pcHasBattery = false;
  int? _pcBatteryPct;
  bool _pcIsCharging = false;
  bool _pcAcPower = true;
  int _pcVolume = 72;
  bool _pcMuted = false;
  int _pcBrightness = 80;
  bool _pcBrightnessSupported = true;
  List<String> _pcMacAddresses = [];
  bool _isPcSleeping = false;
  DateTime? _lastVolumeEditTime;
  DateTime? _lastBrightnessEditTime;

  String get pcHostname => _pcHostname ?? _discoveredHostname ?? 'My Windows PC';
  bool get pcHasBattery => _pcHasBattery;
  int? get pcBatteryPct => _pcBatteryPct;
  bool get pcIsCharging => _pcIsCharging;
  bool get pcAcPower => _pcAcPower;
  int get pcVolume => _pcVolume;
  bool get pcMuted => _pcMuted;
  int get pcBrightness => _pcBrightness;
  bool get pcBrightnessSupported => _pcBrightnessSupported;
  String? get pcMacAddress => _pcMacAddresses.isNotEmpty ? _pcMacAddresses.first : null;
  List<String> get pcMacAddresses => List.unmodifiable(_pcMacAddresses);
  bool get isPcSleeping => _isPcSleeping;

  // --- UDP AUTO-DISCOVERY ---
  RawDatagramSocket? _discoverySocket;
  bool _isStartingDiscovery = false;
  Future<void>? _initFuture;
  String? _discoveredHost;
  int _discoveredPort = 8889;
  String? _discoveredHostname;
  DateTime? _lastDiscoveredTime;

  String? get discoveredHost => _discoveredHost;
  int get discoveredPort => _discoveredPort;
  String? get discoveredHostname => _discoveredHostname;
  String? get discoveredAddress => _discoveredHost != null ? '$_discoveredHost:$_discoveredPort' : null;
  bool get hasDiscoveredServer =>
      _discoveredHost != null &&
      _lastDiscoveredTime != null &&
      DateTime.now().difference(_lastDiscoveredTime!).inSeconds < 15;

  Future<void> init() {
    return _initFuture ??= _initImpl();
  }

  Future<void> _initImpl() async {
    _userPausedAutoConnect = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      _host = prefs.getString('saved_host') ?? '127.0.0.1';
      _port = prefs.getInt('saved_port') ?? 8889;
      final savedRecent = prefs.getStringList('recent_hosts');
      if (savedRecent != null && savedRecent.isNotEmpty) {
        _recentHosts = savedRecent;
      }
      sensitivity = prefs.getDouble('sensitivity') ?? 1.0;
      deadzone = prefs.getDouble('deadzone') ?? 0.08;
      autoConnect = prefs.getBool('auto_connect') ?? true;
      clipboardSyncEnabled = prefs.getBool('clipboard_sync_enabled') ?? true;
      final clip = ClipboardSyncService();
      clip.onSendClipboardToPc = sendClipboardUpdate;
      clip.isConnectedCheck = () => isConnected;
      clip.setEnabled(clipboardSyncEnabled);
      final savedMacs = prefs.getStringList('saved_macs');
      if (savedMacs != null && savedMacs.isNotEmpty) {
        _pcMacAddresses = savedMacs;
      } else {
        final singleMac = prefs.getString('saved_mac');
        if (singleMac != null && singleMac.isNotEmpty) {
          _pcMacAddresses = [singleMac];
        }
      }
      notifyListeners();
    } catch (_) {}

    await startDiscovery();
  }

  Future<void> startDiscovery() async {
    if (_discoverySocket != null || _isStartingDiscovery) return;
    _isStartingDiscovery = true;
    try {
      RawDatagramSocket sock;
      final bool useReusePort = !kIsWeb && (Platform.isMacOS || Platform.isIOS);
      try {
        sock = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          8890,
          reuseAddress: true,
          reusePort: useReusePort,
        );
      } catch (_) {
        sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      }

      if (_discoverySocket != null) {
        sock.close();
        return;
      }

      sock.broadcastEnabled = true;
      sock.writeEventsEnabled = false;
      _discoverySocket = sock;
      sock.listen(
        (RawSocketEvent event) {
          if (event == RawSocketEvent.read) {
            for (int i = 0; i < 32; i++) {
              final dg = sock.receive();
              if (dg == null) break;
              _onDiscoveryPacket(dg);
            }
          }
        },
        onError: (_) {
          if (_discoverySocket == sock) _discoverySocket = null;
          try {
            sock.close();
          } catch (_) {}
        },
        onDone: () {
          if (_discoverySocket == sock) _discoverySocket = null;
        },
      );
      sendDiscoveryProbe();
    } catch (_) {
    } finally {
      _isStartingDiscovery = false;
    }
  }

  void stopDiscovery() {
    _discoverySocket?.close();
    _discoverySocket = null;
  }

  void _onDiscoveryPacket(Datagram dg) {
    try {
      final text = utf8.decode(dg.data);
      final json = jsonDecode(text);
      if (json is Map && (json['service'] == 'kernallink_server' || json['service'] == 'touch_pc_server')) {
        final String? hName = json['hostname'];
        final int p = json['port'] ?? 8889;
        final ips = json['ips'];

        final String senderIp = dg.address.address;
        String? ipToUse;
        if (senderIp.isNotEmpty && !senderIp.startsWith('127.') && senderIp != '0.0.0.0') {
          ipToUse = senderIp;
        } else if (ips is List && ips.isNotEmpty) {
          ipToUse = ips.first.toString();
        }

        if (ipToUse != null && ipToUse.isNotEmpty && !ipToUse.startsWith('127.')) {
          final changed = _discoveredHost != ipToUse || _discoveredHostname != hName;
          _discoveredHost = ipToUse;
          _discoveredHostname = hName;
          _discoveredPort = p;
          _lastDiscoveredTime = DateTime.now();

          // Also update recent hosts if not already there
          final addr = '$ipToUse:$p';
          if (!_recentHosts.contains(addr)) {
            _recentHosts.insert(0, addr);
            if (_recentHosts.length > 5) _recentHosts.removeLast();
          }

          if (changed) {
            notifyListeners();
          }

          if (autoConnect &&
              !_userPausedAutoConnect &&
              !_isAutoConnecting &&
              _state == ConnectionStateEnum.disconnected &&
              DateTime.now().difference(_lastAutoAttempt).inMilliseconds >= 2200) {
            _lastAutoAttempt = DateTime.now();
            unawaited(connect(addr, timeout: const Duration(seconds: 3), clearPause: false));
          }
        }
      }
    } catch (_) {}
  }

  Future<void> ensureConnected() async {
    startDiscovery();
    sendDiscoveryProbe();
    if (!autoConnect || _userPausedAutoConnect || _isAutoConnecting) return;
    if (_state != ConnectionStateEnum.disconnected) {
      if (isConnected) requestPcTelemetry();
      return;
    }

    _isAutoConnecting = true;
    _abortAutoReconnectLoop = false;
    final int loopEpoch = _manualConnectEpoch;
    try {
      // Give live UDP beacon a brief window to reply with exact LAN IP before falling back to saved hosts
      if (!hasDiscoveredServer) {
        await Future.delayed(const Duration(milliseconds: 350));
      }
      if (loopEpoch != _manualConnectEpoch ||
          _abortAutoReconnectLoop ||
          _state != ConnectionStateEnum.disconnected ||
          _userPausedAutoConnect ||
          !autoConnect) {
        return;
      }

      final candidates = <String>[];
      void addCandidate(String? addr) {
        if (addr == null) return;
        final trimmed = addr.trim();
        if (trimmed.isNotEmpty && !candidates.contains(trimmed)) {
          candidates.add(trimmed);
        }
      }

      if (hasDiscoveredServer) {
        addCandidate(discoveredAddress);
      }
      addCandidate(address);
      for (final h in _recentHosts) {
        if (!h.startsWith('127.0.0.1')) {
          addCandidate(h);
        }
      }
      addCandidate('127.0.0.1:8889');

      for (final target in candidates) {
        if (loopEpoch != _manualConnectEpoch ||
            _abortAutoReconnectLoop ||
            _state != ConnectionStateEnum.disconnected ||
            _userPausedAutoConnect ||
            !autoConnect) {
          break;
        }
        await connect(target, timeout: const Duration(milliseconds: 2200), clearPause: false);
        if (isConnected || _abortAutoReconnectLoop || loopEpoch != _manualConnectEpoch) break;
      }
    } finally {
      _isAutoConnecting = false;
    }
  }

  void onAppResumed() {
    _userPausedAutoConnect = false;
    if (isConnected) {
      requestPcTelemetry();
      ClipboardSyncService().onAppResumed();
      return;
    }
    ensureConnected();
  }

  void sendDiscoveryProbe() {
    try {
      final data = utf8.encode(jsonEncode({'service': 'find_kernallink', 'time': DateTime.now().millisecondsSinceEpoch}));
      for (final addr in const [
        '255.255.255.255',
        '192.168.1.255',
        '192.168.0.255',
        '192.168.43.255',
        '192.168.42.255',
      ]) {
        try {
          _discoverySocket?.send(data, InternetAddress(addr), 8890);
        } catch (_) {}
      }
      unawaited(_probeActiveSubnets(data));
    } catch (_) {}
  }

  Future<void> _probeActiveSubnets(List<int> data) async {
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4 && parts[0] != '127') {
            final bcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
            try {
              _discoverySocket?.send(data, InternetAddress(bcast), 8890);
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  String _formatFriendlyError(dynamic e, String targetHost, int targetPort) {
    final errStr = e.toString();
    final isLoopback = targetHost == '127.0.0.1' || targetHost == 'localhost';

    if (errStr.contains('Connection refused') || errStr.contains('errno = 111')) {
      if (isLoopback) {
        return 'Connection refused at 127.0.0.1:$targetPort.\n\n'
            '• USB Cable Mode: Ensure your phone is connected to your PC via USB with USB Debugging enabled, and start_server.bat is running on PC.\n'
            '• Wi-Fi Mode: Do not use 127.0.0.1. Tap your discovered PC or enter your PC\'s Wi-Fi IP address shown in the PC server window!';
      } else {
        return 'Connection refused at $targetHost:$targetPort.\n\n'
            'The PC server is not running or not listening on port $targetPort. Run start_server.bat once on your PC (it stays active across restarts until stop_server.bat is run).';
      }
    }

    if (errStr.contains('timed out') || errStr.contains('TimeoutException') || errStr.contains('No route to host')) {
      return 'Connection timed out to $targetHost:$targetPort.\n\n'
          '• Ensure PC and phone are connected to the SAME Wi-Fi network.\n'
          '• Check if Windows Firewall is blocking port $targetPort on your PC.';
    }

    return 'Could not connect to $targetHost:$targetPort:\n$errStr';
  }

  Future<void> saveSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_host', _host);
      await prefs.setInt('saved_port', _port);
      await prefs.setStringList('recent_hosts', _recentHosts);
      await prefs.setDouble('sensitivity', sensitivity);
      await prefs.setDouble('deadzone', deadzone);
      await prefs.setBool('auto_connect', autoConnect);
      await prefs.setBool('clipboard_sync_enabled', clipboardSyncEnabled);
      if (_pcMacAddresses.isNotEmpty) {
        await prefs.setString('saved_mac', _pcMacAddresses.first);
        await prefs.setStringList('saved_macs', _pcMacAddresses);
      }
    } catch (_) {}
  }

  Future<void> connect(
    String targetAddress, {
    Duration timeout = const Duration(seconds: 6),
    bool clearPause = true,
  }) async {
    final int attemptId = ++_connectAttemptId;
    if (clearPause) {
      _manualConnectEpoch++;
      _abortAutoReconnectLoop = true;
      _userPausedAutoConnect = false;
    }
    _disconnectInternal();

    String cleanAddress = targetAddress.trim().replaceAll('http://', '').replaceAll('ws://', '');
    if (cleanAddress.contains(':')) {
      final parts = cleanAddress.split(':');
      _host = parts[0];
      _port = int.tryParse(parts[1]) ?? 8889;
    } else {
      _host = cleanAddress;
      _port = 8889;
    }

    if (!_recentHosts.contains(address)) {
      _recentHosts.insert(0, address);
      if (_recentHosts.length > 5) _recentHosts.removeLast();
    }
    saveSettings();

    _state = ConnectionStateEnum.connecting;
    _lastError = null;
    notifyListeners();

    final wsUri = Uri.parse('ws://$_host:$_port');
    WebSocketChannel? channel;
    try {
      channel = WebSocketChannel.connect(wsUri);
      _channel = channel;
      final abortCompleter = Completer<void>();
      _connectAbortCompleter = abortCompleter;
      final readyFuture = channel.ready;
      readyFuture.ignore();

      _connectTimeoutTimer?.cancel();
      _connectTimeoutTimer = Timer(timeout, () {
        if (!abortCompleter.isCompleted) {
          abortCompleter.completeError(TimeoutException('Connection timed out', timeout));
        }
      });

      await Future.any([readyFuture, abortCompleter.future]);
      _connectTimeoutTimer?.cancel();
      _connectTimeoutTimer = null;
      if (_connectAbortCompleter == abortCompleter) {
        _connectAbortCompleter = null;
      }
      if (attemptId != _connectAttemptId || _channel != channel || abortCompleter.isCompleted) {
        try {
          channel.sink.close(status.normalClosure);
        } catch (_) {}
        return;
      }

      _subscription = channel.stream.listen(
        _onMessage,
        onError: (err) {
          if (attemptId != _connectAttemptId || _channel != channel) return;
          _lastError = _formatFriendlyError(err, _host, _port);
          _disconnectInternal(onlyIfChannel: channel);
        },
        onDone: () {
          if (attemptId != _connectAttemptId || _channel != channel) return;
          _disconnectInternal(onlyIfChannel: channel);
        },
      );

      _state = ConnectionStateEnum.connected;
      _lastError = null;
      notifyListeners();

      _startPingLoop();
    } catch (e) {
      if (attemptId != _connectAttemptId || (channel != null && _channel != channel)) {
        try {
          channel?.sink.close(status.normalClosure);
        } catch (_) {}
        return;
      }
      _lastError = _formatFriendlyError(e, _host, _port);
      _disconnectInternal(onlyIfChannel: channel);
    }
  }

  String? _lastError;
  String? get lastError => _lastError;

  // --- SCREEN STREAMING & DUAL MONITOR (SPACEDESK & VDD) ---
  final ValueNotifier<Uint8List?> screenFrameNotifier = ValueNotifier<Uint8List?>(null);
  final ValueNotifier<List<Map<String, dynamic>>> monitorsNotifier = ValueNotifier<List<Map<String, dynamic>>>([]);
  final ValueNotifier<Map<String, dynamic>> spacedeskStatusNotifier = ValueNotifier<Map<String, dynamic>>({});
  final ValueNotifier<Map<String, dynamic>> vddStatusNotifier = ValueNotifier<Map<String, dynamic>>({});
  final ValueNotifier<Map<String, dynamic>> streamConfigNotifier = ValueNotifier<Map<String, dynamic>>({});
  final ValueNotifier<Map<String, dynamic>> audioStatusNotifier = ValueNotifier<Map<String, dynamic>>({});
  final ValueNotifier<Map<String, dynamic>> featureStateNotifier = ValueNotifier<Map<String, dynamic>>({});
  final ValueNotifier<Map<String, dynamic>> driverStatusNotifier = ValueNotifier<Map<String, dynamic>>({});
  final ValueNotifier<List<Map<String, dynamic>>> fileListNotifier = ValueNotifier<List<Map<String, dynamic>>>([]);
  final ValueNotifier<String> sharedDirNotifier = ValueNotifier<String>('');
  final ValueNotifier<String> remoteClipboardNotifier = ValueNotifier<String>('');

  bool _isMonitorModeEnabled = false;
  bool get isMonitorModeEnabled => _isMonitorModeEnabled;
  bool _pcScreenModeEnabled = false;
  bool get pcScreenModeEnabled => _pcScreenModeEnabled;
  bool _pcAudioModeEnabled = false;
  bool get pcAudioModeEnabled => _pcAudioModeEnabled;
  bool _isFileModeEnabled = false;
  bool get isFileModeEnabled => _isFileModeEnabled;
  bool _pcFileModeEnabled = false;
  bool get pcFileModeEnabled => _pcFileModeEnabled;
  bool _pcClipboardSyncEnabled = true;
  bool get pcClipboardSyncEnabled => _pcClipboardSyncEnabled;
  Map<String, dynamic> get driverStatus => driverStatusNotifier.value;

  bool _isScreenStreaming = false;
  bool get isScreenStreaming => _isScreenStreaming;

  void Function(Map<String, dynamic>)? debugPacketInterceptor;

  @visibleForTesting
  void debugSetConnectionState(ConnectionStateEnum nextState) {
    _state = nextState;
    notifyListeners();
  }

  @visibleForTesting
  void debugInjectMessage(dynamic raw) {
    _onMessage(raw is Map ? jsonEncode(raw) : raw);
  }

  void disconnect({bool userInitiated = false}) {
    _connectAttemptId++;
    _abortAutoReconnectLoop = true;
    if (userInitiated) {
      _manualConnectEpoch++;
      _userPausedAutoConnect = true;
    }
    _disconnectInternal();
  }

  void _disconnectInternal({WebSocketChannel? onlyIfChannel}) {
    if (onlyIfChannel != null && _channel != onlyIfChannel) {
      return;
    }
    _connectTimeoutTimer?.cancel();
    _connectTimeoutTimer = null;
    if (_connectAbortCompleter != null && !_connectAbortCompleter!.isCompleted) {
      _connectAbortCompleter!.complete();
    }
    _connectAbortCompleter = null;
    if (_state == ConnectionStateEnum.connected && (_isScreenStreaming || _isMonitorModeEnabled)) {
      setMonitorModeEnabled(false, sendToPc: true);
    }
    if (_state == ConnectionStateEnum.connected && (_isFileModeEnabled || _pcFileModeEnabled)) {
      setFileModeEnabled(false, sendToPc: true);
    }
    _isMonitorModeEnabled = false;
    _isScreenStreaming = false;
    _pcScreenModeEnabled = false;
    _pcAudioModeEnabled = false;
    _isFileModeEnabled = false;
    _pcFileModeEnabled = false;
    _pingTimer?.cancel();
    _pingTimer = null;
    _subscription?.cancel();
    _subscription = null;
    try {
      _channel?.sink.close(status.normalClosure);
    } catch (_) {}
    _channel = null;

    if (_state != ConnectionStateEnum.disconnected) {
      _state = ConnectionStateEnum.disconnected;
      _latencyMs = 0;
      notifyListeners();
    }
  }

  bool _loggedFirstFrame = false;

  void _onMessage(dynamic raw) {
    if (raw is ByteBuffer) {
      final bytes = raw.asUint8List();
      if (!_loggedFirstFrame) {
        _loggedFirstFrame = true;
        debugPrint('[DualMonitor] First screen frame received: ${bytes.length} bytes');
      }
      screenFrameNotifier.value = bytes;
      return;
    }

    if (raw is List<int>) {
      final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
      if (!_loggedFirstFrame) {
        _loggedFirstFrame = true;
        debugPrint('[DualMonitor] First screen frame received: ${bytes.length} bytes');
      }
      screenFrameNotifier.value = bytes;
      return;
    }

    try {
      final data = jsonDecode(raw.toString());
      if (data is Map<String, dynamic>) {
        final type = data['type'];
        if (type == 'pong') {
          final int sentTime = data['t'] ?? 0;
          if (sentTime > 0) {
            final now = DateTime.now().millisecondsSinceEpoch;
            _latencyMs = (now - sentTime).clamp(0, 9999);
            notifyListeners();
          }
        } else if (type == 'screen_meta') {
          if (data['monitors'] is List) {
            monitorsNotifier.value = List<Map<String, dynamic>>.from(
              (data['monitors'] as List).map((m) => Map<String, dynamic>.from(m)),
            );
          }
          if (data['spacedesk'] is Map) {
            spacedeskStatusNotifier.value = Map<String, dynamic>.from(data['spacedesk']);
          }
          if (data['vdd'] is Map) {
            vddStatusNotifier.value = Map<String, dynamic>.from(data['vdd']);
          }
          notifyListeners();
        } else if (type == 'stream_config') {
          streamConfigNotifier.value = Map<String, dynamic>.from(data);
          notifyListeners();
        } else if (type == 'audio_status') {
          audioStatusNotifier.value = Map<String, dynamic>.from(data);
          notifyListeners();
        } else if (type == 'feature_state') {
          featureStateNotifier.value = Map<String, dynamic>.from(data);
          _pcScreenModeEnabled = data['screen_on'] == true;
          _pcAudioModeEnabled = data['audio_on'] == true;
          _pcFileModeEnabled = data['file_on'] == true;
          if (data['clipboard_on'] is bool) {
            _pcClipboardSyncEnabled = data['clipboard_on'] as bool;
          }
          if (data['shared_dir'] is String) {
            sharedDirNotifier.value = data['shared_dir'] as String;
          }
          if (!_pcScreenModeEnabled) {
            _isMonitorModeEnabled = false;
            _isScreenStreaming = false;
            screenFrameNotifier.value = null;
          } else {
            _isMonitorModeEnabled = true;
          }
          notifyListeners();
        } else if (type == 'clipboard_update') {
          final text = data['text']?.toString() ?? '';
          if (text.isNotEmpty && clipboardSyncEnabled) {
            remoteClipboardNotifier.value = text;
            final clip = ClipboardSyncService();
            clip.onSendClipboardToPc = sendClipboardUpdate;
            clip.isConnectedCheck = () => isConnected;
            unawaited(clip.handleRemoteClipboardUpdate(
              text,
              source: data['source']?.toString() ?? 'pc',
              historyItems: data['history'] is List ? (data['history'] as List) : null,
            ));
            notifyListeners();
          }
        } else if (type == 'clipboard_history') {
          if (data['items'] is List && clipboardSyncEnabled) {
            final clip = ClipboardSyncService();
            clip.onSendClipboardToPc = sendClipboardUpdate;
            clip.isConnectedCheck = () => isConnected;
            clip.handleRemoteHistory(data['items'] as List);
            notifyListeners();
          }
        } else if (type == 'file_list') {
          if (data['shared_dir'] is String) {
            sharedDirNotifier.value = data['shared_dir'] as String;
          }
          if (data['running'] is bool) {
            _pcFileModeEnabled = data['running'] as bool;
          }
          if (data['files'] is List) {
            fileListNotifier.value = List<Map<String, dynamic>>.from(
              (data['files'] as List)
                  .whereType<Map>()
                  .map((f) => Map<String, dynamic>.from(f)),
            );
          }
          notifyListeners();
        } else if (type == 'driver_status') {
          driverStatusNotifier.value = Map<String, dynamic>.from(data);
          notifyListeners();
        } else if (type == 'handshake_ack') {
          final clip = ClipboardSyncService();
          clip.onSendClipboardToPc = sendClipboardUpdate;
          clip.isConnectedCheck = () => isConnected;
          if (clipboardSyncEnabled) {
            sendPacket({'type': 'clipboard_sync_control', 'action': 'start'});
            clip.onConnected();
          } else {
            sendPacket({'type': 'clipboard_sync_control', 'action': 'stop'});
          }
          if (_isPcSleeping) {
            _isPcSleeping = false;
            notifyListeners();
          }
        } else if (type == 'power_action_ack') {
          final ackAct = data['action']?.toString();
          if (ackAct == 'sleep' || ackAct == 'display_off') {
            _isPcSleeping = true;
            notifyListeners();
          } else if (ackAct == 'wake') {
            _isPcSleeping = false;
            notifyListeners();
          }
        } else if (type == 'pc_telemetry') {
          final now = DateTime.now();
          _isPcSleeping = false;
          if (data['hostname'] is String && (data['hostname'] as String).isNotEmpty) {
            _pcHostname = data['hostname'] as String;
          }
          _pcHasBattery = data['has_battery'] == true;
          _pcBatteryPct = (data['battery_pct'] as num?)?.toInt();
          _pcIsCharging = data['is_charging'] == true;
          _pcAcPower = data['ac_online'] != false;
          if (data['volume'] is num &&
              (_lastVolumeEditTime == null || now.difference(_lastVolumeEditTime!).inMilliseconds > 700)) {
            _pcVolume = (data['volume'] as num).toInt().clamp(0, 100);
          }
          _pcMuted = data['muted'] == true;
          if (data['brightness'] is num &&
              (_lastBrightnessEditTime == null || now.difference(_lastBrightnessEditTime!).inMilliseconds > 700)) {
            _pcBrightness = (data['brightness'] as num).toInt().clamp(0, 100);
          }
          if (data['brightness_supported'] is bool) {
            _pcBrightnessSupported = data['brightness_supported'] as bool;
          }

          final parsedMacs = <String>[];
          if (data['macs'] is List) {
            for (final m in (data['macs'] as List)) {
              final s = m.toString().trim();
              if (s.isNotEmpty && !parsedMacs.contains(s)) parsedMacs.add(s);
            }
          }
          if (data['mac'] is String && (data['mac'] as String).trim().isNotEmpty) {
            final single = (data['mac'] as String).trim();
            if (!parsedMacs.contains(single)) parsedMacs.insert(0, single);
          }
          if (parsedMacs.isNotEmpty && !listEquals(_pcMacAddresses, parsedMacs)) {
            _pcMacAddresses = parsedMacs;
            saveSettings();
          }
          notifyListeners();
        } else if (type == 'screen_stop_ack' || type == 'screen_disabled') {
          _isScreenStreaming = false;
          if (data['reason'] == 'monitor_mode_disabled' || data['reason'] == 'screen_stop_all') {
            _isMonitorModeEnabled = false;
            _pcScreenModeEnabled = false;
          }
          screenFrameNotifier.value = null;
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  void _startPingLoop() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      if (isConnected) {
        sendPacket({
          'type': 'ping',
          't': DateTime.now().millisecondsSinceEpoch,
        });
      }
    });
  }

  void sendPacket(Map<String, dynamic> packet) {
    debugPacketInterceptor?.call(packet);
    if (_state == ConnectionStateEnum.connected && _channel != null) {
      try {
        _channel!.sink.add(jsonEncode(packet));
      } catch (_) {
        disconnect();
      }
    }
  }

  void send(Map<String, dynamic> packet) => sendPacket(packet);

  // --- CONTROLLER TRANSMIT METHODS ---

  void sendGamepad({
    required double lx,
    required double ly,
    required double rx,
    required double ry,
    required double lt,
    required double rt,
    required Set<String> buttons,
  }) {
    sendPacket({
      'type': 'gamepad',
      'lx': lx,
      'ly': ly,
      'rx': rx,
      'ry': ry,
      'lt': lt,
      'rt': rt,
      'buttons': buttons.toList(),
    });
  }

  void sendMouseMove(double dx, double dy) {
    sendPacket({
      'type': 'mouse_move',
      'dx': dx * sensitivity,
      'dy': dy * sensitivity,
    });
  }

  void sendMouseClick(String button, {String action = 'click'}) {
    sendPacket({
      'type': 'mouse_click',
      'button': button, // left, right, middle
      'action': action, // click, down, up
    });
  }

  void sendMouseScroll(int dy) {
    sendPacket({
      'type': 'mouse_scroll',
      'dy': dy,
    });
  }

  void sendZoom(String direction, {int amount = 120}) {
    sendPacket({
      'type': 'zoom',
      'direction': direction,
      'amount': amount,
    });
  }

  void sendKey(String key, {String action = 'press'}) {
    sendPacket({
      'type': 'key',
      'key': key,
      'action': action,
    });
  }

  void sendText(String text) {
    sendPacket({
      'type': 'text',
      'text': text,
    });
  }

  void sendMedia(String action) {
    sendPacket({
      'type': 'media',
      'action': action,
    });
  }

  void sendCombo(List<String> keys) {
    sendPacket({
      'type': 'combo',
      'keys': keys,
    });
  }

  // --- SCREEN STREAMING & SPACEDESK METHODS (STRICT ON-DEMAND GATED) ---

  void setMonitorModeEnabled(bool enabled, {bool sendToPc = true}) {
    if (!enabled) {
      final wasActive = _isMonitorModeEnabled || _isScreenStreaming;
      _isMonitorModeEnabled = false;
      if (_isScreenStreaming) {
        _isScreenStreaming = false;
        sendPacket({'type': 'screen_stop'});
      }
      if (wasActive && sendToPc) {
        sendPacket({'type': 'monitor_mode_control', 'action': 'stop'});
      }
      screenFrameNotifier.value = null;
      notifyListeners();
      return;
    }

    _isMonitorModeEnabled = true;
    if (sendToPc) {
      sendPacket({'type': 'monitor_mode_control', 'action': 'start'});
    }
    notifyListeners();
  }

  void startScreenStream({
    int monitor = 0,
    int quality = 80,
    int fps = 60,
    double scale = 1.0,
  }) {
    _isMonitorModeEnabled = true;
    _loggedFirstFrame = false;
    _isScreenStreaming = true;
    debugPrint('[DualMonitor] Requesting screen stream (monitor=$monitor, ${fps}fps, Q$quality, scale=$scale)...');
    sendPacket({
      'type': 'screen_start',
      'monitor': monitor,
      'quality': quality,
      'fps': fps,
      'scale': scale,
    });
    requestMonitors();
    notifyListeners();
  }

  void stopScreenStream() {
    if (_isScreenStreaming) {
      _isScreenStreaming = false;
      sendPacket({'type': 'screen_stop'});
      screenFrameNotifier.value = null;
      notifyListeners();
    }
  }

  void requestMonitors() {
    if (!_isMonitorModeEnabled) return;
    sendPacket({'type': 'get_monitors'});
  }

  void sendScreenTouch({
    required String action, // down, move, up, tap, double_tap, right_click, scroll
    required double normX,
    required double normY,
    int monitor = 0,
    int deltaY = 0,
    String button = 'left',
  }) {
    if (!_isMonitorModeEnabled) return;
    sendPacket({
      'type': 'screen_touch',
      'action': action,
      'x': normX.clamp(0.0, 1.0),
      'y': normY.clamp(0.0, 1.0),
      'monitor': monitor,
      'delta_y': deltaY,
      'button': button,
    });
  }

  void setWindowsDisplayMode(String mode) {
    if (!_isMonitorModeEnabled && mode != 'internal') return;
    sendPacket({
      'type': 'display_switch',
      'mode': mode, // extend, clone, internal
    });
  }

  void controlSpacedesk(String action) {
    if (!_isMonitorModeEnabled) return;
    sendPacket({
      'type': 'spacedesk_action',
      'action': action, // start, stop, launch_console
    });
  }

  void controlVirtualDisplay(String action) {
    if (!_isMonitorModeEnabled) return;
    sendPacket({
      'type': 'vdd_action',
      'action': action, // install, uninstall, enable, disable
    });
  }

  // --- TWO-WAY SHARED FOLDER & HEAVY FILE TRANSFER (STRICT ON-DEMAND) ---

  void setFileModeEnabled(bool enabled, {bool sendToPc = true}) {
    _isFileModeEnabled = enabled;
    if (sendToPc) {
      sendPacket({
        'type': 'file_mode_control',
        'action': enabled ? 'start' : 'stop',
      });
    }
    notifyListeners();
  }

  void requestSharedFiles() {
    _isFileModeEnabled = true;
    sendPacket({'type': 'get_shared_files'});
    notifyListeners();
  }

  void refreshSharedFiles() {
    _isFileModeEnabled = true;
    sendPacket({'type': 'file_mode_control', 'action': 'refresh'});
  }

  void openPcSharedFolder() {
    sendPacket({'type': 'file_mode_control', 'action': 'open_folder'});
  }

  void setPcSharedDir(String path) {
    if (path.trim().isEmpty) return;
    sendPacket({'type': 'file_mode_control', 'action': 'set_dir', 'path': path.trim()});
  }

  // --- TWO-WAY CLIPBOARD SYNC (PHONE <-> PC) ---

  void sendClipboardUpdate(String text) {
    if (!clipboardSyncEnabled || text.isEmpty) return;
    sendPacket({
      'type': 'clipboard_update',
      'text': text,
    });
  }

  void requestPcClipboard() {
    if (!clipboardSyncEnabled) return;
    sendPacket({'type': 'clipboard_get'});
  }

  void requestClipboardHistory() {
    if (!clipboardSyncEnabled) return;
    sendPacket({'type': 'clipboard_history_get'});
  }

  void clearClipboardHistory() {
    ClipboardSyncService().clearHistory();
    if (isConnected) {
      sendPacket({'type': 'clipboard_clear_history'});
    }
    notifyListeners();
  }

  void setClipboardSyncEnabled(bool enabled) {
    clipboardSyncEnabled = enabled;
    final clip = ClipboardSyncService();
    clip.onSendClipboardToPc = sendClipboardUpdate;
    clip.isConnectedCheck = () => isConnected;
    clip.setEnabled(enabled);
    if (isConnected) {
      sendPacket({
        'type': 'clipboard_sync_control',
        'action': enabled ? 'start' : 'stop',
      });
      if (enabled) {
        clip.onConnected();
      }
    }
    saveSettings();
    notifyListeners();
  }

  void requestDriverSetup({List<String>? targets}) {
    sendPacket({
      'type': 'request_driver_setup',
      'targets': ?targets,
    });
  }

  void requestPcTelemetry() {
    sendPacket({'type': 'get_pc_telemetry'});
  }

  void setPcVolume(int percent, {bool? mute}) {
    _lastVolumeEditTime = DateTime.now();
    _pcVolume = percent.clamp(0, 100);
    if (mute != null) _pcMuted = mute;
    notifyListeners();
    sendPacket({
      'type': 'set_system_volume',
      'volume': _pcVolume,
      'mute': ?mute,
    });
  }

  void setPcBrightness(int percent) {
    _lastBrightnessEditTime = DateTime.now();
    _pcBrightness = percent.clamp(0, 100);
    notifyListeners();
    sendPacket({
      'type': 'set_brightness',
      'brightness': _pcBrightness,
    });
  }

  void sendPowerAction(String action) {
    sendPacket({
      'type': 'power_action',
      'action': action, // sleep, wake, display_off, lock, restart, shutdown
    });
    if (action == 'sleep' || action == 'display_off') {
      _isPcSleeping = true;
      notifyListeners();
    } else if (action == 'wake') {
      _isPcSleeping = false;
      notifyListeners();
    }
  }

  void clearSleepFlag() {
    if (_isPcSleeping) {
      _isPcSleeping = false;
      notifyListeners();
    }
  }

  /// Broadcasts Wake-on-LAN magic packets for all known physical MACs + reconnects cleanly.
  Future<void> wakePc() async {
    if (isConnected) {
      sendPacket({'type': 'power_action', 'action': 'wake'});
      _isPcSleeping = false;
      notifyListeners();
      requestPcTelemetry();
      return;
    }

    // Collect every known LAN target IP + subnet broadcast
    final bcastIps = <String>{'255.255.255.255'};
    void addIpTargets(String? hostAddr) {
      if (hostAddr == null || hostAddr.isEmpty) return;
      final pureIp = hostAddr.split(':').first.trim();
      if (pureIp.isEmpty || pureIp == '127.0.0.1' || pureIp == 'localhost') return;
      bcastIps.add(pureIp);
      final octets = pureIp.split('.');
      if (octets.length == 4) {
        bcastIps.add('${octets[0]}.${octets[1]}.${octets[2]}.255');
      }
    }

    addIpTargets(_host);
    addIpTargets(_discoveredHost);
    for (final h in _recentHosts) {
      addIpTargets(h);
    }

    // Build and burst 102-byte Wake-on-LAN Magic Packets for every saved physical MAC
    final packets = <Uint8List>[];
    for (final macStr in _pcMacAddresses) {
      final cleanHex = macStr.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
      if (cleanHex.length == 12) {
        final macBytes = Uint8List(6);
        for (int i = 0; i < 6; i++) {
          macBytes[i] = int.parse(cleanHex.substring(i * 2, i * 2 + 2), radix: 16);
        }
        final magic = Uint8List(102);
        for (int i = 0; i < 6; i++) {
          magic[i] = 0xFF;
        }
        for (int rep = 0; rep < 16; rep++) {
          magic.setRange(6 + rep * 6, 12 + rep * 6, macBytes);
        }
        packets.add(magic);
      }
    }

    if (packets.isNotEmpty) {
      try {
        final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        sock.broadcastEnabled = true;
        for (int burst = 0; burst < 3; burst++) {
          for (final magic in packets) {
            for (final ip in bcastIps) {
              for (final port in const [9, 7]) {
                try {
                  sock.send(magic, InternetAddress(ip), port);
                } catch (_) {}
              }
            }
          }
          if (burst < 2) {
            await Future.delayed(const Duration(milliseconds: 65));
          }
        }
        sock.close();
      } catch (_) {}
    }

    // Attempt reconnect (prefer LAN host if USB loopback isn't awake yet)
    String target = address;
    if (_host == '127.0.0.1') {
      final nonLoop = _recentHosts.firstWhere(
        (h) => !h.startsWith('127.0.0.1'),
        orElse: () => discoveredAddress ?? address,
      );
      target = nonLoop;
    }
    await connect(target);
  }
}


