import 'package:flutter/material.dart';

import '../../../design/dsh_motion.dart';
import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';
import '../../../design/tga_glass.dart';

/// Muse 式底部导航：7 个固定图标入口，无文字标签。
///
/// 顺序严格对齐 Muse `FixedTab` 枚举（DEX 实测）：
///   聊天 · 动态 · 点子 · 目标 · 网络 · 连接器 · 资源库
/// （strings.xml 实测中文，非英文直译；见 muse_ia.dart）
/// 选中态用 filled 图标（alpha 1.0），未选中用 outline 图标（alpha 0.7），
/// 与 Muse `selectedIconRes/unselectedIconRes` + `1.0f/0.7f` 一致。
/// 每个 Tab 映射到 TGA 真实入口，功能不删。
class TgaDoubaoNav extends StatelessWidget {
  const TgaDoubaoNav({
    super.key,
    required this.selectedKey,
    required this.onSelect,
  });

  /// 当前选中的导航 key；对话页用 'chat'。
  final String selectedKey;

  /// 点击回调：'chat' 或 sidebar.* 的 key。
  final ValueChanged<String> onSelect;

  /// 兼容旧代码/测试对静态 tabs 的引用：key/label/icon 三元组。
  /// 图标取 outline（未选中态默认外观）。
  static List<({String key, String label, IconData icon})> get tabs => kMuseTabs
      .map((MuseTab t) => (key: t.key, label: t.label, icon: t.outlineIcon))
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final bool isDark = c.isDark;
    final double bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        DshSpace.x16,
        0,
        DshSpace.x16,
        bottomInset > 0 ? bottomInset * 0.35 : DshSpace.x8,
      ),
      // 玻璃底栏：真 BackdropFilter + 内高光 + 折射描边，浮在氛围光晕之上。
      // 圆角 32 = 高度 64 的胶囊，选中/未选中图标语义保持不变。
      child: TgaLiquidGlass(
        radius: 32,
        blurSigma: 18,
        saturation: 1.5,
        // 全局统一玻璃基准（与顶栏/卡片/输入框一致）；底栏是顶层面板，
        // 保留真 BackdropFilter，仅填充与描边观感对齐同一配方。
        opacity: isDark
            ? TgaGlass.panelOpacityDark
            : TgaGlass.panelOpacityLight,
        borderColor: isDark ? null : c.borderL2,
        padding: const EdgeInsets.symmetric(horizontal: DshSpace.x8),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final int count = kMuseTabs.length;
            final int index = kMuseTabs.indexWhere(
              (MuseTab t) => t.key == selectedKey,
            );
            final double slot = constraints.maxWidth / count;
            // 玻璃跟随指示器：选中态是一枚随 Tab 滑动的玻璃胶囊，
            // 与顶栏/卡片同款发丝边 + 内高光，切换时平滑跟随（开源玻璃底栏观感）。
            return SizedBox(
              height: 64,
              child: Stack(
                children: <Widget>[
                  if (index >= 0)
                    AnimatedPositioned(
                      duration: DshMotion.reduced(context)
                          ? Duration.zero
                          : DshMotion.normal,
                      curve: DshMotion.standard,
                      left: index * slot + 4,
                      top: 6,
                      bottom: 6,
                      width: slot - 8,
                      child: DecoratedBox(
                        decoration: TgaGlass.panel(context, radius: 22),
                      ),
                    ),
                  Row(
                    children: <Widget>[
                      for (final MuseTab tab in kMuseTabs)
                        Expanded(
                          child: _NavIcon(
                            tab: tab,
                            selected: selectedKey == tab.key,
                            onTap: () => onSelect(tab.key),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NavIcon extends StatelessWidget {
  const _NavIcon({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final MuseTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    // Muse AuraFixedNavBarKt 实测：glyph 24 / 未选中 alpha 0.7（§10.5）。
    // filled 图标表选中、outline 图标表未选中，切换有 160ms 过渡。
    final IconData icon = selected ? tab.filledIcon : tab.outlineIcon;
    final Color color = selected
        ? c.labelPrimary
        : c.labelPrimary.withValues(alpha: DshMuse.navUnselectedAlpha);
    return Semantics(
      key: ValueKey<String>('bottom-nav-${tab.key}'),
      button: true,
      selected: selected,
      label: tab.label,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            switchInCurve: Curves.easeOutCubic,
            transitionBuilder: (Widget child, Animation<double> a) =>
                ScaleTransition(scale: a, child: child),
            child: Icon(
              icon,
              key: ValueKey<bool>(selected),
              size: DshMuse.navGlyph,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}
