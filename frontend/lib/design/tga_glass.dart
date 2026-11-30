import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'dsh_tokens.dart';

/// TGA 液态玻璃视觉令牌与基础组件。
///
/// 设计目标：在现有 dsh 令牌之上提供真实毛玻璃（BackdropFilter + blur +
/// saturate）、细发丝描边、内高光与克制投影，复刻截图中
/// `backdrop-filter: blur(28px) saturate(170%); background: rgb(255 255 255 / 10%);
/// box-shadow: inset 1px 1px #ffffff` 的液态玻璃观感。
///
/// 不替换业务页面布局，只作为可复用外观层；旧 API（card / highlightPaint /
/// nodeRadius / TgaGlassCard）保持兼容。
class TgaGlass {
  const TgaGlass._();

  /// 截图配方里的默认模糊半径（blur(28px) 折算到 sigma）。
  static const double defaultBlurSigma = 28;

  /// 截图配方里的默认饱和度倍率（saturate(170%)）。
  static const double defaultSaturation = 1.7;

  /// 标准高斯模糊滤镜。
  static ImageFilter blurFilter([double sigma = defaultBlurSigma]) =>
      ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);

  /// 饱和度颜色矩阵（对应 CSS `saturate(x)`）。
  ///
  /// 用 ITU-R BT.709 亮度权重构造，x=1 为原图，x=0 为灰度，x>1 增饱和。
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

  /// 玻璃卡片背景：浅色偏白、深色偏冷灰，带轻微透明度供背景透出。
  ///
  /// [opacity] 越小越通透，背景图越明显。默认 0.72 保证文字对比度。
  static BoxDecoration card({
    required BuildContext context,
    double radius = 18,
    BorderRadius? customRadius,
    double opacity = 0.72,
  }) {
    final DshPalette c = DshPalette.of(context);
    final Color surface = c.isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: opacity);
    return BoxDecoration(
      color: surface,
      borderRadius: customRadius ?? BorderRadius.circular(radius),
      border: Border.all(
        color: c.borderL2.withValues(alpha: c.isDark ? 0.35 : 0.55),
        width: 1,
      ),
      boxShadow: <BoxShadow>[
        BoxShadow(
          color: Colors.black.withValues(alpha: c.isDark ? 0.18 : 0.08),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ],
    );
  }

  /// 液态玻璃表面装饰：半透明填充 + 内高光发丝描边 + 柔和投影。
  ///
  /// [tint] 为空时按主题取色：亮色偏白、深色偏冷灰。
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
      // inset 1px 1px #ffffff：用浅色顶/左阴影模拟内高光，
      // 深色投影模拟外发光与立体感（截图 box-shadow: inset + 柔和外阴影）。
      boxShadow: <BoxShadow>[
        if (innerHighlight)
          BoxShadow(
            color: Colors.white.withValues(alpha: c.isDark ? 0.10 : 0.55),
            offset: const Offset(1, 1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
        BoxShadow(
          color: Colors.black.withValues(alpha: c.isDark ? 0.28 : 0.12),
          blurRadius: 24,
          offset: const Offset(0, 10),
        ),
      ],
    );
  }

  /// 顶部高光描边：用于玻璃卡片上沿，模拟薄玻璃反光。
  static Paint highlightPaint(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Paint()
      ..color = Colors.white.withValues(alpha: c.isDark ? 0.16 : 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
  }

  /// 标准玻璃间距。
  static double get spaceXs => DshSpace.x4;
  static double get spaceSm => DshSpace.x8;
  static double get spaceMd => DshSpace.x12;
  static double get spaceLg => DshSpace.x16;

  /// 玻璃节点半径建议：图谱与悬浮标记使用较小半径，避免球体臃肿。
  static double nodeRadius(double degreeFactor, double zoom) {
    const double base = 1.05;
    const double depthBoost = 1.15;
    return (base + depthBoost * math.min(degreeFactor, 1.55)) * zoom;
  }
}

/// 标准玻璃容器组件：半透明卡片（无 backdrop 模糊，轻量）。
///
/// 用于列表项等大量复用场景，避免过多 BackdropFilter 造成掉帧。
class TgaGlassCard extends StatelessWidget {
  const TgaGlassCard({
    super.key,
    required this.child,
    this.radius = 18,
    this.padding,
    this.opacity = 0.72,
    this.alignment,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final double opacity;
  final AlignmentGeometry? alignment;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: alignment,
      padding: padding ?? const EdgeInsets.all(DshSpace.x12),
      decoration: TgaGlass.card(
        context: context,
        radius: radius,
        opacity: opacity,
      ),
      child: child,
    );
  }
}

/// 真·液态玻璃容器：BackdropFilter 模糊 + 增饱和 + 内高光描边。
///
/// 复刻 `backdrop-filter: blur(28px) saturate(170%)`。模糊作用在卡片
/// 背后的内容（背景图 / 下层组件）上，[child] 本身保持清晰。
///
/// 注意：BackdropFilter 有一定开销，建议只用于顶层大卡片 / 面板，
/// 密集列表请用轻量的 [TgaGlassCard]。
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
    this.margin = EdgeInsets.zero,
    this.onTap,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;
  final double saturation;
  final double opacity;
  final Color? tint;
  final Color? borderColor;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final BorderRadius shape = BorderRadius.circular(radius);
    final Widget glass = ClipRRect(
      borderRadius: shape,
      clipBehavior: Clip.antiAlias,
      child: BackdropFilter(
        filter: TgaGlass.blurFilter(blurSigma),
        child: Container(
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
      ),
    );
    final Widget wrapped = onTap == null
        ? glass
        : Material(
            color: Colors.transparent,
            child: InkWell(borderRadius: shape, onTap: onTap, child: glass),
          );
    return Padding(padding: margin, child: wrapped);
  }
}

/// 全局背景图层：铺一张官方背景图 + 暗化遮罩，让玻璃卡片透出纹理。
///
/// 放在页面 Stack 最底层；[darkness] 控制遮罩强度，保证浅色/深色主题下
/// 上层文字都有对比度。背景图本身做增饱和处理，配合玻璃的 blur 更出片。
class TgaGlassBackdrop extends StatelessWidget {
  const TgaGlassBackdrop({
    super.key,
    required this.assetPath,
    this.darkness = 0.35,
    this.saturation = TgaGlass.defaultSaturation,
    this.child,
  });

  final String assetPath;
  final double darkness;
  final double saturation;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColorFiltered(
          colorFilter: TgaGlass.saturateFilter(saturation),
          child: Image.asset(
            assetPath,
            fit: BoxFit.cover,
            errorBuilder: (BuildContext _, Object __, StackTrace? ___) =>
                ColoredBox(color: c.bgBase),
          ),
        ),
        // 主题自适应遮罩：深色模式用黑色暗化（白字可读）；浅色模式用
        // 白色提亮（黑字可读）。两端都让背景纹理隐约透出，兼顾观感与对比度。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: c.isDark
                  ? <Color>[
                      Colors.black.withValues(alpha: darkness + 0.12),
                      Colors.black.withValues(alpha: darkness * 0.72),
                      Colors.black.withValues(alpha: darkness + 0.18),
                    ]
                  : <Color>[
                      Colors.white.withValues(alpha: darkness + 0.10),
                      Colors.white.withValues(alpha: darkness * 0.78),
                      Colors.white.withValues(alpha: darkness + 0.14),
                    ],
            ),
          ),
        ),
        if (child != null) child!,
      ],
    );
  }
}
