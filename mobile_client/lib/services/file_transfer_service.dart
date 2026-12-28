import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'connection_service.dart';

class FileTransferService extends ChangeNotifier {
  static final FileTransferService _instance = FileTransferService._internal();
  factory FileTransferService() => _instance;
  FileTransferService._internal();

  static const int filePort = 8892;
  static const MethodChannel _methodChannel = MethodChannel('com.touchcontroller.mobile_client/files');
  static const EventChannel _eventChannel = EventChannel('com.touchcontroller.mobile_client/file_events');

  StreamSubscription<dynamic>? _eventSub;
  bool _initialized = false;

  bool _isBusy = false;
  bool get isBusy => _isBusy;

  String _direction = '';
  String get direction => _direction;

  String _activeFileName = '';
  String get activeFileName => _activeFileName;

  int _transferredBytes = 0;
  int get transferredBytes => _transferredBytes;

  int _totalBytes = 0;
  int get totalBytes => _totalBytes;

  int _speedBps = 0;
  int get speedBps => _speedBps;

  int _percent = 0;
  int get percent => _percent;

  int _fileIndex = 0;
  int get fileIndex => _fileIndex;

  int _fileCount = 0;
  int get fileCount => _fileCount;

  String? _statusMessage;
  String? get statusMessage => _statusMessage;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    try {
      _eventSub = _eventChannel.receiveBroadcastStream().listen(
        _onNativeEvent,
        onError: (_) {},
      );
    } catch (_) {
      // Safe no-op in non-Android test harnesses
    }
  }

  void _onNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type']?.toString() ?? '';
    if (type == 'progress') {
      _isBusy = true;
      _errorMessage = null;
      _direction = raw['direction']?.toString() ?? '';
      _activeFileName = raw['fileName']?.toString() ?? '';
      _transferredBytes = (raw['transferred'] as num?)?.toInt() ?? 0;
      _totalBytes = (raw['total'] as num?)?.toInt() ?? 0;
      _speedBps = (raw['speedBps'] as num?)?.toInt() ?? 0;
      _percent = (raw['percent'] as num?)?.toInt() ?? 0;
      _fileIndex = (raw['fileIndex'] as num?)?.toInt() ?? 0;
      _fileCount = (raw['fileCount'] as num?)?.toInt() ?? 1;
      notifyListeners();
    } else if (type == 'complete') {
      _isBusy = false;
      final dir = raw['direction']?.toString() ?? '';
      final name = raw['fileName']?.toString() ?? '';
      final count = (raw['fileCount'] as num?)?.toInt() ?? 1;
      final savedPath = raw['savedPath']?.toString() ?? '';
      _percent = 100;
      if (dir == 'upload') {
        _statusMessage = count > 1
            ? 'Uploaded $count files to PC Shared Folder.'
            : 'Uploaded "$name" to PC Shared Folder.';
        ConnectionService().refreshSharedFiles();
      } else {
        _statusMessage = savedPath.isNotEmpty
            ? 'Saved "$name" to $savedPath'
            : 'Downloaded "$name" to Downloads/KernalLink.';
      }
      _errorMessage = null;
      notifyListeners();
    } else if (type == 'cancelled') {
      _isBusy = false;
      _statusMessage = 'Transfer cancelled.';
      notifyListeners();
    } else if (type == 'error') {
      _isBusy = false;
      _errorMessage = raw['message']?.toString() ?? 'File transfer failed.';
      notifyListeners();
    }
  }

  Future<List<Map<String, dynamic>>> pickFiles() async {
    ensureInitialized();
    try {
      final res = await _methodChannel.invokeMethod<List<dynamic>>('pickFiles');
      if (res == null) return const [];
      return res
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
    } on MissingPluginException {
      _errorMessage = 'Document picker is only available on Android devices.';
      notifyListeners();
      return const [];
    } catch (e) {
      _errorMessage = 'Could not open document picker: $e';
      notifyListeners();
      return const [];
    }
  }

  Future<bool> pickAndUploadFiles() async {
    ensureInitialized();
    final conn = ConnectionService();
    if (!conn.isConnected) {
      _errorMessage = 'Connect to a PC before uploading files.';
      notifyListeners();
      return false;
    }

    final picked = await pickFiles();
    if (picked.isEmpty) {
      return false;
    }

    if (!conn.pcFileModeEnabled) {
      conn.setFileModeEnabled(true);
      await Future.delayed(const Duration(milliseconds: 220));
    }

    _isBusy = true;
    _direction = 'upload';
    _activeFileName = picked.first['name']?.toString() ?? 'Preparing...';
    _transferredBytes = 0;
    _totalBytes = (picked.first['size'] as num?)?.toInt() ?? 0;
    _speedBps = 0;
    _percent = 0;
    _fileIndex = 0;
    _fileCount = picked.length;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final started = await _methodChannel.invokeMethod<bool>('uploadFiles', {
        'host': conn.host,
        'port': filePort,
        'files': picked,
      });
      return started == true;
    } catch (e) {
      _isBusy = false;
      _errorMessage = 'Upload could not start: $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> downloadFile(String name, {int expectedSize = 0}) async {
    ensureInitialized();
    final conn = ConnectionService();
    if (!conn.isConnected) {
      _errorMessage = 'Connect to a PC before downloading files.';
      notifyListeners();
      return false;
    }

    if (!conn.pcFileModeEnabled) {
      conn.setFileModeEnabled(true);
      await Future.delayed(const Duration(milliseconds: 220));
    }

    _isBusy = true;
    _direction = 'download';
    _activeFileName = name;
    _transferredBytes = 0;
    _totalBytes = expectedSize;
    _speedBps = 0;
    _percent = 0;
    _fileIndex = 0;
    _fileCount = 1;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final started = await _methodChannel.invokeMethod<bool>('downloadFile', {
        'host': conn.host,
        'port': filePort,
        'name': name,
        'size': expectedSize,
      });
      return started == true;
    } catch (e) {
      _isBusy = false;
      _errorMessage = 'Download could not start: $e';
      notifyListeners();
      return false;
    }
  }

  Future<void> cancelTransfer() async {
    try {
      await _methodChannel.invokeMethod('cancelTransfer');
    } catch (_) {}
  }

  void clearBanner() {
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double value = bytes.toDouble();
    int idx = 0;
    while (value >= 1024.0 && idx < units.length - 1) {
      value /= 1024.0;
      idx++;
    }
    final digits = idx == 0 ? 0 : (value >= 100 ? 0 : (value >= 10 ? 1 : 2));
    return '${value.toStringAsFixed(digits)} ${units[idx]}';
  }

  static String formatSpeed(int bytesPerSec) {
    if (bytesPerSec <= 0) return '-- MB/s';
    return '${formatBytes(bytesPerSec)}/s';
  }

  void disposeService() {
    _eventSub?.cancel();
    _eventSub = null;
    _initialized = false;
  }
}
