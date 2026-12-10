import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/background_store.dart';
import 'dsh_tokens.dart';

/// 全局液态玻璃背景层。
///
/// Muse / 豆包的画布是近纯色（§10.6 实测 `#FCFCFC` / `#050505`），强调色
/// 只有品牌蓝一个（§10.6 accent）。纯色底上放 BackdropFilter 看不出玻璃，
/// 因此仅在纯色画布上叠加两团**品牌蓝单色系、极低 alpha** 的大面积径向
/// 光晕，专门给上层毛玻璃提供可模糊的层次；视觉上仍近纯色，不带青/紫彩噪。
///
/// 约束：
/// - 不使用任何实拍壁纸（用户明确反对），只用纯 Dart 渐变，零资源依赖。
/// - 静态绘制、单次 CustomPaint + RepaintBoundary，不逐帧动画，避免卡顿。
/// - 单色系、alpha 极低，不与内容抢注意力；三档强度语义保持不变。
class TgaBackgroundLayer extends StatelessWidget {
  const TgaBackgroundLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<BackgroundStore>(
      builder: (BuildContext context, BackgroundStore store, Widget? child) {
        final DshPalette c = DshPalette.of(context);
        return RepaintBoundary(
          child: ColoredBox(
            color: c.bgBase,
            child: CustomPaint(
              painter: _AuraPainter(
                isDark: c.isDark,
                intensity: store.enabled ? store.intensity : null,
              ),
              size: Size.infinite,
            ),
          ),
        );
      },
    );
  }
}

/// 微弱氛围光晕：两团对角分布的品牌蓝径向渐变（近纯色画布上的可模糊层次）。
///
/// 只在主题切换时重绘；静态内容交给 [RepaintBoundary] 缓存到合成层，
/// 上层 BackdropFilter 读取的是已缓存纹理，不产生逐帧开销。
class _AuraPainter extends CustomPainter {
  _AuraPainter({required this.isDark, this.intensity});

  final bool isDark;

  /// null = 用户关闭氛围背景，只保留主题纯色；0/1/2 对应三档强度。
  final int? intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (intensity == null || size.width <= 0 || size.height <= 0) return;
    // 柔和档降低彩晕不透明度，强烈档提升；不增加模糊层或动画。
    final int level = intensity!.clamp(0, 2).toInt();
    final double strength = <double>[0.55, 1.0, 1.35][level];
    final double w = size.width;
    final double h = size.height;
    // 半径取屏幕短边的倍数，保证不同宽高比下光晕比例一致。
    final double base = w < h ? w : h;

    // 两团品牌蓝单色系微晕（近纯色画布，§10.6）。alpha 压到极低：
    // 只需给毛玻璃一点可模糊的层次，不引入青/紫彩噪，视觉保持克制。
    final List<Color> palette = isDark
        ? const <Color>[
            Color(0x241A56C8), // 深靛蓝
            Color(0x1812487A), // 更暗的蓝
          ]
        : const <Color>[
            Color(0x1A0064D4), // 品牌蓝 accent
            Color(0x1200489E), // 更浅的蓝
          ];
    // 对角分布：左上、右下，避免挤在中间。
    const List<Offset> anchors = <Offset>[
      Offset(0.12, 0.06),
      Offset(0.88, 0.92),
    ];
    const List<double> spreads = <double>[0.86, 0.78];

    for (int i = 0; i < palette.length; i++) {
      final Offset anchor = anchors[i];
      final Color color = palette[i].withValues(
        alpha: (palette[i].a * strength).clamp(0.0, 1.0),
      );
      final double radius = base * spreads[i];
      final Paint paint = Paint()
        ..shader =
            RadialGradient(
              colors: <Color>[color, color.withValues(alpha: 0)],
              stops: const <double>[0, 1],
            ).createShader(
              Rect.fromCircle(
                center: Offset(w * anchor.dx, h * anchor.dy),
                radius: radius,
              ),
            );
      canvas.drawCircle(Offset(w * anchor.dx, h * anchor.dy), radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AuraPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.intensity != intensity;
}
