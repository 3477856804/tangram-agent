import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';

class TgaGlass {
  const TgaGlass._();

  static const double defaultBlurSigma = 28;
  static const double defaultSaturation = 1.7;

  static const double bezelWidth = 1.4;

  static const double rimLuminance = 0.92;

  static ImageFilter blurFilter([double sigma = defaultBlurSigma]) =>
      ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);

  static ColorFilter saturateFilter([double x = defaultSaturation]) {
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
  }

  static ImageFilter glassFilter([
    double sigma = defaultBlurSigma,
    double saturation = defaultSaturation,
  ]) => ImageFilter.compose(
    outer: blurFilter(sigma),
    inner: saturateFilter(saturation),
  );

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
        (c.isDark
            ? Colors.white.withValues(alpha: opacity + 0.04)
            : Colors.white.withValues(alpha: opacity));
    final Color hairline =
        borderColor ??
        (c.isDark
            ? Colors.white.withValues(alpha: 0.22)
            : Colors.white.withValues(alpha: 0.65));
    return BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: hairline, width: 1),
      boxShadow: <BoxShadow>[
        if (innerHighlight) ...<BoxShadow>[
          BoxShadow(
            color: Colors.white.withValues(
              alpha: c.isDark ? 0.16 : rimLuminance * 0.6,
            ),
            offset: const Offset(1, 1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.20 : 0.06),
            offset: const Offset(-1, -1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
        ],
        BoxShadow(
          color: Colors.black.withValues(alpha: c.isDark ? 0.30 : 0.10),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: c.isDark ? 0.26 : 0.12),
          blurRadius: 28,
          offset: const Offset(0, 12),
        ),
      ],
    );
  }

  static const double panelOpacityLight = 0.40;
  static const double panelOpacityDark = 0.10;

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
      borderColor: borderColor ?? (c.isDark ? null : c.borderL2),
    );
  }

  static LinearGradient specularGradient({
    bool isDark = false,
    double x = 0.28,
  }) {
    final Color glint = Colors.white.withValues(alpha: isDark ? 0.11 : 0.22);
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
    this.opacity = 0.10,
    this.tint,
    this.borderColor,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;
  final double saturation;
  final double opacity;
  final Color? tint;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final BorderRadius shape = BorderRadius.circular(radius);
    final DshPalette c = DshPalette.of(context);
    return Stack(
      children: <Widget>[
        ClipRRect(
          borderRadius: shape,
          clipBehavior: Clip.antiAlias,
          child: BackdropFilter(
            filter: TgaGlass.glassFilter(blurSigma, saturation),
            child: Stack(
              children: <Widget>[
                Container(
                  decoration: TgaGlass.surface(
                    context: context,
                    radius: radius,
                    opacity: opacity,
                    tint: tint,
                    borderColor: borderColor,
                  ),
                  padding: padding,
                  child: child,
                ),
                if (!DshMotion.reduced(context))
                  Positioned.fill(

                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: TgaGlass.specularGradient(isDark: c.isDark),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        Positioned.fill(child: TgaRimBorder(radius: radius)),
      ],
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
