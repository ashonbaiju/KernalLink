import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Monochrome Dark Black & White Neumorphic Palette
class NeuColors {
  static const Color bgTop = Color(0xFF0A0A0D);
  static const Color bgBottom = Color(0xFF000000);

  static const Color cardTop = Color(0xFF17171C);
  static const Color cardBottom = Color(0xFF0A0A0D);

  static const Color wellTop = Color(0xFF050507);
  static const Color wellBottom = Color(0xFF0F0F13);

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFF94949E);
  static const Color textMuted = Color(0xFF5C5C66);
}

/// Deep matte black backdrop with subtle top ambient light
class NeuBackground extends StatelessWidget {
  final Widget child;
  const NeuBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.0, -0.85),
          radius: 1.35,
          colors: [
            Color(0xFF121217),
            Color(0xFF050507),
            Color(0xFF000000),
          ],
        ),
      ),
      child: child,
    );
  }
}

/// Raised dark neumorphic surface with directional white rim catch & soft black drop shadow
class NeuCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final bool highlighted;
  final bool isPressed;
  final double? width;
  final double? height;

  const NeuCard({
    super.key,
    required this.child,
    this.borderRadius = 22.0,
    this.padding,
    this.margin,
    this.highlighted = false,
    this.isPressed = false,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final double rimAlpha = highlighted ? 0.34 : (isPressed ? 0.22 : 0.11);
    final double bottomAlpha = highlighted ? 0.10 : 0.03;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      width: width,
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: rimAlpha),
            Colors.white.withValues(alpha: bottomAlpha),
          ],
        ),
        boxShadow: isPressed
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.7),
                  offset: const Offset(2, 3),
                  blurRadius: 6,
                ),
              ]
            : [
                BoxShadow(
                  color: Colors.white.withValues(alpha: highlighted ? 0.07 : 0.035),
                  offset: const Offset(-2, -2),
                  blurRadius: 8,
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.90),
                  offset: const Offset(5, 8),
                  blurRadius: 16,
                ),
              ],
      ),
      padding: const EdgeInsets.all(1.0),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(borderRadius - 1),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isPressed
                ? const [Color(0xFF0C0C10), Color(0xFF141418)]
                : (highlighted
                    ? const [Color(0xFF1F1F26), Color(0xFF0E0E12)]
                    : const [NeuColors.cardTop, NeuColors.cardBottom]),
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Recessed / inset dark neumorphic container (used for pills, readouts, wells)
class NeuWell extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool lit;

  const NeuWell({
    super.key,
    required this.child,
    this.borderRadius = 16.0,
    this.padding,
    this.lit = false,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: lit
              ? const [Color(0xFF1C1C22), Color(0xFF0E0E12)]
              : const [NeuColors.wellTop, NeuColors.wellBottom],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: lit ? 0.22 : 0.07),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.75),
            offset: const Offset(0, 3),
            blurRadius: 8,
          ),
          if (lit)
            BoxShadow(
              color: Colors.white.withValues(alpha: 0.06),
              blurRadius: 10,
            ),
        ],
      ),
      child: child,
    );
  }
}

/// Tactile press-animated neumorphic button with scale + illumination feedback
class NeuButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool highlighted;
  final double? width;
  final double? height;

  const NeuButton({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius = 18.0,
    this.padding,
    this.highlighted = false,
    this.width,
    this.height,
  });

  @override
  State<NeuButton> createState() => _NeuButtonState();
}

class _NeuButtonState extends State<NeuButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) => setState(() => _isPressed = false),
      onTapCancel: () => setState(() => _isPressed = false),
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onTap?.call();
      },
      onLongPress: widget.onLongPress != null
          ? () {
              HapticFeedback.mediumImpact();
              widget.onLongPress?.call();
            }
          : null,
      child: AnimatedScale(
        scale: _isPressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: NeuCard(
          borderRadius: widget.borderRadius,
          padding: widget.padding,
          highlighted: widget.highlighted,
          isPressed: _isPressed,
          width: widget.width,
          height: widget.height,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Smooth horizontal white progress fill in a dark recessed groove
class NeuProgressBar extends StatelessWidget {
  final double value; // 0.0 - 1.0
  final double height;

  const NeuProgressBar({
    super.key,
    required this.value,
    this.height = 8.0,
  });

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(0.0, 1.0);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF060608),
        borderRadius: BorderRadius.circular(height),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06), width: 0.8),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Align(
            alignment: Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              width: (constraints.maxWidth * clamped).clamp(clamped > 0 ? height : 0.0, constraints.maxWidth),
              height: height,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(height),
                boxShadow: [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.35),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Dark neumorphic white-track slider
class NeuSlider extends StatelessWidget {
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  const NeuSlider({
    super.key,
    required this.value,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    required this.onChanged,
    this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 5.5,
        activeTrackColor: Colors.white,
        inactiveTrackColor: const Color(0xFF1F1F25),
        thumbColor: Colors.white,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
        overlayColor: Colors.white.withValues(alpha: 0.14),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      child: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}

/// Animated 4-bar monochrome equalizer / waveform icon
class NeuWaveformIcon extends StatefulWidget {
  final bool active;
  final double size;
  final Color color;

  const NeuWaveformIcon({
    super.key,
    this.active = false,
    this.size = 24.0,
    this.color = Colors.white,
  });

  @override
  State<NeuWaveformIcon> createState() => _NeuWaveformIconState();
}

class _NeuWaveformIconState extends State<NeuWaveformIcon> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 850));
    if (widget.active) {
      _ctrl.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant NeuWaveformIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_ctrl.isAnimating) {
      _ctrl.repeat(reverse: true);
    } else if (!widget.active && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseHeights = [0.42, 0.88, 0.65, 0.96, 0.50];
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(baseHeights.length, (i) {
              final double factor = widget.active
                  ? (0.3 + 0.7 * (((_ctrl.value + i * 0.22) % 1.0)))
                  : baseHeights[i];
              return Container(
                width: widget.size * 0.11,
                height: (widget.size * factor).clamp(3.0, widget.size),
                decoration: BoxDecoration(
                  color: widget.active ? widget.color : widget.color.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

/// Smooth staggered entrance animation for cards & sections
class NeuEntrance extends StatefulWidget {
  final Widget child;
  final int delayMs;

  const NeuEntrance({
    super.key,
    required this.child,
    this.delayMs = 0,
  });

  @override
  State<NeuEntrance> createState() => _NeuEntranceState();
}

class _NeuEntranceState extends State<NeuEntrance> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fade;
  late Animation<Offset> _slide;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));

    if (widget.delayMs <= 0) {
      _ctrl.forward();
    } else {
      _delayTimer = Timer(Duration(milliseconds: widget.delayMs), () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}
