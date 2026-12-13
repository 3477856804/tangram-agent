import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/dsh_motion.dart';
import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';
import '../../../design/tga_glass.dart';

class TgaDoubaoNav extends StatefulWidget {
  const TgaDoubaoNav({
    super.key,
    required this.selectedKey,
    required this.onSelect,
  });

  final String selectedKey;

  final ValueChanged<String> onSelect;

  static List<({String key, String label, IconData icon})> get tabs => kMuseTabs
      .map((MuseTab t) => (key: t.key, label: t.label, icon: t.outlineIcon))
      .toList(growable: false);

  @override
  State<TgaDoubaoNav> createState() => _TgaDoubaoNavState();
}

class _TgaDoubaoNavState extends State<TgaDoubaoNav>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  /// 滑块当前所在的连续位置（浮点 index），驱动图标缩放/拉扯。
  double _pos = 0;
  double _from = 0;
  double _to = 0;

  int _indexOf(String key) {
    final int i = kMuseTabs.indexWhere((MuseTab t) => t.key == key);
    return i < 0 ? 0 : i;
  }

  @override
  void initState() {
    super.initState();
    _pos = _indexOf(widget.selectedKey).toDouble();
    _from = _pos;
    _to = _pos;
    _ctrl = AnimationController(vsync: this, duration: DshMotion.normal)
      ..addListener(() {
        final double eased = Curves.ease.transform(_ctrl.value);
        final double next = _from + (_to - _from) * eased;
        if (next != _pos) setState(() => _pos = next);
      });
  }

  @override
  void didUpdateWidget(covariant TgaDoubaoNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedKey != widget.selectedKey) {
      _from = _pos;
      _to = _indexOf(widget.selectedKey).toDouble();
      if (DshMotion.reduced(context)) {
        _pos = _to;
      } else {
        _ctrl.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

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
        bottomInset > 0 ? bottomInset * 0.3 : DshSpace.x6,
      ),
      child: TgaLiquidGlass(
        radius: 28,
        blurSigma: 18,
        saturation: 1.5,
        opacity: isDark
            ? TgaGlass.panelOpacityDark
            : TgaGlass.panelOpacityLight,
        borderColor: isDark ? null : c.borderL2,
        padding: const EdgeInsets.symmetric(horizontal: DshSpace.x8),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final int count = kMuseTabs.length;
            final double slot = constraints.maxWidth / count;

            // 玻璃滑块横向跨出一格，随 _pos 连续滑动；首尾由 clamp 收进玻璃圆角内。
            const double bleed = 4;
            final double indicatorW = slot + bleed * 2;
            final double left =
                (_pos * slot - bleed).clamp(0.0, constraints.maxWidth - indicatorW);

            return SizedBox(
              height: 56,
              child: Stack(
                children: <Widget>[
                  Positioned(
                    left: left,
                    top: 13,
                    bottom: 13,
                    width: indicatorW,
                    child: DecoratedBox(
                      decoration: TgaGlass.panel(context, radius: 14),
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      for (int i = 0; i < count; i++)
                        Expanded(
                          child: _NavIcon(
                            tab: kMuseTabs[i],
                            selected: widget.selectedKey == kMuseTabs[i].key,
                            distance: i - _pos,
                            onTap: () => widget.onSelect(kMuseTabs[i].key),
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
    required this.distance,
    required this.onTap,
  });

  final MuseTab tab;
  final bool selected;

  /// 该图标相对滑块的位置（负数=在滑块左侧）。用于缩放与横向拉扯。
  final double distance;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final double d = distance.abs();

    // 越靠近滑块越大：选中处约 1.26 倍，相邻按距离迅速衰减。
    final double scale = 1 + 0.26 * math.exp(-d * d / 0.5);
    // 横向拉扯：滑块附近的图标被轻轻带向滑块方向，经过时形成跟手的灵动感。
    final double dx = distance.clamp(-1.0, 1.0) * 6.0 * math.exp(-d * d / 1.2);

    final IconData icon = selected ? tab.filledIcon : tab.outlineIcon;
    final Color color = selected
        ? c.labelPrimary
        : c.labelPrimary.withValues(alpha: DshMuse.navUnselectedAlpha);

    // 无灰色按压背景、无点击缩放——只由玻璃滑块表现选中态，避免"两个滑块"。
    return Semantics(
      key: ValueKey<String>('bottom-nav-${tab.key}'),
      button: true,
      selected: selected,
      label: tab.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Center(
          child: Transform.translate(
            offset: Offset(dx, 0),
            child: Transform.scale(
              scale: scale,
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
        ),
      ),
    );
  }
}
