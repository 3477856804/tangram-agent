import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';

class TgaGlass {
  const TgaGlass._();

  // 高斯模糊半径越大，GPU 每帧采样成本越高。移动端常见的 28σ 叠加多层
  // BackdropFilter 时会触发掉帧/闪白；18σ 在保持玻璃质感的同时显著降低
  // 采样开销。饱和矩阵从 1.7 降到 1.18，避免背景过饱和发浑（图二晶莹感）。
  static const double defaultBlurSigma = 18;
  static const double defaultSaturation = 1.18;

  /// 全平台统一的玻璃状态层，禁止各按钮另调透明度。
  static const double stateHover = 0.06;
  static const double statePressed = 0.14;
  static const double stateExpanded = 0.10;
  static const double disabledOpacity = 0.42;

  static const double bezelWidth = 1.4;

  static const double rimLuminance = 0.92;

  // ImageFilter / ColorFilter 是不可变对象，可安全复用。此前每次 build 都
  // 重新 compose（尤其 BackdropFilter 逐帧重建）会造成明显掉帧/停顿。这里按
  // 参数缓存，实际取值只有有限几组，命中率极高，显著降低 GPU/CPU 分配开销。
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
        (c.isDark
            ? Colors.white.withValues(alpha: opacity + 0.04)
            : Colors.white.withValues(alpha: opacity));
    final Color hairline =
        borderColor ??
        (c.isDark
            ? Colors.white.withValues(alpha: 0.32)
            : Colors.white.withValues(alpha: 0.78));
    return BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: hairline, width: 1),
      boxShadow: <BoxShadow>[
        if (innerHighlight) ...<BoxShadow>[
          // 顶部/左侧内高光：玻璃「晶莹」的关键，清晰提亮边缘。
          BoxShadow(
            color: Colors.white.withValues(
              alpha: c.isDark ? 0.28 : rimLuminance * 0.82,
            ),
            offset: const Offset(0, -1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
          BoxShadow(
            color: Colors.white.withValues(alpha: c.isDark ? 0.14 : 0.42),
            offset: const Offset(-1, 0),
            blurRadius: 0,
            spreadRadius: -1,
          ),
          // 底部/右侧内阴影：制造厚度与折射感。
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.24 : 0.07),
            offset: const Offset(1, 1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
        ],
        BoxShadow(
          color: Colors.black.withValues(alpha: c.isDark ? 0.22 : 0.07),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: c.isDark ? 0.18 : 0.08),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ],
    );
  }

  // 更低的填充不透明度让玻璃更通透（对齐图二晶莹质感）。
  static const double panelOpacityLight = 0.26;
  static const double panelOpacityDark = 0.08;
  static const double surfaceBlurSigma = 18;
  static const double drawerBlurSigma = 18;
  static const double barBlurSigma = 18;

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
    // 不使用 Positioned.fill 的 Stack：在无固定高度的 Dialog 中它会把
    // 玻璃撑满可用高度。代理结构始终由 child 决定尺寸。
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

/// 顶栏、状态栏和底部工具条的统一背景。只模糊自己背后的内容，不继承
/// 各页面的私有透明度；普通页面可直接放在 AppBar.flexibleSpace。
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
            opacity: opacity ?? (c.isDark ? 0.08 : 0.28),
          ).copyWith(
            border: Border(bottom: hairline),
            // 普通页面正文从 AppBar 下方开始，渐变只提供轻微明暗层次；
            // 若页面自行让内容延伸到顶栏后，可通过 opacity 提高可读性。
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                c.bgBase.withValues(alpha: c.isDark ? 0.10 : 0.16),
                c.bgBase.withValues(alpha: 0.02),
              ],
            ),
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
