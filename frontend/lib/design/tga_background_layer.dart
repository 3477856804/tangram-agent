import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/background_store.dart';
import 'dsh_tokens.dart';

class TgaBackgroundLayer extends StatelessWidget {
  const TgaBackgroundLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<BackgroundStore>(
      builder: (BuildContext context, BackgroundStore store, Widget? child) {
        final DshPalette c = DshPalette.of(context);
        return RepaintBoundary(
          child: ColoredBox(
            // 背景层是整棵玻璃树的透视基底，必须实心：用不透明冷白而非
            // 半透明 c.bgBase，否则「玻璃透出背景」失去承载、露出系统底色。
            color: c.isDark ? const Color(0xFF070A0F) : const Color(0xFFEAF0F8),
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

class _AuraPainter extends CustomPainter {
  _AuraPainter({required this.isDark, this.intensity});

  final bool isDark;

  final int? intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (intensity == null || size.width <= 0 || size.height <= 0) return;

    final int level = intensity!.clamp(0, 2).toInt();
    final double strength = <double>[0.55, 1.0, 1.35][level];
    final double w = size.width;
    final double h = size.height;

    final double base = w < h ? w : h;

    final List<Color> palette = isDark
        ? const <Color>[
            Color(0x241A56C8),
            Color(0x1812487A),
          ]
        : const <Color>[
            Color(0x1A0064D4),
            Color(0x1200489E),
          ];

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
