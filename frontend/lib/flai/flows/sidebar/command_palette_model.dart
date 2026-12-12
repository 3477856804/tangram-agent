
library;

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
