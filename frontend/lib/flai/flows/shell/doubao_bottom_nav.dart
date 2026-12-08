import 'package:flutter/material.dart';

import '../../../design/dsh_tokens.dart';

/// Muse 式底部导航：5 个图标入口，无文字标签，选中态为高对比圆形。
///
/// 顺序与 Muse 客户端一致：对话 · 动态 · 灵感 · 目标 · 资料库。
/// 具体页面映射到 TGA 现有的真实入口，功能不删：
///   动态 → 概览、灵感 → 应用市场、目标 → 计划、资料库 → 产出。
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

  static const List<({String key, String label, IconData icon})> tabs =
      <({String key, String label, IconData icon})>[
        (key: 'chat', label: '对话', icon: Icons.chat_bubble_outline_rounded),
        (
          key: 'sidebar.overview',
          label: '动态',
          icon: Icons.view_agenda_outlined,
        ),
        (
          key: 'sidebar.appMarket',
          label: '灵感',
          icon: Icons.lightbulb_outline_rounded,
        ),
        (key: 'sidebar.schedule', label: '目标', icon: Icons.check_box_outlined),
        (key: 'sidebar.artifacts', label: '资料库', icon: Icons.grid_view_rounded),
      ];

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
            for (final tab in tabs)
              Expanded(
                child: _NavIcon(
                  key: ValueKey<String>('bottom-nav-${tab.key}'),
                  icon: tab.icon,
                  label: tab.label,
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
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            // Muse AuraFixedNavBarKt 实测：槽高 52 / glyph 24 /
            // 未选中图标 alpha 0.7（§10.5）。选中圆取槽高 52 的直径，
            // 既贴实测又不撑破窄屏的 Expanded 槽位。
            width: DshMuse.navSlotHeight,
            height: DshMuse.navSlotHeight,
            decoration: BoxDecoration(
              color: selected ? c.labelPrimary : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: DshMuse.navGlyph,
              color: selected
                  ? c.bgBase
                  : c.labelPrimary.withValues(
                      alpha: DshMuse.navUnselectedAlpha,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
