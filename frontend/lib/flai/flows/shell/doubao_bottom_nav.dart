import 'package:flutter/material.dart';

import '../../../design/dsh_motion.dart';
import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';
import '../../../design/tga_glass.dart';

class TgaDoubaoNav extends StatelessWidget {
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

      child: TgaLiquidGlass(
        radius: 32,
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
            final int index = kMuseTabs.indexWhere(
              (MuseTab t) => t.key == selectedKey,
            );
            final double slot = constraints.maxWidth / count;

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
                      top: 16,
                      bottom: 16,
                      width: slot - 8,
                      child: DecoratedBox(
                        decoration: TgaGlass.panel(context, radius: 16),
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

    final IconData icon = selected ? tab.filledIcon : tab.outlineIcon;
    final Color color = selected
        ? c.labelPrimary
        : c.labelPrimary.withValues(alpha: DshMuse.navUnselectedAlpha);
    return Semantics(
      key: ValueKey<String>('bottom-nav-${tab.key}'),
      button: true,
      selected: selected,
      label: tab.label,
      child: DshPressable(
        onTap: onTap,
        haptic: true,
        borderRadius: BorderRadius.circular(24),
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
