import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ClipboardHistoryEntry {
  final String text;
  final String source; // 'pc' or 'phone'
  final int ts;

  const ClipboardHistoryEntry({
    required this.text,
    required this.source,
    required this.ts,
  });
}

class ClipboardSyncService extends ChangeNotifier {
  static final ClipboardSyncService _instance = ClipboardSyncService._internal();
  factory ClipboardSyncService() => _instance;
  ClipboardSyncService._internal();

  static const MethodChannel _methodChannel = MethodChannel('com.touchcontroller.mobile_client/clipboard');
  static const EventChannel _eventChannel = EventChannel('com.touchcontroller.mobile_client/clipboard_events');
  static const int maxChars = 512 * 1024;
  static const int maxHistoryItems = 30;

  StreamSubscription<dynamic>? _eventSub;
  bool _initialized = false;

  bool _enabled = true;
  bool get enabled => _enabled;

  String _lastSyncedText = '';
  String get lastSyncedText => _lastSyncedText;

  String _lastDirection = ''; // 'phone_to_pc' or 'pc_to_phone'
  String get lastDirection => _lastDirection;

  DateTime? _lastSyncedAt;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  final List<ClipboardHistoryEntry> _history = [];
  List<ClipboardHistoryEntry> get history => List.unmodifiable(_history);

  String _lastEmittedText = '';
  String _lastRemoteText = '';
  DateTime _lastRemoteAt = DateTime.fromMillisecondsSinceEpoch(0);

  void Function(String text)? onSendClipboardToPc;
  bool Function()? isConnectedCheck;

  @visibleForTesting
  Future<String?> Function()? debugClipboardReader;
  @visibleForTesting
  Future<bool> Function(String text)? debugClipboardWriter;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    try {
      _eventSub = _eventChannel.receiveBroadcastStream().listen(
        _onNativeEvent,
        onError: (_) {},
      );
      unawaited(_methodChannel.invokeMethod('setEnabled', {'enabled': _enabled}).catchError((_) => null));
    } catch (_) {
      // Safe no-op in non-Android test environments
    }
  }

  void _onNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    if (raw['type']?.toString() != 'clipboard_changed') return;
    final text = raw['text']?.toString() ?? '';
    if (text.isEmpty) return;
    final force = raw['force'] == true;
    _processLocalCopiedText(text, force: force);
  }

  void recordLocalHistory(String rawText, {String source = 'phone', int? ts}) {
    if (rawText.isEmpty) return;
    final text = rawText.length > maxChars ? rawText.substring(0, maxChars) : rawText;
    final stamp = ts ?? DateTime.now().millisecondsSinceEpoch;
    _history.removeWhere((item) => item.text == text);
    _history.insert(0, ClipboardHistoryEntry(text: text, source: source, ts: stamp));
    if (_history.length > maxHistoryItems) {
      _history.removeRange(maxHistoryItems, _history.length);
    }
  }

  void handleRemoteHistory(List<dynamic> rawItems) {
    ensureInitialized();
    if (!_enabled) return;
    final merged = <ClipboardHistoryEntry>[];
    final seen = <String>{};

    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final txt = raw['text']?.toString() ?? '';
      if (txt.isEmpty || seen.contains(txt)) continue;
      seen.add(txt);
      merged.add(
        ClipboardHistoryEntry(
          text: txt,
          source: raw['source']?.toString() == 'phone' ? 'phone' : 'pc',
          ts: (raw['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }

    // Preserve any phone-side entries not yet in remote list
    for (final existing in _history) {
      if (!seen.contains(existing.text)) {
        seen.add(existing.text);
        merged.add(existing);
      }
    }

    merged.sort((a, b) => b.ts.compareTo(a.ts));
    _history
      ..clear()
      ..addAll(merged.take(maxHistoryItems));

    if (_history.isNotEmpty && _lastSyncedText.isEmpty) {
      _lastSyncedText = _history.first.text;
      _lastDirection = _history.first.source == 'phone' ? 'phone_to_pc' : 'pc_to_phone';
    }
    notifyListeners();
  }

  void _processLocalCopiedText(String rawText, {bool force = false}) {
    if (!_enabled || rawText.isEmpty) return;
    final text = rawText.length > maxChars ? rawText.substring(0, maxChars) : rawText;

    final now = DateTime.now();
    if (!force && text == _lastRemoteText && now.difference(_lastRemoteAt).inMilliseconds < 2500) {
      return;
    }
    if (!force && text == _lastEmittedText) {
      return;
    }

    _lastEmittedText = text;
    _lastSyncedText = text;
    _lastDirection = 'phone_to_pc';
    _lastSyncedAt = now;
    recordLocalHistory(text, source: 'phone', ts: now.millisecondsSinceEpoch);
    if (isConnectedCheck?.call() ?? false) {
      onSendClipboardToPc?.call(text);
    }
    notifyListeners();
  }

  Future<String?> readLocalClipboard() async {
    if (debugClipboardReader != null) {
      return await debugClipboardReader!();
    }
    try {
      final res = await _methodChannel.invokeMethod<String>('getClipboardText');
      if (res != null && res.isNotEmpty) return res;
    } on MissingPluginException {
      try {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        return data?.text;
      } catch (_) {}
    } catch (_) {}
    return null;
  }

  Future<bool> writeLocalClipboard(String text) async {
    if (debugClipboardWriter != null) {
      return await debugClipboardWriter!(text);
    }
    try {
      final ok = await _methodChannel.invokeMethod<bool>('setClipboardText', {'text': text});
      if (ok == true) return true;
    } on MissingPluginException {
      try {
        await Clipboard.setData(ClipboardData(text: text));
        return true;
      } catch (_) {}
    } catch (_) {}

    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> handleRemoteClipboardUpdate(
    String rawText, {
    String source = 'pc',
    List<dynamic>? historyItems,
  }) async {
    ensureInitialized();
    if (!_enabled || rawText.isEmpty) return false;
    final text = rawText.length > maxChars ? rawText.substring(0, maxChars) : rawText;
    final now = DateTime.now();

    _lastRemoteText = text;
    _lastRemoteAt = now;
    _lastEmittedText = text;
    _lastSyncedText = text;
    _lastDirection = 'pc_to_phone';
    _lastSyncedAt = now;

    if (historyItems != null) {
      handleRemoteHistory(historyItems);
    } else {
      recordLocalHistory(text, source: source, ts: now.millisecondsSinceEpoch);
    }

    final ok = await writeLocalClipboard(text);
    notifyListeners();
    return ok;
  }

  Future<void> selectAndSyncHistoryItem(ClipboardHistoryEntry entry) async {
    ensureInitialized();
    final text = entry.text;
    if (text.isEmpty) return;
    final now = DateTime.now();
    _lastRemoteText = text;
    _lastRemoteAt = now;
    _lastEmittedText = text;
    _lastSyncedText = text;
    _lastDirection = 'phone_to_pc';
    _lastSyncedAt = now;
    recordLocalHistory(text, source: entry.source, ts: now.millisecondsSinceEpoch);
    await writeLocalClipboard(text);
    if (_enabled && (isConnectedCheck?.call() ?? false)) {
      onSendClipboardToPc?.call(text);
    }
    notifyListeners();
  }

  Future<String?> checkAndSyncLocalToPc({bool force = false}) async {
    ensureInitialized();
    if (!_enabled) return null;
    if (!(isConnectedCheck?.call() ?? false)) return null;

    String? text;
    if (debugClipboardReader != null) {
      text = await debugClipboardReader!();
    } else {
      try {
        text = await _methodChannel.invokeMethod<String>('checkNow', {'force': force});
      } on MissingPluginException {
        text = await readLocalClipboard();
      } catch (_) {
        text = await readLocalClipboard();
      }
    }

    if (force && (text == null || text.isEmpty)) {
      text = await readLocalClipboard();
    }
    if (text == null || text.isEmpty) return null;

    _processLocalCopiedText(text, force: force);
    return text;
  }

  Future<void> pushTextToPc(String text) async {
    ensureInitialized();
    if (text.isEmpty) return;
    _processLocalCopiedText(text, force: true);
  }

  void clearHistory() {
    _history.clear();
    _lastSyncedText = '';
    _lastDirection = '';
    notifyListeners();
  }

  void setEnabled(bool value) {
    ensureInitialized();
    if (_enabled == value) return;
    _enabled = value;
    try {
      unawaited(_methodChannel.invokeMethod('setEnabled', {'enabled': value}).catchError((_) => null));
    } catch (_) {}
    notifyListeners();
  }

  void onConnected() {
    ensureInitialized();
    if (_enabled) {
      unawaited(checkAndSyncLocalToPc(force: false));
    }
  }

  void onAppResumed() {
    ensureInitialized();
    if (_enabled && (isConnectedCheck?.call() ?? false)) {
      unawaited(checkAndSyncLocalToPc(force: false));
    }
  }

  @visibleForTesting
  void debugResetState() {
    _enabled = true;
    _history.clear();
    _lastSyncedText = '';
    _lastDirection = '';
    _lastSyncedAt = null;
    _lastEmittedText = '';
    _lastRemoteText = '';
    _lastRemoteAt = DateTime.fromMillisecondsSinceEpoch(0);
    notifyListeners();
  }

  void disposeService() {
    _eventSub?.cancel();
    _eventSub = null;
    _initialized = false;
  }
}
