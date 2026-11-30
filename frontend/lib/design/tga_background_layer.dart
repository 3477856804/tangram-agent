import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/background_store.dart';
import 'dsh_tokens.dart';
import 'tga_glass.dart';

/// 全局液态玻璃背景层。
///
/// 读取 [BackgroundStore] 当前选择，铺一张官方实拍背景图 + 暗化遮罩 +
/// 增饱和，作为所有毛玻璃卡片的底层纹理。放在页面根 Stack 最下方。
///
/// 用户关闭背景时退回纯色 [DshPalette.bgBase]，保证设置偏好真实生效。
class TgaBackgroundLayer extends StatelessWidget {
  const TgaBackgroundLayer({
    super.key,
    this.darkness,
    this.saturation,
  });

  /// 暗化强度：不传时跟随 [BackgroundStore] 的强度档位；越大背景越暗。
  final double? darkness;
  final double? saturation;

  @override
  Widget build(BuildContext context) {
    return Consumer<BackgroundStore>(
      builder: (BuildContext context, BackgroundStore store, Widget? child) {
        if (!store.enabled) {
          return ColoredBox(color: DshPalette.of(context).bgBase);
        }
        return TgaGlassBackdrop(
          imageProvider: store.imageProvider,
          darkness: darkness ?? store.darkness,
          saturation: saturation ?? store.saturation,
        );
      },
    );
  }
}
