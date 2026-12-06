import 'package:flutter/material.dart';

import '../../../design/dsh_tokens.dart';

/// 豆包式底部导航：5 个主入口，图标在上、短标签在下，选中用墨色。
/// 侧栏因此只保留会话历史与搜索，不再承担功能导航。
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

  static const List<({String key, String label, IconData icon})>
  tabs = <({String key, String label, IconData icon})>[
    (key: 'chat', label: '对话', icon: Icons.chat_bubble_outline_rounded),
    (key: 'sidebar.store', label: '模型库', icon: Icons.grid_view_rounded),
    (key: 'sidebar.knowledge', label: '知识库', icon: Icons.menu_book_outlined),
    (key: 'sidebar.workflow', label: '工作流', icon: Icons.account_tree_outlined),
    (key: 'sidebar.pages', label: '页面', icon: Icons.layers_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final double bottomInset = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(top: BorderSide(color: c.borderL2, width: 0.6)),
      ),
      padding: EdgeInsets.only(
        bottom: bottomInset > 0 ? bottomInset * 0.55 : 0,
      ),
      child: SizedBox(
        height: 58,
        child: Row(
          children: <Widget>[
            for (final tab in tabs)
              Expanded(
                child: _Tab(
                  label: tab.label,
                  icon: tab.icon,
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

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final Color color = selected ? c.labelPrimary : c.labelTertiary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 21, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              style: DshType.xxxs11m.copyWith(
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
