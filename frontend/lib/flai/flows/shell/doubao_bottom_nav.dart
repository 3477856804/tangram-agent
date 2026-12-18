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

      double _from = 0;
  double _to = 0;

  int _indexOf(String key) {
    final int i = kMuseTabs.indexWhere((MuseTab t) => t.key == key);
    return i < 0 ? 0 : i;
  }

    double get _pos {
    final double eased = Curves.easeOutBack.transform(_ctrl.value);
    return _from + (_to - _from) * eased;
  }

  @override
  void initState() {
    super.initState();
    final double initial = _indexOf(widget.selectedKey).toDouble();
    _from = initial;
    _to = initial;
        _ctrl = AnimationController(vsync: this, duration: DshMotion.fast, value: 1);
  }

  @override
  void didUpdateWidget(covariant TgaDoubaoNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedKey != widget.selectedKey) {
      _from = _pos;
      _to = _indexOf(widget.selectedKey).toDouble();
      if (DshMotion.reduced(context)) {
        _ctrl.value = 1;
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
        DshSpace.x8,
        0,
        DshSpace.x8,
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
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (BuildContext context, Widget? _) {
            return LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final int count = kMuseTabs.length;
                                                                                const double bleed = 10;
                final double innerW = constraints.maxWidth - bleed * 2;
                final double slot = innerW / count;
                final double indicatorW = slot + bleed * 2;
                                                final double left = (_pos * slot).clamp(
                  0.0,
                  constraints.maxWidth - indicatorW,
                );

                                return SizedBox(
                  height: 60,
                  child: Stack(
                    children: <Widget>[
                      Positioned(
                        left: left,
                        top: 6,
                        bottom: 6,
                        width: indicatorW,
                        child: DecoratedBox(
                          decoration: TgaGlass.panel(context, radius: 20),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: bleed),
                        child: Row(
                          children: <Widget>[
                            for (int i = 0; i < count; i++)
                              Expanded(
                                                                                                child: RepaintBoundary(
                                  child: _NavIcon(
                                    tab: kMuseTabs[i],
                                    selected:
                                        widget.selectedKey == kMuseTabs[i].key,
                                    distance: i - _pos,
                                    onTap: () =>
                                        widget.onSelect(kMuseTabs[i].key),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _NavIcon extends StatefulWidget {
  const _NavIcon({
    required this.tab,
    required this.selected,
    required this.distance,
    required this.onTap,
  });

  final MuseTab tab;
  final bool selected;

    final double distance;
  final VoidCallback onTap;

  @override
  State<_NavIcon> createState() => _NavIconState();
}

class _NavIconState extends State<_NavIcon> {
  bool _focused = false;

  void _activate() {
    HapticFeedback.selectionClick();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final MuseTab tab = widget.tab;
    final bool selected = widget.selected;
    final double distance = widget.distance;
    final DshPalette c = DshPalette.of(context);
    final double d = distance.abs();

        final double scale = 1 + 0.25 * math.exp(-d * d / 0.5);
        final double dx = distance.clamp(-1.0, 1.0) * 7.0 * math.exp(-d * d / 1.2);

    final IconData icon = selected ? tab.filledIcon : tab.outlineIcon;
    final Color color = selected
        ? c.labelPrimary
        : c.labelPrimary.withValues(alpha: DshMuse.navUnselectedAlpha);

        return Semantics(
      key: ValueKey<String>('bottom-nav-${tab.key}'),
      button: true,
      selected: selected,
      label: tab.label,
      child: FocusableActionDetector(
        onShowFocusHighlight: (bool visible) {
          if (_focused != visible) setState(() => _focused = visible);
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _activate,
          child: Center(
            child: AnimatedContainer(
              key: ValueKey<String>('bottom-nav-focus-${tab.key}'),
              width: 48,
              height: 44,
              duration: const Duration(milliseconds: 90),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: _focused
                    ? c.brandPrimary.withValues(alpha: 0.08)
                    : Colors.transparent,
                border: Border.all(
                  color: _focused
                      ? c.brandPrimary.withValues(alpha: 0.55)
                      : Colors.transparent,
                ),
              ),
              child: Transform.translate(
                offset: Offset(dx, 0),
                child: Transform.scale(
                  scale: scale,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 110),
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
        ),
      ),
    );
  }
}
