import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/connection_service.dart';
import '../widgets/neumorphic.dart';

enum KeyboardCategory { none, shortcuts, navigation, functionKeys }

class TrackpadScreen extends StatefulWidget {
  const TrackpadScreen({super.key});

  @override
  State<TrackpadScreen> createState() => _TrackpadScreenState();
}

class _TrackpadScreenState extends State<TrackpadScreen> {
  final ConnectionService _conn = ConnectionService();

  final Map<int, Offset> _activePointers = {};
  int _tapStartTime = 0;
  bool _hasMoved = false;

  double? _initialPinchDistance;
  double _lastPinchDistance = 0.0;
  int _lastZoomTime = 0;

  bool _showKeyboard = false;
  KeyboardCategory _activeCategory = KeyboardCategory.none;

  bool _ctrlActive = false;
  bool _altActive = false;
  bool _shiftActive = false;
  bool _winActive = false;

  final TextEditingController _textCtrl = TextEditingController();

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent e) {
    _activePointers[e.pointer] = e.localPosition;
    if (_activePointers.length == 1) {
      _tapStartTime = DateTime.now().millisecondsSinceEpoch;
      _hasMoved = false;
      _initialPinchDistance = null;
    } else if (_activePointers.length == 2) {
      final pts = _activePointers.values.toList();
      _initialPinchDistance = (pts[0] - pts[1]).distance;
      _lastPinchDistance = _initialPinchDistance!;
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_activePointers.containsKey(e.pointer)) {
      _activePointers[e.pointer] = e.localPosition;
    }

    if (_activePointers.length == 1) {
      final dx = e.delta.dx;
      final dy = e.delta.dy;
      if (dx.abs() > 0.4 || dy.abs() > 0.4) {
        _hasMoved = true;
        _conn.sendMouseMove(dx, dy);
      }
    } else if (_activePointers.length == 2) {
      final pts = _activePointers.values.toList();
      final currentDist = (pts[0] - pts[1]).distance;
      final now = DateTime.now().millisecondsSinceEpoch;

      if (_initialPinchDistance != null) {
        final distDiff = currentDist - _lastPinchDistance;
        final totalDistDiff = (currentDist - _initialPinchDistance!).abs();

        if (totalDistDiff > 16) {
          if (distDiff.abs() > 14 && (now - _lastZoomTime > 50)) {
            _hasMoved = true;
            _lastZoomTime = now;
            if (distDiff > 0) {
              HapticFeedback.selectionClick();
              _conn.sendZoom('in');
            } else {
              HapticFeedback.selectionClick();
              _conn.sendZoom('out');
            }
            _lastPinchDistance = currentDist;
            return;
          }
        }
      }

      final dy = e.delta.dy;
      if (dy.abs() > 0.8) {
        _hasMoved = true;
        _conn.sendMouseScroll((-dy * 16).toInt());
      }
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    final pointerCount = _activePointers.length;
    _activePointers.remove(e.pointer);
    _initialPinchDistance = null;

    final duration = DateTime.now().millisecondsSinceEpoch - _tapStartTime;
    if (!_hasMoved && duration < 250) {
      if (pointerCount == 1) {
        HapticFeedback.selectionClick();
        _conn.sendMouseClick('left');
      } else if (pointerCount == 2) {
        HapticFeedback.lightImpact();
        _conn.sendMouseClick('right');
      }
    }
  }

  void _sendKey(String key) {
    HapticFeedback.lightImpact();
    final List<String> activeMods = [];
    if (_ctrlActive) activeMods.add('ctrl');
    if (_altActive) activeMods.add('alt');
    if (_shiftActive) activeMods.add('shift');
    if (_winActive) activeMods.add('win');

    if (activeMods.isNotEmpty) {
      activeMods.add(key);
      _conn.sendCombo(activeMods);
      setState(() {
        _ctrlActive = false;
        _altActive = false;
        _shiftActive = false;
        _winActive = false;
      });
    } else {
      _conn.sendKey(key, action: 'press');
    }
  }

  void _sendCombo(List<String> keys) {
    HapticFeedback.mediumImpact();
    _conn.sendCombo(keys);
  }

  void _onTextSubmitted(String val) {
    if (val.isNotEmpty) {
      _conn.sendText(val);
      _textCtrl.clear();
    }
  }

  void _toggleCategory(KeyboardCategory cat) {
    HapticFeedback.selectionClick();
    setState(() {
      _activeCategory = (_activeCategory == cat) ? KeyboardCategory.none : cat;
    });
  }

  Widget _buildSegmentOption({
    required String label,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return NeuButton(
      borderRadius: 12,
      highlighted: isActive,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: isActive ? Colors.white : NeuColors.textSecondary,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: isActive ? Colors.white : NeuColors.textSecondary,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModifierBtn(String label, bool isActive, VoidCallback onToggle) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: NeuButton(
          height: 36,
          borderRadius: 10,
          highlighted: isActive,
          onTap: onToggle,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: isActive ? Colors.white : NeuColors.textSecondary,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCoreKey(String label, String keyName, {double flex = 1, bool isAction = false}) {
    return Expanded(
      flex: (flex * 10).toInt(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: NeuButton(
          height: 36,
          borderRadius: 10,
          highlighted: isAction,
          onTap: () => _sendKey(keyName),
          child: Center(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryPill({
    required String label,
    required IconData icon,
    required KeyboardCategory category,
  }) {
    final bool isSelected = _activeCategory == category;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: NeuButton(
          borderRadius: 10,
          highlighted: isSelected,
          padding: const EdgeInsets.symmetric(vertical: 7),
          onTap: () => _toggleCategory(category),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 13, color: isSelected ? Colors.white : NeuColors.textSecondary),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: isSelected ? Colors.white : NeuColors.textSecondary,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComboBadge(String label, List<String> combo) {
    return Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child: NeuButton(
        borderRadius: 9,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        onTap: () => _sendCombo(combo),
        child: Text(
          label,
          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _buildNavKey(String label, String keyName, IconData icon) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: NeuButton(
          height: 36,
          borderRadius: 10,
          onTap: () => _sendKey(keyName),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 14),
              const SizedBox(width: 4),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Top Header Bar (Mode Switcher & Zoom Pill)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              NeuWell(
                borderRadius: 16,
                padding: const EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildSegmentOption(
                      label: 'Touchpad',
                      icon: Icons.touch_app_rounded,
                      isActive: !_showKeyboard,
                      onTap: () => setState(() => _showKeyboard = false),
                    ),
                    const SizedBox(width: 4),
                    _buildSegmentOption(
                      label: 'Keyboard',
                      icon: Icons.keyboard_rounded,
                      isActive: _showKeyboard,
                      onTap: () => setState(() => _showKeyboard = true),
                    ),
                  ],
                ),
              ),
              NeuWell(
                borderRadius: 16,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NeuButton(
                      borderRadius: 10,
                      padding: const EdgeInsets.all(6),
                      onTap: () => _conn.sendZoom('out'),
                      child: const Icon(Icons.zoom_out_rounded, color: Colors.white, size: 15),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'Zoom',
                        style: TextStyle(color: NeuColors.textSecondary, fontSize: 10, fontWeight: FontWeight.w600),
                      ),
                    ),
                    NeuButton(
                      borderRadius: 10,
                      padding: const EdgeInsets.all(6),
                      onTap: () => _conn.sendZoom('in'),
                      child: const Icon(Icons.zoom_in_rounded, color: Colors.white, size: 15),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Animated Collapsible Keyboard Drawer
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: _showKeyboard
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
                  child: NeuCard(
                    borderRadius: 20,
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        NeuWell(
                          borderRadius: 12,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                          child: Row(
                            children: [
                              const Icon(Icons.edit_note_rounded, color: NeuColors.textSecondary, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _textCtrl,
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: const InputDecoration(
                                    hintText: 'Type text to stream directly to PC...',
                                    hintStyle: TextStyle(color: NeuColors.textMuted, fontSize: 11),
                                    border: InputBorder.none,
                                    isDense: true,
                                  ),
                                  onSubmitted: _onTextSubmitted,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 17),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () => _onTextSubmitted(_textCtrl.text),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            _buildModifierBtn('CTRL', _ctrlActive, () => setState(() => _ctrlActive = !_ctrlActive)),
                            _buildModifierBtn('ALT', _altActive, () => setState(() => _altActive = !_altActive)),
                            _buildModifierBtn('SHIFT', _shiftActive, () => setState(() => _shiftActive = !_shiftActive)),
                            _buildModifierBtn('WIN', _winActive, () => setState(() => _winActive = !_winActive)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            _buildCoreKey('ESC', 'escape', isAction: true),
                            _buildCoreKey('TAB', 'tab'),
                            _buildCoreKey('SPACE', 'space', flex: 1.8),
                            _buildCoreKey('BKSP', 'backspace', flex: 1.2, isAction: true),
                            _buildCoreKey('ENTER', 'enter', flex: 1.3, isAction: true),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            _buildCategoryPill(label: 'Shortcuts', icon: Icons.bolt_rounded, category: KeyboardCategory.shortcuts),
                            _buildCategoryPill(label: 'Arrows', icon: Icons.navigation_outlined, category: KeyboardCategory.navigation),
                            _buildCategoryPill(label: 'Function', icon: Icons.grid_view_rounded, category: KeyboardCategory.functionKeys),
                          ],
                        ),
                        if (_activeCategory != KeyboardCategory.none) ...[
                          const SizedBox(height: 8),
                          NeuWell(
                            borderRadius: 12,
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              children: [
                                if (_activeCategory == KeyboardCategory.shortcuts)
                                  Wrap(
                                    children: [
                                      _buildComboBadge('ALT + TAB', ['alt', 'tab']),
                                      _buildComboBadge('WIN + TAB', ['win', 'tab']),
                                      _buildComboBadge('WIN + D', ['win', 'd']),
                                      _buildComboBadge('CTRL + C', ['ctrl', 'c']),
                                      _buildComboBadge('CTRL + V', ['ctrl', 'v']),
                                      _buildComboBadge('CTRL + Z', ['ctrl', 'z']),
                                      _buildComboBadge('CTRL + Y', ['ctrl', 'y']),
                                      _buildComboBadge('CTRL + A', ['ctrl', 'a']),
                                      _buildComboBadge('CTRL + W', ['ctrl', 'w']),
                                      _buildComboBadge('TASK MGR', ['ctrl', 'shift', 'esc']),
                                      _buildComboBadge('ALT + F4', ['alt', 'f4']),
                                    ],
                                  ),
                                if (_activeCategory == KeyboardCategory.navigation)
                                  Column(
                                    children: [
                                      Row(
                                        children: [
                                          _buildNavKey('HOME', 'home', Icons.first_page_rounded),
                                          _buildNavKey('UP', 'up', Icons.arrow_upward_rounded),
                                          _buildNavKey('END', 'end', Icons.last_page_rounded),
                                          _buildNavKey('PG UP', 'pageup', Icons.vertical_align_top_rounded),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        children: [
                                          _buildNavKey('LEFT', 'left', Icons.arrow_back_rounded),
                                          _buildNavKey('DOWN', 'down', Icons.arrow_downward_rounded),
                                          _buildNavKey('RIGHT', 'right', Icons.arrow_forward_rounded),
                                          _buildNavKey('PG DN', 'pagedown', Icons.vertical_align_bottom_rounded),
                                        ],
                                      ),
                                    ],
                                  ),
                                if (_activeCategory == KeyboardCategory.functionKeys)
                                  Column(
                                    children: [
                                      Row(
                                        children: [
                                          _buildCoreKey('F1', 'f1'),
                                          _buildCoreKey('F2', 'f2'),
                                          _buildCoreKey('F3', 'f3'),
                                          _buildCoreKey('F4', 'f4'),
                                          _buildCoreKey('F5', 'f5'),
                                          _buildCoreKey('F6', 'f6'),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        children: [
                                          _buildCoreKey('F7', 'f7'),
                                          _buildCoreKey('F8', 'f8'),
                                          _buildCoreKey('F9', 'f9'),
                                          _buildCoreKey('F10', 'f10'),
                                          _buildCoreKey('F11', 'f11'),
                                          _buildCoreKey('F12', 'f12'),
                                        ],
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),

        // Unibody Precision Trackpad Deck
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
            child: NeuCard(
              borderRadius: 24,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(23),
                child: Column(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: Listener(
                              behavior: HitTestBehavior.opaque,
                              onPointerDown: _onPointerDown,
                              onPointerMove: _onPointerMove,
                              onPointerUp: _onPointerUp,
                              onPointerCancel: (e) => _activePointers.remove(e.pointer),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    NeuWell(
                                      borderRadius: 28,
                                      padding: const EdgeInsets.all(14),
                                      child: const Icon(
                                        Icons.touch_app_outlined,
                                        color: NeuColors.textSecondary,
                                        size: 26,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    const Text(
                                      'Precision Touchpad',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      '1-Tap Left • 2-Tap Right • Pinch Zoom',
                                      style: TextStyle(
                                        color: NeuColors.textMuted,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // Vertical Scroll Strip
                          Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerMove: (e) {
                              final dy = e.delta.dy;
                              if (dy.abs() > 0.4) {
                                _conn.sendMouseScroll((-dy * 18).toInt());
                              }
                            },
                            child: Container(
                              width: 42,
                              decoration: BoxDecoration(
                                color: const Color(0xFF09090C),
                                border: Border(
                                  left: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                                ),
                              ),
                              child: const Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.swap_vert_rounded, color: NeuColors.textSecondary, size: 18),
                                  SizedBox(height: 4),
                                  Text(
                                    'Scroll',
                                    style: TextStyle(color: NeuColors.textMuted, fontSize: 9, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Bottom Physical Click Bar
                    Container(
                      height: 54,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0C0C10),
                        border: Border(
                          top: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: 10,
                            child: _UnibodyClickBtn(
                              label: 'Left Click',
                              onDown: () {
                                HapticFeedback.lightImpact();
                                _conn.sendMouseClick('left', action: 'down');
                              },
                              onUp: () => _conn.sendMouseClick('left', action: 'up'),
                            ),
                          ),
                          InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _conn.sendMouseClick('middle');
                            },
                            child: Container(
                              width: 46,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: const Color(0xFF121217),
                                border: Border.symmetric(
                                  vertical: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                                ),
                              ),
                              child: const Icon(Icons.adjust_rounded, color: NeuColors.textSecondary, size: 16),
                            ),
                          ),
                          Expanded(
                            flex: 10,
                            child: _UnibodyClickBtn(
                              label: 'Right Click',
                              onDown: () {
                                HapticFeedback.lightImpact();
                                _conn.sendMouseClick('right', action: 'down');
                              },
                              onUp: () => _conn.sendMouseClick('right', action: 'up'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _UnibodyClickBtn extends StatefulWidget {
  final String label;
  final VoidCallback onDown;
  final VoidCallback onUp;

  const _UnibodyClickBtn({
    required this.label,
    required this.onDown,
    required this.onUp,
  });

  @override
  State<_UnibodyClickBtn> createState() => _UnibodyClickBtnState();
}

class _UnibodyClickBtnState extends State<_UnibodyClickBtn> {
  bool _isDown = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        setState(() => _isDown = true);
        widget.onDown();
      },
      onPointerUp: (_) {
        setState(() => _isDown = false);
        widget.onUp();
      },
      onPointerCancel: (_) {
        setState(() => _isDown = false);
        widget.onUp();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        color: _isDown ? Colors.white : Colors.transparent,
        alignment: Alignment.center,
        child: Text(
          widget.label,
          style: TextStyle(
            color: _isDown ? Colors.black : Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
