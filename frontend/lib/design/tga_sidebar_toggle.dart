import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dsh_tokens.dart';
import 'tga_glass_controls.dart';

/// 固定在应用窗口左上角的侧栏开关浮层。
///
/// 位置使用绝对坐标（安全区 + 固定间距），与侧栏展开/收起状态无关，
/// 因此点击区域始终不移动。二级页面覆盖主页时由 [visible] 控制隐藏。
///
/// 无障碍：保留 button 语义与动态标签（打开/收起侧栏）；点击按键走原生
/// Semantics/InkWell 焦点路径，不拦截全局 ⌘K 快捷键。
class TgaSidebarToggleOverlay extends StatelessWidget {
  const TgaSidebarToggleOverlay({
    super.key,
    required this.drawerOpen,
    required this.visible,
    required this.onToggle,
  });

  final bool drawerOpen;
  final bool visible;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    final String label = drawerOpen ? '收起侧栏' : '打开侧栏';

    return Positioned(
      // 与两个页面原 header 的左上角开关对齐（水平 16、垂直安全区 + 8）。
      left: DshDs.gap16,
      top: padding.top + DshDs.gap8,
      child: Semantics(
        button: true,
        label: label,
        tooltip: label,
        child: TgaGlassIconButton(
          icon: drawerOpen ? Icons.close_rounded : Icons.menu_rounded,
          tooltip: label,
          semanticLabel: label,
          size: DshDs.minTap,
          iconSize: DshDs.iconGlyph,
          onTap: onToggle,
        ),
      ),
    );
  }
}
