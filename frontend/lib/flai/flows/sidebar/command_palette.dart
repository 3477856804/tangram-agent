import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/dsh_tokens.dart';
import '../../../ui/i18n/tga_strings.dart';
import 'sidebar_config.dart';

/// 命令面板里的一条快捷操作（新建会话、设置、桌宠等）。
class TgaCommandAction {
  const TgaCommandAction({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
}

/// 打开命令面板（⌘/Ctrl+K）。以 rakazo 的 CommandMenu 为底：
/// 顶部搜索、分组结果、键盘 Enter 打开第一条、Esc 关闭。
Future<void> showTgaCommandPalette(
  BuildContext context, {
  required List<NavItem> items,
  required ValueChanged<NavItem> onSelect,
  List<TgaCommandAction> actions = const <TgaCommandAction>[],
}) {
  return showDialog<void>(
    context: context,
    barrierColor: DshPalette.of(context).scrim,
    builder: (BuildContext ctx) => TgaCommandPalette(
      items: items,
      onSelect: onSelect,
      actions: actions,
    ),
  );
}

/// 可独立测试的命令面板本体。
class TgaCommandPalette extends StatefulWidget {
  const TgaCommandPalette({
    super.key,
    required this.items,
    required this.onSelect,
    this.actions = const <TgaCommandAction>[],
  });

  final List<NavItem> items;
  final ValueChanged<NavItem> onSelect;
  final List<TgaCommandAction> actions;

  @override
  State<TgaCommandPalette> createState() => _TgaCommandPaletteState();
}

class _TgaCommandPaletteState extends State<TgaCommandPalette> {
  final TextEditingController _controller = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<NavItem> _filteredItems(BuildContext context) {
    final String q = _q.trim().toLowerCase();
    if (q.isEmpty) return widget.items;
    return widget.items.where((NavItem item) {
      final String label = context.t(item.labelKey).toLowerCase();
      return label.contains(q) || item.labelKey.toLowerCase().contains(q);
    }).toList();
  }

  List<TgaCommandAction> _filteredActions() {
    final String q = _q.trim().toLowerCase();
    if (q.isEmpty) return widget.actions;
    return widget.actions
        .where((TgaCommandAction a) => a.label.toLowerCase().contains(q))
        .toList();
  }

  void _openItem(NavItem item) {
    Navigator.of(context).pop();
    widget.onSelect(item);
  }

  void _runAction(TgaCommandAction action) {
    Navigator.of(context).pop();
    action.onTap();
  }

  void _submitFirst(BuildContext context) {
    final List<TgaCommandAction> acts = _filteredActions();
    if (acts.isNotEmpty) {
      _runAction(acts.first);
      return;
    }
    final List<NavItem> items = _filteredItems(context);
    if (items.isNotEmpty) _openItem(items.first);
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final List<TgaCommandAction> actions = _filteredActions();
    final List<NavItem> items = _filteredItems(context);
    final bool empty = actions.isEmpty && items.isEmpty;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 60),
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 560),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.bgLayer1,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: c.borderL2, width: 0.7),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: c.isDark ? 0.45 : 0.18),
                  blurRadius: 32,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: c.bgModule,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(Icons.search_rounded,
                            size: 17, color: c.labelTertiary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const ValueKey<String>('command-search'),
                            controller: _controller,
                            autofocus: true,
                            textInputAction: TextInputAction.go,
                            onChanged: (String v) => setState(() => _q = v),
                            onSubmitted: (_) => _submitFirst(context),
                            style: DshType.s14.copyWith(color: c.labelPrimary),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: '搜索或跳转…',
                              hintStyle: DshType.s14.copyWith(
                                color: c.labelCaption,
                              ),
                            ),
                          ),
                        ),
                        Text(
                          'esc',
                          style: DshType.xxxs11m.copyWith(
                            color: c.labelTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Flexible(
                  child: empty
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(16, 28, 16, 32),
                          child: Text(
                            '没有匹配的功能',
                            style: DshType.xs13.copyWith(
                              color: c.labelTertiary,
                            ),
                          ),
                        )
                      : ListView(
                          key: const ValueKey<String>('command-list'),
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
                          children: <Widget>[
                            if (actions.isNotEmpty)
                              _group(context, c, '快捷操作')
                            else
                              const SizedBox.shrink(),
                            ...actions.map(
                              (TgaCommandAction a) => _row(
                                context,
                                c,
                                icon: a.icon,
                                label: a.label,
                                onTap: () => _runAction(a),
                              ),
                            ),
                            if (items.isNotEmpty) _group(context, c, '全部功能'),
                            ...items.map(
                              (NavItem item) => _row(
                                context,
                                c,
                                icon: item.icon,
                                label: context.t(item.labelKey),
                                onTap: () => _openItem(item),
                              ),
                            ),
                          ],
                        ),
                ),
                Container(
                  height: 0.6,
                  color: c.borderL2,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: Row(
                    children: <Widget>[
                      Text(
                        '回车打开 · ⌘/Ctrl+K 随时唤起',
                        style: DshType.xxxs11m.copyWith(
                          color: c.labelTertiary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '共 ${widget.items.length} 项',
                        style: DshType.xxxs11m.copyWith(
                          color: c.labelCaption,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _group(BuildContext context, DshPalette c, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
      child: Text(
        label,
        style: DshType.xxxs11m.copyWith(
          color: c.labelTertiary,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    DshPalette c, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: c.bgModule,
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 17, color: c.labelSecondary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: DshType.s14.copyWith(color: c.labelPrimary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(Icons.north_east_rounded, size: 14, color: c.labelCaption),
          ],
        ),
      ),
    );
  }
}
