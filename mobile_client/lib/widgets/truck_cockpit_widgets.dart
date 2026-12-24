import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Home-aligned Monochrome Dark Black & White Neumorphic Cockpit Palette
class TruckColors {
  static const Color cockpitBg = Color(0xFF000000);
  static const Color headerBg = Color(0xFF07070A);
  static const Color statusBg = Color(0xFF050507);
  static const Color panelBg = Color(0xFF101015);
  static const Color tileBg = Color(0xFF141419);
  static const Color stepBg = Color(0xFF1A1A21);
  static const Color stepBgPressed = Color(0xFF25252E);
  static const Color divider = Color(0x14FFFFFF);
  static const Color border = Color(0x1CFFFFFF);
  static const Color accent = Color(0xFFFFFFFF);
  static const Color accentDark = Color(0xFFD4D4DC);
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color slate300 = Color(0xFFD4D4DC);
  static const Color slate400 = Color(0xFF94949E);
  static const Color slate500 = Color(0xFF5C5C66);
  static const Color slate600 = Color(0xFF3E3E46);
  static const Color slate700 = Color(0xFF2A2A32);
  static const Color amber300 = Color(0xFFE4E4E7);
  static const Color amber400 = Color(0xFFFFFFFF);
  static const Color amber500 = Color(0xFFD4D4DC);
  static const Color emerald400 = Color(0xFFFFFFFF);
  static const Color emerald500 = Color(0xFFE4E4E7);
  static const Color red400 = Color(0xFFD4D4DC);
  static const Color red500 = Color(0xFFEF4444);
  static const Color cyan400 = Color(0xFFFFFFFF);
  static const Color blue400 = Color(0xFFE4E4E7);
  static const Color lcdBg = Color(0xFF060608);
}

class WheelLockOption {
  final int degrees;
  final String tag;
  const WheelLockOption(this.degrees, this.tag);
}

const List<WheelLockOption> kWheelLockPresets = [
  WheelLockOption(360, 'Formula / Kart'),
  WheelLockOption(540, 'Sport / Drift'),
  WheelLockOption(720, 'Power Steering'),
  WheelLockOption(900, 'Modern Car'),
  WheelLockOption(1080, 'SUV / Rally'),
  WheelLockOption(1440, 'Old Mechanical'),
  WheelLockOption(1800, 'Heavy Truck'),
];

String formatWheelTurns(int totalDegrees) {
  final double turns = totalDegrees / 360.0;
  final String s = turns % 1 == 0
      ? turns.toStringAsFixed(0)
      : (turns * 2) % 1 == 0
          ? turns.toStringAsFixed(1)
          : turns.toStringAsFixed(2);
  return s;
}

String describeWheelProfile(int totalDegrees) {
  if (totalDegrees <= 400) return 'Formula / Quick Ratio';
  if (totalDegrees <= 630) return 'Sport / Drift Steering';
  if (totalDegrees <= 810) return 'Power Steering (1 Turn L/R)';
  if (totalDegrees <= 990) return 'Modern Standard Steering';
  if (totalDegrees <= 1260) return 'SUV / Commercial Steering';
  if (totalDegrees <= 1620) return 'Old Vehicle Mechanical Lock';
  return 'Heavy Truck / Multi-Turn';
}

/// Reusable customizable Wheel Rotation Lock selector (Revolutions & Degrees)
class WheelLockSelector extends StatelessWidget {
  final int wheelMaxAngle;
  final ValueChanged<int> onChanged;

  const WheelLockSelector({
    super.key,
    required this.wheelMaxAngle,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final int clamped = wheelMaxAngle.clamp(180, 2160);
    final String lockTurns = formatWheelTurns(clamped);
    final String perSideTurns = formatWheelTurns((clamped / 2).round());
    final String profile = describeWheelProfile(clamped);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'WHEEL ROTATION LOCK & TURNS',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: TruckColors.accent,
            letterSpacing: 0.7,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: TruckColors.lcdBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: TruckColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$lockTurns REVOLUTIONS ($clamped° LOCK-TO-LOCK)',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$perSideTurns turns Left / Right  ·  $profile',
                      style: const TextStyle(
                        color: TruckColors.slate400,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: () => onChanged(math.max(180, clamped - 90)),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: TruckColors.stepBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: TruckColors.border),
                  ),
                  child: const Icon(Icons.remove, color: Colors.white, size: 16),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () => onChanged(math.min(2160, clamped + 90)),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: TruckColors.stepBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: TruckColors.border),
                  ),
                  child: const Icon(Icons.add, color: Colors.white, size: 16),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: kWheelLockPresets.map((opt) {
            final bool sel = opt.degrees == clamped;
            final String turnsLabel = formatWheelTurns(opt.degrees);
            return ChoiceChip(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              label: Text(
                '${turnsLabel}T · ${opt.degrees}° (${opt.tag})',
                style: TextStyle(
                  color: sel ? Colors.black : TruckColors.slate300,
                  fontSize: 10.5,
                  fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
              selected: sel,
              selectedColor: Colors.white,
              backgroundColor: TruckColors.stepBg,
              side: BorderSide(color: sel ? Colors.white : TruckColors.border),
              onSelected: (_) => onChanged(opt.degrees),
            );
          }).toList(),
        ),
        const SizedBox(height: 4),
        Slider(
          value: clamped.toDouble(),
          min: 180,
          max: 2160,
          divisions: 22,
          activeColor: Colors.white,
          inactiveColor: TruckColors.slate700,
          onChanged: (v) => onChanged((v / 90).round() * 90),
        ),
      ],
    );
  }
}

enum ConsoleButtonShape { tile, round, circleIcon }

/// Backlit dark neumorphic cockpit switch with status LED bar, icon, optional Xbox pill badge & press scale.
class ConsoleSwitchButton extends StatefulWidget {
  final String label;
  final String? badge;
  final IconData icon;
  final Color accentColor;
  final Color? idleIconColor;
  final ConsoleButtonShape shape;
  final bool showLed;
  final bool isActive;
  final bool blinkOff;
  final VoidCallback? onTap;
  final void Function(bool down)? onHoldChanged;

  const ConsoleSwitchButton({
    super.key,
    required this.label,
    this.badge,
    required this.icon,
    this.accentColor = TruckColors.accent,
    this.idleIconColor,
    this.shape = ConsoleButtonShape.tile,
    this.showLed = true,
    this.isActive = false,
    this.blinkOff = false,
    this.onTap,
    this.onHoldChanged,
  });

  @override
  State<ConsoleSwitchButton> createState() => _ConsoleSwitchButtonState();
}

class _ConsoleSwitchButtonState extends State<ConsoleSwitchButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bool lit = widget.isActive && !widget.blinkOff;
    final bool useSolidWhite = lit && widget.accentColor == Colors.white;
    final Color fg = useSolidWhite
        ? Colors.black
        : (lit ? widget.accentColor : (widget.idleIconColor ?? TruckColors.slate400));
    final Color borderColor = lit
        ? widget.accentColor
        : (widget.shape == ConsoleButtonShape.round ? TruckColors.slate600 : TruckColors.border);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) {
        setState(() => _pressed = true);
        widget.onHoldChanged?.call(true);
      },
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onHoldChanged?.call(false);
        widget.onTap?.call();
      },
      onTapCancel: () {
        setState(() => _pressed = false);
        widget.onHoldChanged?.call(false);
      },
      child: AnimatedScale(
        scale: _pressed ? 0.95 : 1.0,
        duration: const Duration(milliseconds: 70),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final double h = constraints.maxHeight.isFinite ? constraints.maxHeight : 56.0;
            final double w = constraints.maxWidth.isFinite ? constraints.maxWidth : 56.0;
            final double minDim = math.min(w, h);
            final bool isCircle = widget.shape != ConsoleButtonShape.tile;
            final double iconSize = widget.shape == ConsoleButtonShape.circleIcon
                ? minDim * 0.44
                : (widget.shape == ConsoleButtonShape.round ? minDim * 0.29 : math.min(19.0, h * 0.32));

            return Container(
              width: widget.shape == ConsoleButtonShape.round ? minDim : null,
              height: widget.shape == ConsoleButtonShape.round ? minDim : null,
              decoration: BoxDecoration(
                shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: isCircle ? null : BorderRadius.circular(14),
                gradient: useSolidWhite
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFFFFFFF), Color(0xFFDCDCE2)],
                      )
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: _pressed
                            ? const [Color(0xFF0A0A0D), Color(0xFF15151B)]
                            : (lit
                                ? [
                                    Color.lerp(const Color(0xFF1B1B22), widget.accentColor, 0.20)!,
                                    Color.lerp(const Color(0xFF0D0D12), widget.accentColor, 0.12)!,
                                  ]
                                : const [Color(0xFF191920), Color(0xFF0B0B0F)]),
                      ),
                border: Border.all(
                  color: borderColor,
                  width: widget.shape == ConsoleButtonShape.round ? 1.8 : 1.1,
                ),
                boxShadow: lit
                    ? [
                        BoxShadow(
                          color: widget.accentColor.withValues(alpha: 0.26),
                          blurRadius: 12,
                          spreadRadius: 0.5,
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.75),
                          offset: const Offset(2, 4),
                          blurRadius: 8,
                        ),
                      ],
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (widget.badge != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: useSolidWhite ? Colors.black.withValues(alpha: 0.14) : TruckColors.lcdBg,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: useSolidWhite ? Colors.black.withValues(alpha: 0.35) : TruckColors.border,
                          ),
                        ),
                        child: Text(
                          widget.badge!,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 8.5,
                            fontWeight: FontWeight.w900,
                            color: useSolidWhite ? Colors.black : Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                    ] else if (widget.showLed) ...[
                      Container(
                        width: 16,
                        height: 3.5,
                        decoration: BoxDecoration(
                          color: useSolidWhite
                              ? Colors.black
                              : (lit ? widget.accentColor : TruckColors.slate700),
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: lit && !useSolidWhite
                              ? [BoxShadow(color: widget.accentColor.withValues(alpha: 0.65), blurRadius: 6)]
                              : null,
                        ),
                      ),
                      const SizedBox(height: 3),
                    ],
                    Icon(widget.icon, color: fg, size: iconSize),
                    if (widget.label.isNotEmpty) ...[
                      const SizedBox(height: 2.5),
                      Text(
                        widget.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 8.8,
                          height: 1.08,
                          fontWeight: FontWeight.w800,
                          color: useSolidWhite
                              ? Colors.black
                              : (lit
                                  ? widget.accentColor
                                  : (widget.shape == ConsoleButtonShape.round
                                      ? TruckColors.slate300
                                      : TruckColors.slate400)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Tactile 3-spoke truck steering wheel matching PhoneDeck SteeringWheelView.kt
class TruckSteeringWheel extends StatefulWidget {
  final double maxDegrees;
  final double springStrength; // 0..1
  final double deadzone; // 0..0.15
  final double nonLinearity; // 1.0..2.5
  final String displayText;
  final String hubSubtitle;
  final bool tiltMode;
  final bool snapOutputOnRelease;
  final ValueNotifier<double>? externalAngleNotifier;
  final void Function(double angleDeg, double normalizedOutput)? onAngleChanged;
  final VoidCallback? onGrab;
  final VoidCallback? onWheelLockHit;
  final void Function(bool pressed)? onHornChanged;

  const TruckSteeringWheel({
    super.key,
    this.maxDegrees = 900.0,
    this.springStrength = 0.75,
    this.deadzone = 0.02,
    this.nonLinearity = 1.2,
    this.displayText = 'N',
    this.hubSubtitle = 'HORN',
    this.tiltMode = false,
    this.snapOutputOnRelease = true,
    this.externalAngleNotifier,
    this.onAngleChanged,
    this.onGrab,
    this.onWheelLockHit,
    this.onHornChanged,
  });

  @override
  State<TruckSteeringWheel> createState() => TruckSteeringWheelState();
}

class TruckSteeringWheelState extends State<TruckSteeringWheel> with SingleTickerProviderStateMixin {
  double _currentAngle = 0.0;
  double _normalizedOutput = 0.0;
  bool _atLock = false;
  bool _hornPressed = false;
  bool _isSpringReturning = false;
  int? _steerPointer;
  int? _hornPointer;
  double _prevTouchAngle = 0.0;
  Duration? _lastSpringElapsed;
  late final Ticker _springTicker;

  double get currentAngle => _currentAngle;
  double get normalizedOutput => _normalizedOutput;

  @override
  void initState() {
    super.initState();
    _springTicker = createTicker(_onSpringTick);
    widget.externalAngleNotifier?.addListener(_onExternalAngle);
  }

  @override
  void didUpdateWidget(covariant TruckSteeringWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.externalAngleNotifier != widget.externalAngleNotifier) {
      oldWidget.externalAngleNotifier?.removeListener(_onExternalAngle);
      widget.externalAngleNotifier?.addListener(_onExternalAngle);
    }
    if (widget.maxDegrees != oldWidget.maxDegrees) {
      final limit = math.max(1.0, widget.maxDegrees / 2.0);
      _currentAngle = _currentAngle.clamp(-limit, limit);
      // Defer parent notification past build/update to avoid setState() during build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _publish();
      });
    }
    if (widget.tiltMode && !oldWidget.tiltMode) {
      _steerPointer = null;
      _isSpringReturning = false;
      _lastSpringElapsed = null;
      _springTicker.stop();
    }
  }

  @override
  void dispose() {
    widget.externalAngleNotifier?.removeListener(_onExternalAngle);
    _springTicker.dispose();
    super.dispose();
  }

  void _onExternalAngle() {
    if (!widget.tiltMode || widget.externalAngleNotifier == null) return;
    setTiltAngle(widget.externalAngleNotifier!.value);
  }

  void setTiltAngle(double degrees) {
    final limit = widget.maxDegrees / 2.0;
    final newAngle = degrees.clamp(-limit, limit);
    final hitLock = newAngle.abs() >= limit - 0.1;
    if (hitLock && !_atLock) widget.onWheelLockHit?.call();
    _atLock = hitLock;
    if ((newAngle - _currentAngle).abs() < 0.05) return;
    setState(() => _currentAngle = newAngle);
    _publish();
  }

  void resetToCenter() {
    _steerPointer = null;
    _isSpringReturning = false;
    _lastSpringElapsed = null;
    _springTicker.stop();
    setState(() {
      _currentAngle = 0.0;
      _atLock = false;
    });
    _publish();
  }

  void _startSpringReturn() {
    if (widget.springStrength <= 0.0 || widget.tiltMode) {
      return;
    }
    _isSpringReturning = true;
    _lastSpringElapsed = null;
    if (widget.snapOutputOnRelease) {
      // Straighten in-game wheels immediately on release while UI wheel animates to 0 deg.
      _normalizedOutput = 0.0;
      widget.onAngleChanged?.call(_currentAngle, 0.0);
    }
    if (_currentAngle.abs() <= 0.1) {
      setState(() => _currentAngle = 0.0);
      _isSpringReturning = false;
      _publish();
      return;
    }
    if (!_springTicker.isActive) {
      _springTicker.start();
    }
  }

  void _onSpringTick(Duration elapsed) {
    if (_steerPointer != null || widget.tiltMode || widget.springStrength <= 0.0) {
      _isSpringReturning = false;
      _lastSpringElapsed = null;
      _springTicker.stop();
      return;
    }
    final double dtSec = _lastSpringElapsed == null
        ? 0.016
        : ((elapsed - _lastSpringElapsed!).inMicroseconds / 1000000.0).clamp(0.004, 0.05);
    _lastSpringElapsed = elapsed;

    final double halfLock = math.max(90.0, widget.maxDegrees / 2.0);
    final double strength = widget.springStrength.clamp(0.05, 1.0);
    final double linearStep = (halfLock * (2.6 * strength + 0.8)) * dtSec;
    final double nextExp = _currentAngle * math.exp(-(10.0 * strength + 2.5) * dtSec);
    final double nextLin = _currentAngle.abs() <= linearStep
        ? 0.0
        : (_currentAngle - _currentAngle.sign * linearStep);
    final double candidate = nextExp.abs() < nextLin.abs() ? nextExp : nextLin;

    if (candidate.abs() > 0.5) {
      setState(() => _currentAngle = candidate);
      _publish();
    } else {
      _isSpringReturning = false;
      _lastSpringElapsed = null;
      _springTicker.stop();
      setState(() {
        _currentAngle = 0.0;
        _atLock = false;
      });
      _publish();
    }
  }

  void _publish() {
    if (_isSpringReturning && widget.snapOutputOnRelease && _steerPointer == null) {
      _normalizedOutput = 0.0;
      widget.onAngleChanged?.call(_currentAngle, 0.0);
      return;
    }
    final limit = widget.maxDegrees / 2.0;
    final raw = limit > 0 ? _currentAngle / limit : 0.0;
    final mag = raw.abs();
    final shaped = mag <= widget.deadzone
        ? 0.0
        : math.pow(((mag - widget.deadzone) / (1.0 - widget.deadzone)).clamp(0.0, 1.0), widget.nonLinearity).toDouble();
    _normalizedOutput = raw.sign * shaped.clamp(0.0, 1.0);
    widget.onAngleChanged?.call(_currentAngle, _normalizedOutput);
  }

  double _touchAngleDeg(Offset local, Size size) {
    final cx = size.width / 2.0;
    final cy = size.height / 2.0;
    return math.atan2(local.dy - cy, local.dx - cx) * 180.0 / math.pi;
  }

  void _setHorn(bool pressed) {
    if (_hornPressed != pressed) {
      setState(() => _hornPressed = pressed);
      widget.onHornChanged?.call(pressed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double side = math.min(constraints.maxWidth, constraints.maxHeight);
        final Size size = Size(side, side);
        final double radius = side / 2.0 - 2.0;
        final double hubRadius = radius * 0.30;

        return Center(
          child: SizedBox(
            width: side,
            height: side,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                final dist = (e.localPosition - Offset(side / 2.0, side / 2.0)).distance;
                if (dist <= hubRadius && _hornPointer == null) {
                  _hornPointer = e.pointer;
                  _setHorn(true);
                } else if (!widget.tiltMode && _steerPointer == null) {
                  _isSpringReturning = false;
                  _lastSpringElapsed = null;
                  _springTicker.stop();
                  _steerPointer = e.pointer;
                  _prevTouchAngle = _touchAngleDeg(e.localPosition, size);
                  widget.onGrab?.call();
                }
              },
              onPointerMove: (e) {
                if (e.pointer == _steerPointer) {
                  final angle = _touchAngleDeg(e.localPosition, size);
                  double delta = angle - _prevTouchAngle;
                  if (delta > 180.0) delta -= 360.0;
                  if (delta < -180.0) delta += 360.0;
                  _prevTouchAngle = angle;

                  final limit = widget.maxDegrees / 2.0;
                  final newAngle = (_currentAngle + delta).clamp(-limit, limit);
                  final hitLock = newAngle.abs() >= limit - 0.1;
                  if (hitLock && !_atLock) widget.onWheelLockHit?.call();
                  _atLock = hitLock;
                  if (newAngle != _currentAngle) {
                    setState(() => _currentAngle = newAngle);
                    _publish();
                  }
                }
              },
              onPointerUp: (e) {
                if (e.pointer == _hornPointer) {
                  _hornPointer = null;
                  _setHorn(false);
                }
                if (e.pointer == _steerPointer) {
                  _steerPointer = null;
                  _startSpringReturn();
                }
              },
              onPointerCancel: (e) {
                if (e.pointer == _hornPointer) {
                  _hornPointer = null;
                  _setHorn(false);
                }
                if (e.pointer == _steerPointer) {
                  _steerPointer = null;
                  _startSpringReturn();
                }
              },
              child: CustomPaint(
                size: size,
                painter: _TruckWheelPainter(
                  currentAngle: _currentAngle,
                  maxDegrees: widget.maxDegrees,
                  displayText: widget.displayText,
                  hubSubtitle: widget.hubSubtitle,
                  hornPressed: _hornPressed,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TruckWheelPainter extends CustomPainter {
  final double currentAngle;
  final double maxDegrees;
  final String displayText;
  final String hubSubtitle;
  final bool hornPressed;

  const _TruckWheelPainter({
    required this.currentAngle,
    required this.maxDegrees,
    required this.displayText,
    required this.hubSubtitle,
    required this.hornPressed,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double cx = size.width / 2.0;
    final double cy = size.height / 2.0;
    final Offset center = Offset(cx, cy);
    final double radius = math.min(size.width, size.height) / 2.0 - 2.0;
    if (radius <= 10.0) return;

    final double rimWidth = radius * 0.15;
    final double rimRadius = radius * 0.80;
    final double hubRadius = radius * 0.30;

    // 1. Static drop shadow
    final shadowPaint = Paint()
      ..shader = ui.Gradient.radial(
        Offset(cx, cy + radius * 0.04),
        radius,
        [const Color(0x78000000), const Color(0x78000000), Colors.transparent],
        const [0.0, 0.82, 1.0],
      );
    canvas.drawCircle(center, rimRadius + rimWidth * 0.75, shadowPaint);

    // 2. Outer steering lock arc
    final double arcRadius = radius * 0.955;
    final Rect arcRect = Rect.fromCircle(center: center, radius: arcRadius);
    const double spanRad = 130.0 * math.pi / 180.0;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = radius * 0.035
      ..color = const Color(0xFF1A2130);
    canvas.drawArc(arcRect, -math.pi / 2 - spanRad, spanRad * 2, false, trackPaint);

    final double limit = math.max(1.0, maxDegrees / 2.0);
    final double fraction = (currentAngle / limit).clamp(-1.0, 1.0);
    if (fraction.abs() > 0.003) {
      final Color arcColor = fraction.abs() > 0.9
          ? TruckColors.red500
          : (fraction.abs() > 0.6 ? TruckColors.slate300 : Colors.white);
      final arcPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = radius * 0.035
        ..color = arcColor;
      canvas.drawArc(arcRect, -math.pi / 2, spanRad * fraction, false, arcPaint);
    }

    // Center and lock ticks
    final tickPaint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.5, radius * 0.012)
      ..color = TruckColors.slate700;
    for (final deg in const [-90.0, -220.0, 40.0]) {
      final rad = deg * math.pi / 180.0;
      final r1 = radius * 0.915;
      final r2 = radius * 0.995;
      canvas.drawLine(
        Offset(cx + r1 * math.cos(rad), cy + r1 * math.sin(rad)),
        Offset(cx + r2 * math.cos(rad), cy + r2 * math.sin(rad)),
        tickPaint,
      );
    }

    // 3. Rotating wheel assembly
    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(currentAngle * math.pi / 180.0);
    canvas.translate(-cx, -cy);

    // Brushed dark carbon spokes (matching monochrome dark neumorphic UI)
    final double reach = rimRadius - rimWidth * 0.2;
    final spokePaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(0, cy - radius * 0.14),
        Offset(0, cy + radius * 0.16),
        const [Color(0xFF34343C), Color(0xFF1F1F25), Color(0xFF101015)],
        const [0.0, 0.5, 1.0],
      );
    final spokeEdgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, radius * 0.006)
      ..color = const Color(0x3CFFFFFF);
    final padPaint = Paint()..color = const Color(0xFF0D1117);
    final padBorderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, radius * 0.007)
      ..color = const Color(0xFF3B4556);

    for (final side in const [-1.0, 1.0]) {
      final path = Path()
        ..moveTo(cx + side * hubRadius * 0.7, cy - radius * 0.13)
        ..quadraticBezierTo(cx + side * radius * 0.45, cy - radius * 0.11, cx + side * reach, cy - radius * 0.09)
        ..lineTo(cx + side * reach, cy + radius * 0.08)
        ..quadraticBezierTo(cx + side * radius * 0.45, cy + radius * 0.13, cx + side * hubRadius * 0.7, cy + radius * 0.17)
        ..close();
      canvas.drawPath(path, spokePaint);
      canvas.drawPath(path, spokeEdgePaint);
      for (int i = 0; i <= 1; i++) {
        final px = cx + side * radius * (0.40 + i * 0.13);
        final padRRect = RRect.fromRectAndRadius(
          Rect.fromLTRB(px - radius * 0.045, cy - radius * 0.045, px + radius * 0.045, cy + radius * 0.035),
          Radius.circular(radius * 0.02),
        );
        canvas.drawRRect(padRRect, padPaint);
        canvas.drawRRect(padRRect, padBorderPaint);
      }
    }

    // Bottom split spoke
    for (final side in const [-1.0, 1.0]) {
      final path = Path()
        ..moveTo(cx + side * radius * 0.05, cy + hubRadius * 0.75)
        ..lineTo(cx + side * radius * 0.16, cy + hubRadius * 0.75)
        ..lineTo(cx + side * radius * 0.09, cy + reach)
        ..lineTo(cx + side * radius * 0.015, cy + reach)
        ..close();
      canvas.drawPath(path, spokePaint);
      canvas.drawPath(path, spokeEdgePaint);
    }

    // Leather rim
    final double innerFrac = (rimRadius - rimWidth / 2.0) / radius;
    final double outerFrac = (rimRadius + rimWidth / 2.0) / radius;
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = rimWidth
      ..shader = ui.Gradient.radial(
        center,
        radius,
        const [
          Color(0xFF07090C),
          Color(0xFF0B0E12),
          Color(0xFF2A3039),
          Color(0xFF1A1F26),
          Color(0xFF090B0E),
        ],
        [0.0, innerFrac, (innerFrac + outerFrac) / 2.0 - 0.015, outerFrac - 0.03, outerFrac],
      );
    canvas.drawCircle(center, rimRadius, rimPaint);

    // Thumb grips + perforated dots + white contrast stitching
    final Rect rimRect = Rect.fromCircle(center: center, radius: rimRadius);
    final gripPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = rimWidth * 0.86
      ..color = const Color(0x16FFFFFF);
    final perfPaint = Paint()..color = const Color(0xAA050609);
    final stitchPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, radius * 0.007)
      ..color = const Color(0x78FFFFFF);

    for (final centerDeg in const [180.0, 0.0]) {
      canvas.drawArc(rimRect, (centerDeg - 30.0) * math.pi / 180.0, 60.0 * math.pi / 180.0, false, gripPaint);
      final double dotR = math.max(0.8, radius * 0.0065);
      for (int ring = -1; ring <= 1; ring++) {
        final double r = rimRadius + ring * rimWidth * 0.24;
        const double step = 4.2;
        double a = centerDeg - 28.0 + (ring == 0 ? step / 2.0 : 0.0);
        while (a <= centerDeg + 28.0) {
          final rad = a * math.pi / 180.0;
          canvas.drawCircle(Offset(cx + r * math.cos(rad), cy + r * math.sin(rad)), dotR, perfPaint);
          a += step;
        }
      }
      // Dashed stitching along inner edge of thumb grips
      final double innerR = rimRadius - rimWidth * 0.42;
      for (double a = centerDeg - 30.0; a < centerDeg + 28.0; a += 4.5) {
        final Rect sRect = Rect.fromCircle(center: center, radius: innerR);
        canvas.drawArc(sRect, a * math.pi / 180.0, 2.3 * math.pi / 180.0, false, stitchPaint);
      }
    }

    // 12 o'clock crisp white alignment stripe
    final markerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = rimWidth * 1.02
      ..color = Colors.white;
    canvas.drawArc(rimRect, -94.0 * math.pi / 180.0, 8.0 * math.pi / 180.0, false, markerPaint);

    // Airbag hub + Gear LCD + Horn
    final double hw = hubRadius * 1.02;
    final double hh = hubRadius * 0.92;
    final RRect hubRRect = RRect.fromRectAndRadius(
      Rect.fromLTRB(cx - hw, cy - hh, cx + hw, cy + hh * 1.05),
      Radius.circular(hubRadius * 0.5),
    );
    if (hornPressed) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          hubRRect.outerRect.inflate(radius * 0.03),
          Radius.circular(hubRadius * 0.55),
        ),
        Paint()..color = const Color(0x46FFFFFF),
      );
    }
    canvas.drawRRect(
      hubRRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, cy - hubRadius),
          Offset(0, cy + hubRadius),
          const [Color(0xFF23232B), Color(0xFF141419), Color(0xFF0A0A0D)],
          const [0.0, 0.5, 1.0],
        ),
    );
    canvas.drawRRect(
      hubRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.012
        ..color = hornPressed ? Colors.white : TruckColors.slate700,
    );

    // Recessed GEAR LCD
    final double lcdW = hubRadius * 0.62;
    final Rect lcdRect = Rect.fromLTRB(cx - lcdW, cy - hh * 0.78, cx + lcdW, cy - hh * 0.08);
    final RRect lcdRRect = RRect.fromRectAndRadius(lcdRect, Radius.circular(radius * 0.025));
    canvas.drawRRect(lcdRRect, Paint()..color = const Color(0xFF05080C));
    canvas.drawRRect(
      lcdRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, radius * 0.006)
        ..color = const Color(0xFF1F2A3A),
    );

    final gearLabelTp = TextPainter(
      text: TextSpan(
        text: 'GEAR',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: math.max(6.0, radius * 0.042),
          fontWeight: FontWeight.w700,
          letterSpacing: 1.0,
          color: TruckColors.slate500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    gearLabelTp.paint(canvas, Offset(cx - gearLabelTp.width / 2.0, lcdRect.top + radius * 0.015));

    final gearTp = TextPainter(
      text: TextSpan(
        text: displayText,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: math.max(11.0, radius * 0.13),
          fontWeight: FontWeight.w700,
          color: TruckColors.amber400,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    gearTp.paint(canvas, Offset(cx - gearTp.width / 2.0, lcdRect.bottom - gearTp.height - radius * 0.012));

    // Horn glyph + label inside hub bottom
    final Color hornColor = hornPressed ? TruckColors.amber400 : TruckColors.slate400;
    final double iconTop = cy + hh * 0.08;
    final double icSz = hubRadius * 0.28;
    final speakerPath = Path()
      ..moveTo(cx - icSz * 0.42, iconTop + icSz * 0.34)
      ..lineTo(cx - icSz * 0.15, iconTop + icSz * 0.34)
      ..lineTo(cx + icSz * 0.15, iconTop + icSz * 0.10)
      ..lineTo(cx + icSz * 0.15, iconTop + icSz * 0.90)
      ..lineTo(cx - icSz * 0.15, iconTop + icSz * 0.66)
      ..lineTo(cx - icSz * 0.42, iconTop + icSz * 0.66)
      ..close();
    canvas.drawPath(speakerPath, Paint()..color = hornColor);
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx + icSz * 0.18, iconTop + icSz * 0.50), radius: icSz * 0.28),
      -0.75,
      1.5,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..color = hornColor,
    );

    final hornTp = TextPainter(
      text: TextSpan(
        text: hubSubtitle,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: math.max(7.0, radius * 0.055),
          fontWeight: FontWeight.w700,
          letterSpacing: 1.0,
          color: hornColor,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hornTp.paint(canvas, Offset(cx - hornTp.width / 2.0, iconTop + icSz + radius * 0.015));

    canvas.restore();

    // 4. Overhead specular sheen staying fixed while wheel rotates beneath it
    final sheenPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = rimWidth * 0.32
      ..strokeCap = StrokeCap.round
      ..shader = ui.Gradient.sweep(
        center,
        const [Colors.transparent, Color(0x2EFFFFFF), Colors.transparent, Colors.transparent],
        const [0.55, 0.66, 0.80, 1.0],
      );
    canvas.drawArc(rimRect, 200.0 * math.pi / 180.0, 140.0 * math.pi / 180.0, false, sheenPaint);
  }

  @override
  bool shouldRepaint(covariant _TruckWheelPainter oldDelegate) {
    return oldDelegate.currentAngle != currentAngle ||
        oldDelegate.maxDegrees != maxDegrees ||
        oldDelegate.displayText != displayText ||
        oldDelegate.hubSubtitle != hubSubtitle ||
        oldDelegate.hornPressed != hornPressed;
  }
}

/// Vertical ribbed Truck Pedal (Gas or Brake) matching PhoneDeck PedalView.kt
class TruckPedal extends StatefulWidget {
  final bool isGas;
  final VoidCallback? onPressed;
  final void Function(double percent)? onValueChanged;

  const TruckPedal({
    super.key,
    required this.isGas,
    this.onPressed,
    this.onValueChanged,
  });

  @override
  State<TruckPedal> createState() => _TruckPedalState();
}

class _TruckPedalState extends State<TruckPedal> {
  double _valuePercent = 0.0;
  int? _pointerId;

  void _updateFromY(double y, double height) {
    const double hingeHeight = 8.0;
    final double span = math.max(1.0, height - hingeHeight);
    final double clampedY = y.clamp(hingeHeight, height);
    _setValue(((height - clampedY) / span) * 100.0);
  }

  void _setValue(double v) {
    final double rounded = v.clamp(0.0, 100.0).roundToDouble();
    if (rounded == _valuePercent) return;
    setState(() => _valuePercent = rounded);
    widget.onValueChanged?.call(_valuePercent);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double w = constraints.maxWidth;
        final double h = constraints.maxHeight;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (_pointerId == null) {
              _pointerId = e.pointer;
              widget.onPressed?.call();
              _updateFromY(e.localPosition.dy, h);
            }
          },
          onPointerMove: (e) {
            if (e.pointer == _pointerId) {
              _updateFromY(e.localPosition.dy, h);
            }
          },
          onPointerUp: (e) {
            if (e.pointer == _pointerId) {
              _pointerId = null;
              _setValue(0.0);
            }
          },
          onPointerCancel: (e) {
            if (e.pointer == _pointerId) {
              _pointerId = null;
              _setValue(0.0);
            }
          },
          child: CustomPaint(
            size: Size(w, h),
            painter: _TruckPedalPainter(
              isGas: widget.isGas,
              valuePercent: _valuePercent,
            ),
          ),
        );
      },
    );
  }
}

class _TruckPedalPainter extends CustomPainter {
  final bool isGas;
  final double valuePercent;

  const _TruckPedalPainter({required this.isGas, required this.valuePercent});

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    if (w <= 10 || h <= 20) return;

    const double corner = 16.0;
    const double inset = 1.0;
    const double top = 8.0;

    // Hinge tab
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(w * 0.30, 0, w * 0.70, top + corner / 2.0),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0xFF1F1F26),
    );

    // Pedal face
    final RRect faceRRect = RRect.fromRectAndRadius(
      Rect.fromLTRB(inset, top, w - inset, h - inset),
      const Radius.circular(corner),
    );
    canvas.drawRRect(faceRRect, Paint()..color = const Color(0xFF0E0E13));

    // Active upward monochrome gradient fill
    const double pad = 5.0;
    final double fillHeight = (valuePercent / 100.0) * (h - top - pad * 2.0);
    if (fillHeight > 0.0) {
      final Color strong = isGas ? const Color(0xD8FFFFFF) : const Color(0xCBD4D4DC);
      final Color soft = isGas ? const Color(0x45FFFFFF) : const Color(0x38A1A1AA);
      final RRect fillRRect = RRect.fromRectAndRadius(
        Rect.fromLTRB(inset + pad, h - inset - pad - fillHeight, w - inset - pad, h - inset - pad),
        const Radius.circular(corner * 0.7),
      );
      canvas.drawRRect(
        fillRRect,
        Paint()..shader = ui.Gradient.linear(Offset(0, h), const Offset(0, top), [strong, soft]),
      );
    }

    // 7 ribbed horizontal grooves
    const int ribCount = 7;
    final double spacing = (h - top) / (ribCount + 1);
    const double ribH = 3.0;
    final ribPaint = Paint()..color = const Color(0x781B1B22);
    final ribHiPaint = Paint()..color = const Color(0x16FFFFFF);
    final double xPad = math.min(12.0, w * 0.16);
    for (int i = 1; i <= ribCount; i++) {
      final double ry = top + i * spacing;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(xPad, ry - ribH / 2, w - xPad, ry + ribH / 2), const Radius.circular(ribH)),
        ribPaint,
      );
      canvas.drawRect(Rect.fromLTRB(xPad, ry - ribH / 2, w - xPad, ry - ribH / 2 + 1.0), ribHiPaint);
    }

    // Heel cap + indicator bar
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(w * 0.20, h - inset - 14.0, w * 0.80, h - inset),
        const Radius.circular(6),
      ),
      Paint()..color = const Color(0xFF17171E),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(w * 0.35, h - inset - 10.0, w * 0.65, h - inset - 8.0),
        const Radius.circular(1),
      ),
      Paint()..color = valuePercent > 0 ? Colors.white : TruckColors.slate500,
    );

    // Outer border (illuminates crisp white when pressed)
    canvas.drawRRect(
      faceRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = valuePercent > 0 ? Colors.white : const Color(0x1FFFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _TruckPedalPainter oldDelegate) {
    return oldDelegate.valuePercent != valuePercent || oldDelegate.isGas != isGas;
  }
}

/// Radar-style Look / Pan circle pad matching PhoneDeck LookPanView.kt
class LookPanPad extends StatefulWidget {
  final ValueNotifier<Offset>? externalLookNotifier;
  final void Function(double x, double y)? onLookChanged;
  final VoidCallback? onGrab;
  final VoidCallback? onTap;

  const LookPanPad({
    super.key,
    this.externalLookNotifier,
    this.onLookChanged,
    this.onGrab,
    this.onTap,
  });

  @override
  State<LookPanPad> createState() => _LookPanPadState();
}

class _LookPanPadState extends State<LookPanPad> {
  double _lookX = 0.0;
  double _lookY = 0.0;
  int? _pointerId;
  int _downMs = 0;
  Offset _downPos = Offset.zero;
  bool _dragged = false;

  @override
  void initState() {
    super.initState();
    widget.externalLookNotifier?.addListener(_onExternal);
  }

  @override
  void didUpdateWidget(covariant LookPanPad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.externalLookNotifier != widget.externalLookNotifier) {
      oldWidget.externalLookNotifier?.removeListener(_onExternal);
      widget.externalLookNotifier?.addListener(_onExternal);
    }
  }

  @override
  void dispose() {
    widget.externalLookNotifier?.removeListener(_onExternal);
    super.dispose();
  }

  void _onExternal() {
    if (_pointerId != null || widget.externalLookNotifier == null) return;
    final v = widget.externalLookNotifier!.value;
    setState(() {
      _lookX = v.dx.clamp(-1.0, 1.0);
      _lookY = v.dy.clamp(-1.0, 1.0);
    });
  }

  void _update(Offset local, double side) {
    final double cx = side / 2.0;
    final double cy = side / 2.0;
    final double r = math.max(1.0, side / 2.0 - 1.0);
    final double dx = local.dx - cx;
    final double dy = local.dy - cy;
    final double dist = math.min(_hypot(dx, dy), r);
    final double ang = math.atan2(dy, dx);
    final double nx = (math.cos(ang) * dist) / r;
    final double ny = (math.sin(ang) * dist) / r;
    setState(() {
      _lookX = nx;
      _lookY = ny;
    });
    widget.onLookChanged?.call(nx, ny);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double side = math.min(constraints.maxWidth, constraints.maxHeight);
        return Center(
          child: SizedBox(
            width: side,
            height: side,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (_pointerId == null) {
                  _pointerId = e.pointer;
                  _downMs = DateTime.now().millisecondsSinceEpoch;
                  _downPos = e.localPosition;
                  _dragged = false;
                  widget.onGrab?.call();
                  _update(e.localPosition, side);
                }
              },
              onPointerMove: (e) {
                if (e.pointer == _pointerId) {
                  if ((e.localPosition - _downPos).distance > 10.0) {
                    _dragged = true;
                  }
                  _update(e.localPosition, side);
                }
              },
              onPointerUp: (e) {
                if (e.pointer == _pointerId) {
                  _pointerId = null;
                  setState(() {
                    _lookX = 0.0;
                    _lookY = 0.0;
                  });
                  widget.onLookChanged?.call(0.0, 0.0);
                  final int dt = DateTime.now().millisecondsSinceEpoch - _downMs;
                  if (!_dragged && dt < 250) {
                    widget.onTap?.call();
                  }
                }
              },
              onPointerCancel: (e) {
                if (e.pointer == _pointerId) {
                  _pointerId = null;
                  setState(() {
                    _lookX = 0.0;
                    _lookY = 0.0;
                  });
                  widget.onLookChanged?.call(0.0, 0.0);
                }
              },
              child: CustomPaint(
                size: Size(side, side),
                painter: _LookPanPainter(
                  lookX: _lookX,
                  lookY: _lookY,
                  active: _pointerId != null,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LookPanPainter extends CustomPainter {
  final double lookX;
  final double lookY;
  final bool active;

  const _LookPanPainter({required this.lookX, required this.lookY, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    final double cx = size.width / 2.0;
    final double cy = size.height / 2.0;
    final double r = math.min(size.width, size.height) / 2.0 - 1.0;
    if (r <= 4.0) return;

    final Offset center = Offset(cx, cy);
    canvas.drawCircle(
      center,
      r,
      Paint()..shader = ui.Gradient.radial(center, r, const [Color(0xFF141419), Color(0xFF070709)]),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0x20FFFFFF),
    );

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = const Color(0x16FFFFFF);
    canvas.drawCircle(center, r * 0.84, linePaint);
    canvas.drawCircle(center, r * 0.62, linePaint);
    canvas.drawCircle(center, r * 0.40, linePaint);
    canvas.drawLine(Offset(cx - r, cy), Offset(cx + r, cy), linePaint);
    canvas.drawLine(Offset(cx, cy - r), Offset(cx, cy + r), linePaint);

    final double thumbR = r * 0.36;
    final double travel = r - thumbR;
    final Offset thumbCenter = Offset(cx + lookX * travel, cy + lookY * travel);
    if (active) {
      canvas.drawCircle(thumbCenter, thumbR * 1.25, Paint()..color = const Color(0x30FFFFFF));
    }
    canvas.drawCircle(thumbCenter, thumbR, Paint()..color = const Color(0xFF1C1C22));
    canvas.drawCircle(
      thumbCenter,
      thumbR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = active ? Colors.white : const Color(0x66FFFFFF),
    );

    // Draw crisp eye emblem centered on thumb
    final Color eyeColor = active ? Colors.white : TruckColors.slate400;
    final double ew = thumbR * 0.95;
    final double eh = thumbR * 0.56;
    final eyePath = Path()
      ..moveTo(thumbCenter.dx - ew * 0.55, thumbCenter.dy)
      ..quadraticBezierTo(thumbCenter.dx, thumbCenter.dy - eh, thumbCenter.dx + ew * 0.55, thumbCenter.dy)
      ..quadraticBezierTo(thumbCenter.dx, thumbCenter.dy + eh, thumbCenter.dx - ew * 0.55, thumbCenter.dy)
      ..close();
    canvas.drawPath(
      eyePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = eyeColor,
    );
    canvas.drawCircle(thumbCenter, thumbR * 0.16, Paint()..color = eyeColor);
  }

  @override
  bool shouldRepaint(covariant _LookPanPainter oldDelegate) {
    return oldDelegate.lookX != lookX || oldDelegate.lookY != lookY || oldDelegate.active != active;
  }
}

// Provide hypot helper cleanly without math namespace extension conflicts
double _hypot(double a, double b) => math.sqrt(a * a + b * b);
