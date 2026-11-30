import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'dsh_motion.dart';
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

  /// 完整玻璃滤镜 = 模糊 + 增饱和，模拟 CSS
  /// `backdrop-filter: blur(x) saturate(y)`。供各页面直接复用，
  /// 免去每处 import dart:ui 与手写 compose。
  static ImageFilter glassFilter([
    double sigma = defaultBlurSigma,
    double saturation = defaultSaturation,
  ]) =>
      ImageFilter.compose(
        outer: blurFilter(sigma),
        inner: saturateFilter(saturation),
      );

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
        if (innerHighlight) ...<BoxShadow>[
          // 折射高光（左上）：模拟玻璃倒角受光的亮边。
          BoxShadow(
            color: Colors.white.withValues(
              alpha: c.isDark ? 0.16 : rimLuminance,
            ),
            offset: const Offset(1, 1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
          // 反向暗边（右下）：与亮边形成「有厚度的玻璃」立体感。
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.20 : 0.06),
            offset: const Offset(-1, -1),
            blurRadius: 0,
            spreadRadius: -1,
          ),
        ],
        // 接触阴影：贴边短距 + 环境大范围，双层营造悬浮纵深（depth）。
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

  /// 玻璃倒角宽度（px）：边缘折射高光带的厚度。
  static const double bezelWidth = 1.4;

  /// 镜面光泽角度（弧度）：左上受光，模拟统一光源方向。
  static const double specularAngle = -0.6;

  /// 边缘折射高光的亮度（0..1）：越大越接近 Apple Liquid Glass 的
  /// 「放大镜边缘」观感；克制取值避免变成彩色描边。
  static const double rimLuminance = 0.92;

  /// 内部镜面光泽渐变：一条斜向掠过表面的柔和高光带，对应 Liquid Glass
  /// 五要素里的 specular（高光）。用 [LinearGradient] 纯 Dart 实现，
  /// 不依赖 FragmentShader，因此在所有平台（含无 GPU shader 的设备）一致。
  ///
  /// [x] 为 0..1 的光源位置，可用于交互时移动高光；静态场景取默认即可。
  static LinearGradient specularGradient({
    bool isDark = false,
    double x = 0.28,
  }) {
    final Color glint = Colors.white.withValues(
      alpha: isDark ? 0.11 : 0.22,
    );
    final Color clear = Colors.white.withValues(alpha: 0.0);
    return LinearGradient(
      begin: Alignment(x - 0.5, -1),
      end: Alignment(x + 0.35, 1),
      colors: <Color>[clear, glint, clear],
      stops: const <double>[0.0, 0.42, 0.72],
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
    final DshPalette c = DshPalette.of(context);
    final Widget glass = ClipRRect(
      borderRadius: shape,
      clipBehavior: Clip.antiAlias,
      child: BackdropFilter(
        filter: ImageFilter.compose(
          outer: TgaGlass.blurFilter(blurSigma),
          inner: TgaGlass.saturateFilter(saturation),
        ),
        child: Stack(
          children: <Widget>[
            // 半透明玻璃基底 + 折射亮暗双描边。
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
            // 镜面光泽：斜向掠过的柔和光带（specular），纯渐变实现。
            if (!DshMotion.reduced(context))
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: TgaGlass.specularGradient(isDark: c.isDark),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    // 边缘折射描边画在裁剪之外的一层，避免被 blur 吃掉。
    final Widget withRim = Stack(
      children: <Widget>[
        glass,
        Positioned.fill(child: TgaRimBorder(radius: radius)),
      ],
    );
    final Widget wrapped = onTap == null
        ? withRim
        : Material(
            color: Colors.transparent,
            child: InkWell(borderRadius: shape, onTap: onTap, child: withRim),
          );
    return Padding(padding: margin, child: wrapped);
  }
}

/// 玻璃表面折射描边：沿圆角矩形画一圈「上/左亮、下/右暗」的双色发丝线，
/// 复刻 Liquid Glass 的边缘折射（refraction）。纯 [CustomPainter] 实现，
/// 无 shader 依赖，作为 [TgaLiquidGlass] 的前景叠层。
class TgaRimBorder extends StatelessWidget {
  const TgaRimBorder({super.key, required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _RimPainter(radius: radius),
      ),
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
    // 亮边：从左上到右下渐隐的白色发丝线。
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

    // 暗边：只描底部与右侧，收出玻璃厚度的暗轮廊。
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

/// 全局背景图层：铺一张官方背景图 + 暗化遮罩，让玻璃卡片透出纹理。
///
/// 放在页面 Stack 最底层；[darkness] 控制遮罩强度，保证浅色/深色主题下
/// 上层文字都有对比度。背景图本身做增饱和处理，配合玻璃的 blur 更出片。
class TgaGlassBackdrop extends StatelessWidget {
  const TgaGlassBackdrop({
    super.key,
    this.assetPath,
    this.imageProvider,
    this.darkness = 0.35,
    this.saturation = TgaGlass.defaultSaturation,
    this.child,
  }) : assert(
          assetPath != null || imageProvider != null,
          '背景层需要 assetPath 或 imageProvider 之一',
        );

  /// 内置背景的资源路径（旧调用方兼容）。
  final String? assetPath;

  /// 统一图片来源：内置 AssetImage / 自定义 FileImage 都由它提供。
  /// 优先于 [assetPath]。
  final ImageProvider? imageProvider;

  final double darkness;
  final double saturation;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // 性能：不做常驻全屏 ColorFiltered(saturate) —— 那会让每一帧都对
        // 整屏做一次 4x5 颜色矩阵，低端机持续掉帧。饱和度改由上层玻璃卡片
        // 的 tint + 遮罩观感近似；背景图本身保留原色即可。
        Image(
          image: imageProvider ?? AssetImage(assetPath!),
          fit: BoxFit.cover,
          errorBuilder: (BuildContext _, Object __, StackTrace? ___) =>
              ColoredBox(color: c.bgBase),
        ),
        // 主题自适应遮罩：深色模式用黑色暗化（白字可读）；浅色模式用
        // 白色提亮（黑字可读）。遮罩刻意留出背景纹理，让玫瑰/纸飞机清晰可见。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: c.isDark
                  ? <Color>[
                      Colors.black.withValues(alpha: darkness + 0.10),
                      Colors.black.withValues(alpha: darkness * 0.55),
                      Colors.black.withValues(alpha: darkness + 0.14),
                    ]
                  : <Color>[
                      Colors.white.withValues(alpha: darkness + 0.08),
                      Colors.white.withValues(alpha: darkness * 0.60),
                      Colors.white.withValues(alpha: darkness + 0.12),
                    ],
            ),
          ),
        ),
        // 玻璃反射光泽：一道斜向掠过全屏的柔光带（Liquid Glass 的
        // specular 环境反射）。纯静态渐变，零离屏合成，全屏观感明显更「玻璃」。
        if (!DshMotion.reduced(context))
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: const Alignment(-1.0, -1.2),
                  end: const Alignment(0.6, 1.0),
                  colors: <Color>[
                    Colors.white.withValues(alpha: c.isDark ? 0.10 : 0.16),
                    Colors.white.withValues(alpha: 0.0),
                    Colors.white.withValues(alpha: c.isDark ? 0.05 : 0.08),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                  stops: const <double>[0.0, 0.32, 0.55, 0.78],
                ),
              ),
            ),
          ),
        if (child != null) child!,
      ],
    );
  }
}
