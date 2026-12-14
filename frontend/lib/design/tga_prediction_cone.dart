import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dsh_tokens.dart';

/// 预测锥几何判定：判断点 [point] 是否落在由
/// [origin]（鼠标刚才的位置）与子菜单近侧边缘两个角 [edgeA]、[edgeB]
/// 构成的三角形内。
///
/// 采用叉积同号法：点在三角形内当且仅当三条边的叉积符号一致（含边界）。
/// 边界视为“在锥内”，保证鼠标刚好贴着边缘移动时不会抖动切换。
bool tgaPointInPredictionCone({
  required Offset point,
  required Offset origin,
  required Offset edgeA,
  required Offset edgeB,
}) {
  double cross(Offset a, Offset b, Offset c) =>
      (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);

  final double d1 = cross(origin, edgeA, point);
  final double d2 = cross(edgeA, edgeB, point);
  final double d3 = cross(edgeB, origin, point);

  final bool hasNegative = d1 < 0 || d2 < 0 || d3 < 0;
  final bool hasPositive = d1 > 0 || d2 > 0 || d3 > 0;
  return !(hasNegative && hasPositive);
}

/// 子菜单动作项。
class TgaConeAction {
  const TgaConeAction({
    required this.label,
    this.icon,
    this.destructive = false,
    this.enabled = true,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool destructive;
  final bool enabled;
  final VoidCallback? onTap;
}

/// 菜单栏父项。[children] 非空时该项为“悬停展开子菜单”，
/// 否则点击直接执行 [onTap]。
class TgaConeEntry {
  const TgaConeEntry({
    required this.label,
    this.icon,
    this.children = const <TgaConeAction>[],
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final List<TgaConeAction> children;
  final VoidCallback? onTap;
}

/// 带预测锥的悬停子菜单菜单栏。
///
/// 行为（仅针对鼠标悬停）：
/// - 子菜单打开后，以“鼠标在父项上的最后位置”为顶点、以子菜单近侧边缘
///   两个角为另两顶点构成预测锥；
/// - 鼠标在锥内：保持当前子菜单打开，不切换沿途其他父项；
/// - 鼠标移出锥：立即切换到当前所在的父项；
/// - 鼠标停在锥内超过 300ms：按最后指针位置切换（防止误停在锥内被卡住）。
///
/// 键盘（← → 切父项、↑ ↓ 切子项、Enter 激活、Esc 关闭）与触控（点按切换）
/// 走独立路径，不经过预测锥判定。
class TgaPredictionConeMenu extends StatefulWidget {
  const TgaPredictionConeMenu({
    super.key,
    required this.entries,
    this.height = DshDs.s40,
    this.submenuWidth = 220,
    this.onOpenChanged,
  });

  final List<TgaConeEntry> entries;
  final double height;
  final double submenuWidth;
  final ValueChanged<int?>? onOpenChanged;

  @override
  State<TgaPredictionConeMenu> createState() => _TgaPredictionConeMenuState();
}

class _TgaPredictionConeMenuState extends State<TgaPredictionConeMenu> {
  int? _open;
  int _focusChild = -1;
  Offset? _coneOrigin;
  Offset? _lastPointer;
  Timer? _coneTimer;
  final GlobalKey _barKey = GlobalKey();
  late final List<GlobalKey> _itemKeys;

  static const Duration _coneGrace = Duration(milliseconds: 300);

  @override
  void initState() {
    super.initState();
    _itemKeys = List<GlobalKey>.generate(
      widget.entries.length,
      (int _) => GlobalKey(),
    );
  }

  @override
  void didUpdateWidget(covariant TgaPredictionConeMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entries.length != widget.entries.length) {
      _itemKeys = List<GlobalKey>.generate(
        widget.entries.length,
        (int _) => GlobalKey(),
      );
      _cancelCone();
      _open = null;
    }
  }

  @override
  void dispose() {
    _coneTimer?.cancel();
    super.dispose();
  }

  // ── 几何测量 ────────────────────────────────────────────────
  Rect? _itemRect(int index) {
    if (index < 0 || index >= _itemKeys.length) return null;
    final RenderBox? box =
        _itemKeys[index].currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Offset get _barOrigin {
    final RenderBox? box =
        _barKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.localToGlobal(Offset.zero) ?? Offset.zero;
  }

  /// 子菜单在全局坐标中的矩形。近侧边缘为左边线（左上角、左下角）。
  Rect? _submenuRect(int index) {
    final Rect? item = _itemRect(index);
    if (item == null) return null;
    final int count = widget.entries[index].children.length;
    final double height = count * DshDs.s40 + DshDs.gap8;
    final Size screen = MediaQuery.sizeOf(context);
    double left = item.left;
    if (left + widget.submenuWidth > screen.width - DshDs.gap8) {
      left = screen.width - widget.submenuWidth - DshDs.gap8;
    }
    if (left < DshDs.gap8) left = DshDs.gap8;
    double top = item.bottom;
    if (top + height > screen.height - DshDs.gap8) {
      top = (item.top - height - DshDs.gap8).clamp(
        DshDs.gap8,
        screen.height - height - DshDs.gap8 > DshDs.gap8
            ? screen.height - height - DshDs.gap8
            : DshDs.gap8,
      );
    }
    return Rect.fromLTWH(left, top, widget.submenuWidth, height);
  }

  int? _indexOfPoint(Offset point) {
    for (int i = 0; i < widget.entries.length; i++) {
      final Rect? rect = _itemRect(i);
      if (rect != null && rect.contains(point)) return i;
    }
    return null;
  }

  // ── 锥状态机 ────────────────────────────────────────────────
  void _cancelCone() {
    _coneTimer?.cancel();
    _coneTimer = null;
    _coneOrigin = null;
  }

  void _setOpen(int? index) {
    if (_open == index) return;
    if (!mounted) return;
    setState(() {
      _open = index;
      _focusChild = -1;
    });
    widget.onOpenChanged?.call(index);
  }

  void _openAt(int index) {
    _cancelCone();
    _lastPointer = null;
    _setOpen(widget.entries[index].children.isEmpty ? null : index);
  }

  /// 鼠标悬停处理（仅鼠标路径）。
  void _onHover(int index, Offset globalPoint) {
    _lastPointer = globalPoint;
    final int? open = _open;

    if (open == null) {
      // 尚无子菜单打开：hover 直接展开有子项的父项
      if (widget.entries[index].children.isNotEmpty) {
        _setOpen(index);
        _coneOrigin = globalPoint; // 记录“刚才的位置”作为锥顶点
      }
      return;
    }

    if (open == index) {
      // 鼠标仍在已打开的父项上：持续刷新锥顶点
      _coneOrigin = globalPoint;
      _coneTimer?.cancel();
      _coneTimer = null;
      return;
    }

    // 子菜单已打开，鼠标移到了别的父项上：先做预测锥判定
    if (_coneOrigin != null) {
      final Rect? submenu = _submenuRect(open);
      if (submenu != null) {
        final bool inCone = tgaPointInPredictionCone(
          point: globalPoint,
          origin: _coneOrigin!,
          edgeA: Offset(submenu.left, submenu.top),
          edgeB: Offset(submenu.left, submenu.bottom),
        );
        if (inCone) {
          // 正朝子菜单移动：保持打开，重置 300ms 停留计时
          _coneTimer?.cancel();
          _coneTimer = Timer(_coneGrace, _onConeTimeout);
          return;
        }
      }
    }

    // 移出锥：立即切换
    _openAt(index);
  }

  void _onConeTimeout() {
    if (!mounted) return;
    final Offset? pointer = _lastPointer;
    _cancelCone();
    if (pointer == null) {
      _setOpen(null);
      return;
    }
    final int? target = _indexOfPoint(pointer);
    if (target == null || widget.entries[target].children.isEmpty) {
      _setOpen(null);
    } else {
      _setOpen(target);
    }
  }

  // ── 键盘路径（不经预测锥） ───────────────────────────────────
  void _moveParent(int delta) {
    _cancelCone();
    final int current = _open ?? -1;
    int next = current + delta;
    if (next < 0) next = widget.entries.length - 1;
    if (next >= widget.entries.length) next = 0;
    _setOpen(widget.entries[next].children.isEmpty ? null : next);
  }

  void _moveChild(int delta) {
    final int? open = _open;
    if (open == null) return;
    final int count = widget.entries[open].children.length;
    if (count == 0) return;
    if (!mounted) return;
    setState(() {
      _focusChild = (_focusChild + delta) % count;
    });
  }

  void _activateFocused() {
    final int? open = _open;
    if (open == null) return;
    final List<TgaConeAction> children = widget.entries[open].children;
    if (children.isEmpty) return;
    final int i = _focusChild < 0 ? 0 : _focusChild;
    if (i >= children.length) return;
    final TgaConeAction action = children[i];
    if (!action.enabled) return;
    _cancelCone();
    _setOpen(null);
    action.onTap?.call();
  }

  void _onKey(FocusNode node, Set<LogicalKeyboardKey> keys) {
    if (keys.contains(LogicalKeyboardKey.arrowLeft)) {
      _moveParent(-1);
    } else if (keys.contains(LogicalKeyboardKey.arrowRight)) {
      _moveParent(1);
    } else if (keys.contains(LogicalKeyboardKey.arrowDown)) {
      _moveChild(1);
    } else if (keys.contains(LogicalKeyboardKey.arrowUp)) {
      _moveChild(-1);
    } else if (keys.contains(LogicalKeyboardKey.enter) ||
        keys.contains(LogicalKeyboardKey.space)) {
      _activateFocused();
    }
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette palette = DshPalette.of(context);
    final Offset origin = _barOrigin;

    return Focus(
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          _onKey(node, <LogicalKeyboardKey>{event.logicalKey});
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        key: _barKey,
        clipBehavior: Clip.none,
        children: <Widget>[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int i = 0; i < widget.entries.length; i++)
                _buildParent(context, palette, i),
            ],
          ),
          if (_open != null) _buildSubmenu(context, palette, _open!, origin),
        ],
      ),
    );
  }

  Widget _buildParent(BuildContext context, DshPalette palette, int index) {
    final TgaConeEntry entry = widget.entries[index];
    final bool active = _open == index;
    return MouseRegion(
      key: _itemKeys[index],
      onHover: (PointerHoverEvent event) {
        final RenderBox? box = _itemKeys[index].currentContext?.findRenderObject()
            as RenderBox?;
        if (box == null || !box.hasSize) return;
        _onHover(index, box.localToGlobal(event.localPosition));
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openAt(index),
        child: Container(
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: DshDs.gap12),
          decoration: BoxDecoration(
            color: active ? palette.hoverSolid : Colors.transparent,
            borderRadius: BorderRadius.circular(DshR.sm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (entry.icon != null) ...<Widget>[
                Icon(entry.icon, size: DshDs.iconGlyph, color: palette.labelSecondary),
                const SizedBox(width: DshDs.gap8),
              ],
              Text(entry.label, style: DshType.s14.copyWith(color: palette.labelPrimary)),
              const SizedBox(width: DshDs.gap4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: DshDs.iconGlyph,
                color: palette.labelTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubmenu(
    BuildContext context,
    DshPalette palette,
    int index,
    Offset barOrigin,
  ) {
    final Rect? submenu = _submenuRect(index);
    if (submenu == null) return const SizedBox.shrink();
    final List<TgaConeAction> actions = widget.entries[index].children;

    return Positioned(
      left: submenu.left - barOrigin.dx,
      top: submenu.top - barOrigin.dy,
      width: widget.submenuWidth,
      child: MouseRegion(
        onEnter: (_) {
          // 进入子菜单区域：取消锥计时，避免停留计时误切换
          _coneTimer?.cancel();
          _coneTimer = null;
        },
        child: Material(
          color: Colors.transparent,
          child: Container(
            decoration: BoxDecoration(
              color: palette.menuFill,
              borderRadius: BorderRadius.circular(DshR.md),
              border: Border.all(color: palette.borderL2, width: 0.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < actions.length; i++)
                  _buildAction(context, palette, actions[i], i),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAction(
    BuildContext context,
    DshPalette palette,
    TgaConeAction action,
    int index,
  ) {
    final bool focused = _focusChild == index;
    final Color textColor = action.destructive
        ? palette.error
        : palette.labelPrimary;
    return InkWell(
      onTap: action.enabled
          ? () {
              _cancelCone();
              _setOpen(null);
              action.onTap?.call();
            }
          : null,
      child: Container(
        height: DshDs.s40,
        color: focused ? palette.hoverSolid : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: DshDs.gap12),
        child: Row(
          children: <Widget>[
            if (action.icon != null) ...<Widget>[
              Icon(
                action.icon,
                size: DshDs.iconGlyph,
                color: action.destructive ? palette.error : palette.labelSecondary,
              ),
              const SizedBox(width: DshDs.gap12),
            ],
            Expanded(
              child: Text(
                action.label,
                style: DshType.s14.copyWith(
                  color: action.enabled ? textColor : palette.labelDimmed,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
