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
        // Muse 基准：画布是纯色（浅色纯白 / 深色纯黑），
        // 不再叠径向渐变，避免把黑底抬成蓝灰、与参考截图产生色差。
        final DshPalette c = DshPalette.of(context);
        return ColoredBox(color: c.bgBase);
      },
    );
  }
}
