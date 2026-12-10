import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/background_store.dart';
import 'dsh_tokens.dart';

/// 全局液态玻璃背景层。
///
/// Muse / 豆包的玻璃质感 = 柔和彩色氛围底 + 半透明模糊面板。纯色底上放
/// BackdropFilter 是看不出玻璃的（没有可被模糊的纹理），因此这里在纯色
/// 画布上叠加几团极克制、低饱和的大面积径向光晕，专门给上层毛玻璃卡片
/// 提供可模糊、可透色的层次。
///
/// 约束：
/// - 不使用任何实拍壁纸（用户明确反对），只用纯 Dart 渐变，零资源依赖。
/// - 静态绘制、单次 CustomPaint + RepaintBoundary，不逐帧动画，避免卡顿。
/// - 光晕 alpha 很低，浅色/深色各自收敛，不与内容抢注意力。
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

/// 柔和氛围光晕：三团对角分布的径向渐变（品牌蓝 / 青 / 紫）。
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

    // 三团柔和彩晕（品牌蓝 / 青 / 紫）。alpha 刻意比"极淡"再抬一档：
    // 毛玻璃必须有可见的底色纹理才能显出质感，太淡就会退化成纯色。
    final List<Color> palette = isDark
        ? const <Color>[
            Color(0x400A6BFF), // 蓝
            Color(0x3214B8A6), // 青
            Color(0x2E8B5CF6), // 紫
          ]
        : const <Color>[
            Color(0x380064D4),
            Color(0x2E00C2B4),
            Color(0x308B5CF6),
          ];
    // 对角分布：左上、右上、底部，避免三团挤在中间。
    const List<Offset> anchors = <Offset>[
      Offset(0.14, 0.06),
      Offset(0.94, 0.28),
      Offset(0.60, 0.98),
    ];
    const List<double> spreads = <double>[0.82, 0.68, 0.90];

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
