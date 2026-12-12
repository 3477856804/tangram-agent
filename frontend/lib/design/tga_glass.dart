import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';

/// TGA 液态玻璃外观层（精简版）。
///
/// 只保留主界面真正使用的能力：滤镜（blur+saturate）、半透明玻璃填充、
/// 真 BackdropFilter 容器、镜面高光。已删除早期实验遗留的卡片/滑杆/
/// 壁纸背景等零引用代码，用更少的文件与行数达到同样的玻璃观感。
class TgaGlass {
  const TgaGlass._();

  static const double defaultBlurSigma = 28;
  static const double defaultSaturation = 1.7;

  /// 玻璃倒角宽度：边缘折射高光带的厚度。
  static const double bezelWidth = 1.4;

  /// 边缘折射高光亮度，克制取值避免变成彩色描边。
  static const double rimLuminance = 0.92;

  static ImageFilter blurFilter([double sigma = defaultBlurSigma]) =>
      ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);

  /// 饱和度颜色矩阵（ITU-R BT.709 亮度权重），x=1 单位矩阵，x>1 增饱和。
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

  /// 完整玻璃滤镜 = 模糊 + 增饱和，对应 CSS blur() saturate()。
  static ImageFilter glassFilter([
    double sigma = defaultBlurSigma,
    double saturation = defaultSaturation,
  ]) => ImageFilter.compose(
    outer: blurFilter(sigma),
    inner: saturateFilter(saturation),
  );

  /// 轻量玻璃填充：半透明底色 + 内高光发丝描边 + 克制投影（纯 paint，
  /// 无 BackdropFilter）。用于顶栏按钮、胶囊、快捷卡片等同屏多实例场景。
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

  /// ===== 全局统一玻璃配方 =====
  ///
  /// 主界面所有可见玻璃面（顶栏圆按钮 / 名字胶囊 / 快捷卡 / 输入框 /
  /// 底栏 / Muse 卡片与内容行）统一走 [panel]，杜绝各处 opacity 漂移
  /// 与「白色描边在近白画布上隐形」导致的发扁、观感不一致。
  /// 取顶栏圆按钮的实测观感为唯一基准：发丝灰描边 + 内高光 + 双层投影。
  static const double panelOpacityLight = 0.40;
  static const double panelOpacityDark = 0.10;

  /// 标准玻璃面板装饰。调用方只传圆角，其余观感参数集中在此单一数据源。
  /// 浅色底强制用可见发丝灰描边（白色描边在 #FCFCFC 画布上等于隐形）；
  /// 深色底沿用默认白色高光描边。[borderColor]/[tint]/[opacity] 供个别
  /// 需要强调的场景覆盖，不覆盖时全局完全一致。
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

  /// 内部镜面高光渐变：斜向掠过的柔和光带（specular），纯 Dart 实现。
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

/// 真·液态玻璃容器：BackdropFilter 模糊 + 增饱和 + 内高光 + 折射描边。
/// 只用于顶层面板（底栏等）；密集列表请用 [TgaGlass.surface] 避免掉帧。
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
                    // 纯视觉高光不得盖住 child 的 InkWell，否则顶层面板
                    // （尤其底栏）所有点击都会被透明装饰层吞掉。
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
        // 折射描边画在裁剪之外，避免被 blur 吃掉。
        Positioned.fill(child: TgaRimBorder(radius: radius)),
      ],
    );
  }
}

/// 玻璃表面折射描边：上/左亮、下/暗的双色发丝线，模拟边缘折射。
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
