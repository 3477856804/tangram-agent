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
              painter: _AuraPainter(isDark: c.isDark),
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
  _AuraPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final double w = size.width;
    final double h = size.height;
    // 半径取屏幕短边的倍数，保证不同宽高比下光晕比例一致。
    final double base = w < h ? w : h;

    // 浅色：极低 alpha 的冷色晕，叠在近白底上只形成微微的色温起伏。
    // 深色：稍高 alpha 的发光晕，叠在近黑底上模拟灯光漫射。
    final List<({Offset center, double radius, Color color})> blobs = isDark
        ? <({Offset center, double radius, Color color})>[
            (
              center: Offset(w * 0.16, h * 0.08),
              radius: base * 0.72,
              color: const Color(0x2E0A6BFF), // 品牌蓝
            ),
            (
              center: Offset(w * 0.92, h * 0.30),
              radius: base * 0.60,
              color: const Color(0x2414B8A6), // 青
            ),
            (
              center: Offset(w * 0.58, h * 0.96),
              radius: base * 0.78,
              color: const Color(0x1F8B5CF6), // 紫
            ),
          ]
        : <({Offset center, double radius, Color color})>[
            (
              center: Offset(w * 0.14, h * 0.06),
              radius: base * 0.72,
              color: const Color(0x140064D4), // 品牌蓝
            ),
            (
              center: Offset(w * 0.94, h * 0.28),
              radius: base * 0.62,
              color: const Color(0x1000C2B4), // 青
            ),
            (
              center: Offset(w * 0.60, h * 0.98),
              radius: base * 0.80,
              color: const Color(0x108B5CF6), // 紫
            ),
          ];

    for (final blob in blobs) {
      final Paint paint = Paint()
        ..shader =
            RadialGradient(
              colors: <Color>[blob.color, blob.color.withValues(alpha: 0)],
              stops: const <double>[0, 1],
            ).createShader(
              Rect.fromCircle(center: blob.center, radius: blob.radius),
            );
      canvas.drawCircle(blob.center, blob.radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AuraPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
