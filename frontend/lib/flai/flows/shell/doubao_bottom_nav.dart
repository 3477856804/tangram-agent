import 'package:flutter/material.dart';

import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';

/// Muse 式底部导航：7 个固定图标入口，无文字标签。
///
/// 顺序严格对齐 Muse `FixedTab` 枚举（DEX 实测）：
///   对话 · 动态 · 灵感 · 目标 · 连接 · 连接器 · 资料库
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
  static List<({String key, String label, IconData icon})> get tabs =>
      kMuseTabs
          .map(
            (MuseTab t) => (
              key: t.key,
              label: t.label,
              icon: t.outlineIcon,
            ),
          )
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
      child: Container(
        height: 64,
        decoration: BoxDecoration(
          color: c.bgLayer1,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: c.borderL2, width: 0.8),
          boxShadow: isDark
              ? const <BoxShadow>[]
              : dshLayeredShadow(c, blur: 20, lift: 4, alpha: 0.10),
        ),
        padding: const EdgeInsets.symmetric(horizontal: DshSpace.x8),
        child: Row(
          children: <Widget>[
            for (final MuseTab tab in kMuseTabs)
              Expanded(
                child: _NavIcon(
                  key: ValueKey<String>('bottom-nav-${tab.key}'),
                  tab: tab,
                  selected: selectedKey == tab.key,
                  onTap: () => onSelect(tab.key),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavIcon extends StatelessWidget {
  const _NavIcon({
    super.key,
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
