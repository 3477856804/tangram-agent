import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/background_store.dart';
import 'dsh_tokens.dart';

/// 全局液态玻璃底色。
///
/// 按用户反馈去掉内置实拍壁纸：纯色底 + 同色系极弱径向提亮，既不会和
/// 内容抢注意力，又能让毛玻璃卡片在色彩过渡上显出层次。颜色随深浅色
/// 主题切换，不使用任何图片资源。
class TgaBackgroundLayer extends StatelessWidget {
  const TgaBackgroundLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<BackgroundStore>(
      builder: (BuildContext context, BackgroundStore store, Widget? child) {
        final DshPalette c = DshPalette.of(context);
        if (!store.enabled) return ColoredBox(color: c.bgBase);
        // 深色：近黑蓝；浅色：雾白蓝。差异很小，仍是「纯色感」。
        final Color base = c.isDark
            ? const Color(0xFF0D1117)
            : const Color(0xFFF1F4F8);
        final Color lift = c.isDark
            ? const Color(0xFF17202E)
            : const Color(0xFFE3E9F2);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.55, -0.75),
              radius: 1.35,
              colors: <Color>[lift, base],
              stops: const <double>[0.0, 0.72],
            ),
          ),
        );
      },
    );
  }
}
