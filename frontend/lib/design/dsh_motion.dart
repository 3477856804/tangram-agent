import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tga_glass_controls.dart';

class DshMotion {
  const DshMotion._();

  static const Duration instant = Duration(milliseconds: 110);

  static const Duration fast = Duration(milliseconds: 180);

  static const Duration normal = Duration(milliseconds: 260);

  static const Duration entrance = Duration(milliseconds: 420);

  static const Curve standard = Curves.easeOutCubic;

  static const Curve gentle = Curves.easeInOutCubic;

  /// 衔接/弹层进入弹性曲线：轻微超调回弹，与底栏滑块手感一致。
  static const Curve spring = Curves.easeOutBack;

  /// 弹层退出弹性曲线：先轻微回缩蓄力再归零，做到「从哪里来回哪里去」。
  static Curve get springReverse => Curves.easeInBack;

  /// 弹簧按压曲线：按下带回弹手感。
  static const Curve pressSpring = Curves.easeOutBack;

  static const double pressScale = 0.965;

  static bool reduced(BuildContext context) =>
      MediaQuery.of(context).disableAnimations;
}

class DshFadeSlideIn extends StatelessWidget {
  const DshFadeSlideIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = DshMotion.normal,
    this.offsetY = 8,
    this.beginScale = 0.985,
    this.curve = DshMotion.standard,
  });

  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offsetY;
  final double beginScale;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    if (DshMotion.reduced(context)) return child;
    final Duration total = duration + delay;
    final double start = total.inMicroseconds == 0
        ? 0.0
        : delay.inMicroseconds / total.inMicroseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: total,
      curve: Interval(start, 1.0, curve: curve),
      child: child,
      builder: (BuildContext context, double t, Widget? cached) {
        // 弹性曲线会超调到 >1，Opacity 必须钳制在 [0,1]，否则运行时断言报错。
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, offsetY * (1 - t)),
            child: Transform.scale(
              scale: 1 - (1 - beginScale) * (1 - t),
              child: cached,
            ),
          ),
        );
      },
    );
  }
}

class DshPressable extends StatefulWidget {
  const DshPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.splashColor,
    this.highlightColor,
    this.haptic = false,
    this.enabled = true,
    this.scale = DshMotion.pressScale,
    this.tooltip,
    this.semanticsLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;
  final Color? splashColor;
  final Color? highlightColor;
  final bool haptic;
  final bool enabled;
  final double scale;
  final String? tooltip;
  final String? semanticsLabel;

  @override
  State<DshPressable> createState() => _DshPressableState();
}

class _DshPressableState extends State<DshPressable> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bool reduced = DshMotion.reduced(context);
    final bool allowScale = !reduced && widget.enabled;
    final Color pressTint =
        widget.highlightColor ??
        Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.07);

    Widget content = InkWell(
      onTap: widget.enabled
          ? () {
              if (widget.haptic) HapticFeedback.selectionClick();
              widget.onTap?.call();
            }
          : null,
      onLongPress: widget.enabled ? widget.onLongPress : null,
      onHighlightChanged: allowScale
          ? (bool value) {
              if (_pressed != value) setState(() => _pressed = value);
            }
          : null,
      borderRadius: widget.borderRadius,
      splashColor: widget.splashColor,
      highlightColor: widget.highlightColor,

      child: AnimatedContainer(
        duration: reduced ? Duration.zero : DshMotion.instant,
        curve: DshMotion.standard,
        foregroundDecoration: BoxDecoration(
          color: _pressed && allowScale ? pressTint : Colors.transparent,
          borderRadius: widget.borderRadius,
        ),
        child: AnimatedScale(
          scale: _pressed && allowScale ? widget.scale : 1.0,
          // 松开时用弹性曲线回弹到 1.0，做到「按压有反馈、松手回弹」。
          duration: reduced ? Duration.zero : DshMotion.fast,
          curve: DshMotion.pressSpring,
          child: widget.child,
        ),
      ),
    );

    if (widget.tooltip != null) {
      content = TgaGlassTooltip(message: widget.tooltip!, child: content);
    }
    if (widget.semanticsLabel != null) {
      content = Semantics(
        button: true,
        enabled: widget.enabled,
        label: widget.semanticsLabel,
        child: content,
      );
    }
    return Material(color: Colors.transparent, child: content);
  }
}
