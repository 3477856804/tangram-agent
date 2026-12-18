import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';

class TgaGlass {
  const TgaGlass._();

        static const double defaultBlurSigma = 16;
  static const double defaultSaturation = 1.08;

    static const Color clearWhite = Color(0xFFF4F8FF);
  static const Color inkEdge = Color(0xFF050912);

    static const double stateHover = 0.06;
  static const double statePressed = 0.14;
  static const double stateExpanded = 0.10;
  static const double disabledOpacity = 0.42;

    static const double bezelWidth = 1.0;

  static const double rimLuminance = 0.92;

        static final Map<double, ImageFilter> _blurCache = <double, ImageFilter>{};
  static final Map<double, ColorFilter> _saturateCache =
      <double, ColorFilter>{};
  static final Map<String, ImageFilter> _glassCache = <String, ImageFilter>{};

  static ImageFilter blurFilter([double sigma = defaultBlurSigma]) => _blurCache
      .putIfAbsent(sigma, () => ImageFilter.blur(sigmaX: sigma, sigmaY: sigma));

  static ColorFilter saturateFilter([double x = defaultSaturation]) =>
      _saturateCache.putIfAbsent(x, () {
        final double r = 0.2126 * (1 - x);
        final double g = 0.7152 * (1 - x);
        final double b = 0.0722 * (1 - x);
        return ColorFilter.matrix(<double>[
          r + x,
          g,
          b,
          0,
          0,
          r,
          g + x,
          b,
          0,
          0,
          r,
          g,
          b + x,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ]);
      });

  static ImageFilter glassFilter([
    double sigma = defaultBlurSigma,
    double saturation = defaultSaturation,
  ]) {
    final String key = '$sigma/$saturation';
    return _glassCache.putIfAbsent(
      key,
      () => ImageFilter.compose(
        outer: blurFilter(sigma),
        inner: saturateFilter(saturation),
      ),
    );
  }

  static BoxDecoration surface({
    required BuildContext context,
    double radius = 18,
    double opacity = 0.10,
    Color? tint,
    Color? borderColor,
    bool innerHighlight = true,
  }) {
    final DshPalette c = DshPalette.of(context);
    final Color fill =
        tint ??
        clearWhite.withValues(
          alpha: opacity,
        );
    final Color hairline =
        borderColor ??
        clearWhite.withValues(alpha: c.isDark ? 0.24 : 0.62);
    return BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: hairline, width: 1),
      boxShadow: <BoxShadow>[
        if (innerHighlight) ...<BoxShadow>[
                    BoxShadow(
            color: clearWhite.withValues(
              alpha: c.isDark ? 0.22 : rimLuminance * 0.62,
            ),
            offset: const Offset(0, -1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
          BoxShadow(
            color: clearWhite.withValues(alpha: c.isDark ? 0.10 : 0.28),
            offset: const Offset(-1, 0),
            blurRadius: 0,
            spreadRadius: -1,
          ),
                    BoxShadow(
            color: inkEdge.withValues(alpha: c.isDark ? 0.20 : 0.045),
            offset: const Offset(1, 1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
        ],
                BoxShadow(
          color: inkEdge.withValues(alpha: c.isDark ? 0.16 : 0.03),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
        BoxShadow(
          color: inkEdge.withValues(alpha: c.isDark ? 0.14 : 0.035),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ],
    );
  }

      static const double panelOpacityLight = 0.10;
  static const double panelOpacityDark = 0.05;
    static const double surfaceBlurSigma = defaultBlurSigma;
  static const double drawerBlurSigma = defaultBlurSigma;
  static const double barBlurSigma = defaultBlurSigma;
  static const double controlFillAlphaLight = 0.04;
  static const double controlFillAlphaDark = 0.035;

  static BoxDecoration panel(
    BuildContext context, {
    required double radius,
    Color? borderColor,
    Color? tint,
    double? opacity,
  }) {
    final DshPalette c = DshPalette.of(context);
    return surface(
      context: context,
      radius: radius,
      opacity: opacity ?? (c.isDark ? panelOpacityDark : panelOpacityLight),
      tint: tint,
            borderColor: borderColor ??
          clearWhite.withValues(alpha: c.isDark ? 0.16 : 0.72),
    );
  }

  static LinearGradient specularGradient({
    bool isDark = false,
    double x = 0.28,
  }) {
    final Color glint = clearWhite.withValues(alpha: isDark ? 0.075 : 0.14);
    final Color clear = Colors.white.withValues(alpha: 0.0);
    return LinearGradient(
      begin: Alignment(x - 0.5, -1),
      end: Alignment(x + 0.35, 1),
      colors: <Color>[clear, glint, clear],
      stops: const <double>[0.0, 0.42, 0.72],
    );
  }
}

class TgaLiquidGlass extends StatelessWidget {
  const TgaLiquidGlass({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding = const EdgeInsets.all(DshSpace.x16),
    this.blurSigma = TgaGlass.defaultBlurSigma,
    this.saturation = TgaGlass.defaultSaturation,
    this.opacity,
    this.tint,
    this.borderColor,
    this.stateLayer,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;
  final double saturation;
  final double? opacity;
  final Color? tint;
  final Color? borderColor;
  final Color? stateLayer;

  @override
  Widget build(BuildContext context) {
    final BorderRadius shape = BorderRadius.circular(radius);
    final DshPalette c = DshPalette.of(context);
    Widget content = Material(
      color: Colors.transparent,
      child: Padding(padding: padding, child: child),
    );
    if (stateLayer != null) {
      content = DecoratedBox(
        decoration: BoxDecoration(color: stateLayer, borderRadius: shape),
        child: content,
      );
    }
    if (!DshMotion.reduced(context)) {
      content = DecoratedBox(
        decoration: BoxDecoration(
          gradient: TgaGlass.specularGradient(isDark: c.isDark),
          borderRadius: shape,
        ),
        child: content,
      );
    }
            return CustomPaint(
      foregroundPainter: _RimPainter(radius: radius),
      child: ClipRRect(
        borderRadius: shape,
        clipBehavior: Clip.antiAlias,
        child: BackdropFilter(
          filter: TgaGlass.glassFilter(blurSigma, saturation),
          child: DecoratedBox(
            decoration: TgaGlass.panel(
              context,
              radius: radius,
              opacity: opacity,
              tint: tint,
              borderColor: borderColor,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

class TgaGlassBarBackground extends StatelessWidget {
  const TgaGlassBarBackground({super.key, this.opacity});

  final double? opacity;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final BorderSide hairline = BorderSide(
      color: c.isDark
          ? Colors.white.withValues(alpha: 0.16)
          : Colors.white.withValues(alpha: 0.58),
      width: 0.8,
    );
    return ClipRect(
      child: BackdropFilter(
        filter: TgaGlass.glassFilter(
          TgaGlass.barBlurSigma,
          TgaGlass.defaultSaturation,
        ),
        child: DecoratedBox(
          decoration: TgaGlass.surface(
            context: context,
            radius: 0,
            opacity: opacity ?? (c.isDark ? 0.075 : 0.20),
          ).copyWith(
            border: Border(bottom: hairline),
          ),
        ),
      ),
    );
  }
}

class TgaRimBorder extends StatelessWidget {
  const TgaRimBorder({super.key, required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(painter: _RimPainter(radius: radius)),
    );
  }
}

class _RimPainter extends CustomPainter {
  _RimPainter({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final RRect rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final Paint light = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xBFFFFFFF),
          Color(0x30FFFFFF),
          Color(0x00FFFFFF),
        ],
      ).createShader(Offset.zero & size)
      ..style = PaintingStyle.stroke
      ..strokeWidth = TgaGlass.bezelWidth;
    canvas.drawRRect(rrect, light);

    final Paint dark = Paint()
      ..color = const Color(0x1F000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = TgaGlass.bezelWidth;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0.4, 0.4, size.width - 0.8, size.height - 0.8),
        Radius.circular(radius),
      ),
      dark..blendMode = BlendMode.multiply,
    );
  }

  @override
  bool shouldRepaint(_RimPainter oldDelegate) => oldDelegate.radius != radius;
}
