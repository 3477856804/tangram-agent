/// 液态玻璃引擎 · 渲染层（统一材质）。
///
/// 所有玻璃组件（弹窗/开关/滑块/按钮/标签栏/评分卡/卡片）都基于 [LgSurface]，
/// 保证同一套五层光学、风格完全一致。五层对应 webgl-apple-liquid-glass：
///   1 形状层：[LgSquirclePath] 超椭圆连续曲率圆角（无折点）
///   2 模糊层：BackdropFilter(blur + saturate)
///   3 折射层：[_RefractionPainter] 沿边缘的位移高光/暗带（厚度场近似）
///   4 高光层：[_FresnelPainter] 掠射边缘光 + 镜面高光带
///   5 阴影层：接触阴影 + 环境阴影双层
///
/// 纯 Dart + CustomPainter 实现，零新增依赖，兼容所有平台。
library;

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'dsh_motion.dart';
import 'liquid_glass_math.dart';

/// 统一玻璃材质参数。比例相对短边，一套参数适配 40px 开关到 400px 卡片。
@immutable
class LgMaterial {
  const LgMaterial({
    this.radius = 24,
    this.blur = 18,
    this.saturation = 1.6,
    this.opacity = 0.12,
    this.tint,
    this.refraction = 9.0,
    this.edgeWidth = 0.21,
    this.dispersion = 2.0,
    this.rim = 0.24,
    this.specular = 0.34,
    this.shadow = true,
    this.squircle = true,
  });

  final double radius;
  final double blur;
  final double saturation;
  final double opacity;
  final Color? tint;
  final double refraction;
  final double edgeWidth;

  /// RGB 色散位移（px）：参考项目 dispersion=2，边缘红/青错位模拟真实玻璃
  /// 的色边。0 关闭。仅作用于顶层面板的折射描边，成本是两次 stroke。
  final double dispersion;

  final double rim;
  final double specular;
  final bool shadow;
  final bool squircle;

  /// 通透（几乎无填充，靠折射+高光成型）。
  static const LgMaterial clear = LgMaterial(
    radius: 22,
    blur: 14,
    opacity: 0.06,
    refraction: 11,
    rim: 0.34,
  );

  /// 标准玻璃（大多数场景）。
  static const LgMaterial standard = LgMaterial();

  /// 表面玻璃（更实、可读性更好，用于文字密集面板）。
  static const LgMaterial surface = LgMaterial(
    radius: 20,
    blur: 22,
    opacity: 0.30,
    refraction: 7,
    rim: 0.18,
  );

  LgMaterial copyWith({
    double? radius,
    double? blur,
    double? saturation,
    double? opacity,
    Color? tint,
    double? refraction,
    double? edgeWidth,
    double? dispersion,
    double? rim,
    double? specular,
    bool? shadow,
    bool? squircle,
  }) =>
      LgMaterial(
        radius: radius ?? this.radius,
        blur: blur ?? this.blur,
        saturation: saturation ?? this.saturation,
        opacity: opacity ?? this.opacity,
        tint: tint ?? this.tint,
        refraction: refraction ?? this.refraction,
        edgeWidth: edgeWidth ?? this.edgeWidth,
        dispersion: dispersion ?? this.dispersion,
        rim: rim ?? this.rim,
        specular: specular ?? this.specular,
        shadow: shadow ?? this.shadow,
        squircle: squircle ?? this.squircle,
      );
}

/// 形状层：超椭圆 squircle 路径（连续曲率圆角，无折点）。
///
/// 用 [LgMath.superellipsePoint] 采样闭合路径。n=4，四条边平直、四角连续
/// 弯曲，正是 Apple 图标/玻璃控件的圆角观感。[squircle]=false 时退化为 RRect。
class LgSquirclePath {
  const LgSquirclePath._();

  /// 生成超椭圆路径。[size] 为整体尺寸，[inset] 为内缩（画描边时留边）。
  static Path path(Size size, {double inset = 0, double n = LgMath.squircleExponent}) {
    final Rect box = Rect.fromLTWH(
      inset,
      inset,
      math.max(0, size.width - 2 * inset),
      math.max(0, size.height - 2 * inset),
    );
    final double a = box.width / 2;
    final double b = box.height / 2;
    final Offset center = box.center;
    const int steps = 96; // 96 段足以让曲率连续肉眼无折点
    final Path p = Path();
    for (int i = 0; i <= steps; i++) {
      final double t = 2 * math.pi * i / steps;
      final ({double x, double y}) q =
          LgMath.superellipsePoint(t: t, a: a, b: b, n: n);
      final Offset o = Offset(center.dx + q.x, center.dy + q.y);
      if (i == 0) {
        p.moveTo(o.dx, o.dy);
      } else {
        p.lineTo(o.dx, o.dy);
      }
    }
    p.close();
    return p;
  }

  /// 与 [path] 同形状的圆角矩形半径近似，供 ClipRRect 兜底使用。
  static double approxRadius(Size size, double n) =>
      math.min(size.width, size.height) / 2 * (0.42 - 0.12 * (n - 4).abs());
}

/// 统一玻璃表面：五层光学的唯一实现，所有玻璃组件复用它。
class LgSurface extends StatelessWidget {
  const LgSurface({
    super.key,
    required this.child,
    this.material = LgMaterial.standard,
    this.padding = const EdgeInsets.all(16),
    this.margin = EdgeInsets.zero,
    this.onTap,
    this.semanticsLabel,
  });

  final Widget child;
  final LgMaterial material;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final bool reduce = DshMotion.reduced(context);
    final BorderRadius r = BorderRadius.circular(material.radius);

    // 第 5 层（阴影）画在最外，不进裁剪，避免被 blur 吃掉。
    final Widget shadowed = Container(
      decoration: material.shadow
          ? BoxDecoration(
              borderRadius: r,
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.20),
                  blurRadius: 30,
                  offset: const Offset(0, 14),
                ),
              ],
            )
          : null,
      child: ClipRRect(
        borderRadius: r,
        clipBehavior: Clip.antiAlias,
        child: BackdropFilter(
          // 第 2 层：模糊 + 增饱和，同时作用在该表面背后的内容。
          filter: ImageFilter.compose(
            outer: ImageFilter.blur(
              sigmaX: material.blur,
              sigmaY: material.blur,
            ),
            inner: ColorFilter.matrix(<double>[
              0.2126 * (1 - material.saturation) + material.saturation,
              0.7152 * (1 - material.saturation),
              0.0722 * (1 - material.saturation),
              0, 0,
              0.2126 * (1 - material.saturation),
              0.7152 * (1 - material.saturation) + material.saturation,
              0.0722 * (1 - material.saturation),
              0, 0,
              0.2126 * (1 - material.saturation),
              0.7152 * (1 - material.saturation),
              0.0722 * (1 - material.saturation) + material.saturation,
              0, 0,
              0, 0, 0, 0, 1, 0,
            ]),
          ),
          child: Stack(
            children: <Widget>[
              // 第 1 层填充：半透明玻璃基底。
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: material.tint ??
                        Colors.white.withValues(alpha: material.opacity),
                    borderRadius: r,
                  ),
                ),
              ),
              // 第 3 层折射：沿边缘的位移高光/暗带（厚度场）。
              if (!reduce && material.refraction > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _RefractionPainter(
                        radius: material.radius,
                        strength: material.refraction,
                        edgeWidth: material.edgeWidth,
                        dispersion: material.dispersion,
                        squircle: material.squircle,
                      ),
                    ),
                  ),
                ),
              // 第 4 层高光：Fresnel 边缘光 + 斜向镜面带。
              if (!reduce && material.rim > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _FresnelPainter(
                        radius: material.radius,
                        intensity: material.rim,
                        specular: material.specular,
                        squircle: material.squircle,
                      ),
                    ),
                  ),
                ),
              Padding(padding: padding, child: child),
            ],
          ),
        ),
      ),
    );

    Widget wrapped = shadowed;
    if (onTap != null) {
      wrapped = Material(
        color: Colors.transparent,
        child: Semantics(
          button: true,
          label: semanticsLabel,
          child: InkWell(borderRadius: r, onTap: onTap, child: shadowed),
        ),
      );
    } else if (semanticsLabel != null) {
      wrapped = Semantics(label: semanticsLabel, child: shadowed);
    }
    return Padding(padding: margin, child: wrapped);
  }
}

/// 第 3 层：折射。沿 squircle 边缘画一圈「内亮外暗」的双环，
/// 模拟光线穿过玻璃厚度场时边缘被推远、中心几乎不变的效果。
/// 亮度按 [LgMath.snellDisplacement] 随边缘深度单调变化。
class _RefractionPainter extends CustomPainter {
  _RefractionPainter({
    required this.radius,
    required this.strength,
    required this.edgeWidth,
    required this.dispersion,
    required this.squircle,
  });

  final double radius;
  final double strength;
  final double edgeWidth;
  final double dispersion;
  final bool squircle;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect box = Offset.zero & size;
    final ShapeBorder border = squircle
        ? _SquircleShape(n: LgMath.squircleExponent)
        : RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));

    // 内环亮：贴着内边缘的一圈高光，宽度随 strength 增长。
    final double innerW = 1.0 + strength * 0.10;
    final Path inner = border.getOuterPath(Offset.zero & size);
    final Paint light = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = innerW
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xCFFFFFFF),
          Color(0x24FFFFFF),
          Color(0x00000000),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawPath(inner, light);

    // 边缘捕获带（edge capture）：沿内边缘一圈更宽的半透明亮带，模拟
    // 参考项目 edgeReach/edgeWidth 处「背景被推远、光线被捕获」的厚度感。
    // 用一条短边比例宽度的柔和渐变描边近似，静态绘制、无逐帧成本。
    final double shortSide = math.min(size.width, size.height);
    final double captureW = math.max(2.0, shortSide * edgeWidth * 0.5);
    canvas.drawPath(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = captureW
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Colors.white.withValues(alpha: 0.14),
            Colors.white.withValues(alpha: 0.02),
            Colors.transparent,
          ],
        ).createShader(box),
    );

    // 色散（dispersion）：RGB 在边缘错位的内外双描边，模拟真实玻璃的
    // 彩色色边。参考项目默认 2px；这里用红/青错位各 dispersion 像素。
    if (dispersion > 0) {
      final Path redPath = border
          .getOuterPath(box)
          .shift(Offset(-dispersion * 0.5, 0));
      canvas.drawPath(
        redPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = const Color(0x33FF6B6B)
          ..blendMode = BlendMode.screen,
      );
      final Path cyanPath = border
          .getOuterPath(box)
          .shift(Offset(dispersion * 0.5, 0));
      canvas.drawPath(
        cyanPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = const Color(0x336BE8FF)
          ..blendMode = BlendMode.screen,
      );
    }

    // 外环暗：微量内缩的暗线，与亮线构成「有厚度的玻璃」。
    final double inset = 0.6 + strength * 0.06;
    final Rect shrunk = Rect.fromLTWH(
      inset,
      inset,
      size.width - 2 * inset,
      size.height - 2 * inset,
    );
    final Path darkPath = squircle
        ? LgSquirclePath.path(shrunk.size).shift(shrunk.topLeft)
        : Path()
          ..addRRect(RRect.fromRectAndRadius(shrunk, Radius.circular(radius)));
    canvas.drawPath(
      darkPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = innerW
        ..color = const Color(0x2A000000)
        ..blendMode = BlendMode.multiply,
    );
  }

  @override
  bool shouldRepaint(_RefractionPainter old) =>
      old.radius != radius ||
      old.strength != strength ||
      old.edgeWidth != edgeWidth ||
      old.dispersion != dispersion ||
      old.squircle != squircle;
}

/// 第 4 层：Fresnel 边缘光 + 镜面高光带。
/// 用渐变模拟掠射边缘反射增强（Schlick 近似的视觉降维）。
class _FresnelPainter extends CustomPainter {
  _FresnelPainter({
    required this.radius,
    required this.intensity,
    required this.specular,
    required this.squircle,
  });

  final double radius;
  final double intensity;
  final double specular;
  final bool squircle;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect box = Offset.zero & size;

    // Fresnel 顶边：白亮高光（f0≈0.04，掠射边最强）。
    final int a = (255 * intensity).clamp(0, 255).toInt();
    canvas.drawPath(
      (squircle
              ? LgSquirclePath.path(size)
              : (Path()..addRRect(RRect.fromRectAndRadius(box, Radius.circular(radius)))))
          .shift(Offset.zero),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            Color.fromARGB((a * 0.9).toInt(), 255, 255, 255),
            Color.fromARGB((a * 0.15).toInt(), 255, 255, 255),
            const Color(0x00000000),
          ],
        ).createShader(box),
    );

    // 环境高光（Ambient Highlight，参考 kyant/AndroidLiquidGlass 的
    // Highlight.Ambient）：顶部一层宽而柔的光晕，模拟环境光从上方罩在玻璃上，
    // 让表面上半部「泛起来」，与底部阴影形成通透的体积感。静态绘制零逐帧成本。
    final int amb = (255 * intensity * 0.5).clamp(0, 255).toInt();
    canvas.drawRect(
      box,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: <Color>[
            Color.fromARGB(amb, 255, 255, 255),
            const Color(0x00000000),
          ],
          stops: const <double>[0.0, 1.0],
        ).createShader(box),
    );

    // 镜面高光：一道斜向掠过的柔光带。
    if (specular > 0) {
      final int s = (255 * specular * 0.7).clamp(0, 255).toInt();
      canvas.drawRect(
        box,
        Paint()
          ..shader = LinearGradient(
            begin: const Alignment(-0.9, -1),
            end: const Alignment(0.4, 1),
            colors: <Color>[
              const Color(0x00000000),
              Color.fromARGB(s, 255, 255, 255),
              const Color(0x00000000),
            ],
            stops: const <double>[0.0, 0.42, 0.72],
          ).createShader(box),
      );
    }
  }

  @override
  bool shouldRepaint(_FresnelPainter old) =>
      old.radius != radius ||
      old.intensity != intensity ||
      old.specular != specular ||
      old.squircle != squircle;
}

/// 让 RoundedRectangleBorder 也能 getOuterPath 的 squircle ShapeBorder。
class _SquircleShape extends ShapeBorder {
  const _SquircleShape({this.n = LgMath.squircleExponent});

  final double n;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      LgSquirclePath.path(rect.size, inset: 1, n: n).shift(rect.topLeft);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      LgSquirclePath.path(rect.size, n: n).shift(rect.topLeft);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => _SquircleShape(n: n);
}
