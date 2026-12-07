/// 命令面板的选中/过滤模型（纯 Dart，零 flutter 依赖）。
///
/// 语义照抄 `command_palette.dart` 的 `_filteredItems` / `_filteredActions` /
/// `_submitFirst`：查询 trim + 小写；空查询返回全部；label 含 q 或 labelKey
/// 含 q 即命中；可见列表 = 快捷操作在前、导航项在后；回车提交选中项
/// （默认第 0 项 = 旧行为）。方向键夹住两端，不环绕。
///
/// widget 每次 build 用当前 `context.t(labelKey)` 解析值调用 [sync]
/// 同步条目（语言切换时 label 会变）；模型只保留 query 与选中索引状态。
library;

/// 模型侧的一条可见条目：widget 在 build 时把 NavItem / TgaCommandAction
/// 映射进来（label 已由 `context.t(labelKey)` 解析；searchText 保留 labelKey
/// 以便按 key 搜索，与现有 `_filteredItems` 的第二条件一致）。
class CommandPaletteEntry {
  const CommandPaletteEntry({
    required this.key,
    required this.label,
    this.searchText = '',
    this.isAction = false,
  });

  final String key;
  final String label;
  final String searchText;
  final bool isAction;
}

class CommandPaletteModel {
  CommandPaletteModel({
    required List<CommandPaletteEntry> actions,
    required List<CommandPaletteEntry> items,
  })  : _actions = List<CommandPaletteEntry>.unmodifiable(actions),
        _items = List<CommandPaletteEntry>.unmodifiable(items);

  List<CommandPaletteEntry> _actions;
  List<CommandPaletteEntry> _items;

  String _query = '';
  int _selectedIndex = 0;

  String get query => _query;
  int get selectedIndex => _selectedIndex;

  /// 用当前解析值同步条目；只替换条目，保留 query 与选中索引
  /// （选中若越界则夹住到末尾）。
  void sync({
    required List<CommandPaletteEntry> actions,
    required List<CommandPaletteEntry> items,
  }) {
    _actions = List<CommandPaletteEntry>.unmodifiable(actions);
    _items = List<CommandPaletteEntry>.unmodifiable(items);
    final int n = visible.length;
    if (_selectedIndex >= n) {
      _selectedIndex = n == 0 ? 0 : n - 1;
    }
  }

  static bool _matches(CommandPaletteEntry e, String q) {
    if (q.isEmpty) return true;
    final String label = e.label.toLowerCase();
    return label.contains(q) || e.searchText.toLowerCase().contains(q);
  }

  List<CommandPaletteEntry> get visible {
    final String q = _query.trim().toLowerCase();
    return <CommandPaletteEntry>[
      ..._actions.where((e) => _matches(e, q)),
      ..._items.where((e) => _matches(e, q)),
    ];
  }

  CommandPaletteEntry? get selected {
    final List<CommandPaletteEntry> v = visible;
    if (v.isEmpty) return null;
    return v[_selectedIndex.clamp(0, v.length - 1)];
  }

  void setQuery(String q) {
    _query = q;
    _selectedIndex = 0;
  }

  void moveDown() {
    final int n = visible.length;
    if (n == 0) return;
    if (_selectedIndex < n - 1) _selectedIndex++;
  }

  void moveUp() {
    if (_selectedIndex > 0) _selectedIndex--;
  }
}
