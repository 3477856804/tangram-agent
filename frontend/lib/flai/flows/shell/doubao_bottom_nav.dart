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
            final int index = kMuseTabs.indexWhere(
              (MuseTab t) => t.key == selectedKey,
            );
            final double slot = constraints.maxWidth / count;

            // 选中指示器横向跨出一格（两侧各溢出 4px），
            // 8 个 Tab 时单格仅 ~42px，不加宽宽高比只有 1.09，
            // 看起来就是个圆球；加宽后比例约 2.0，才是长条。
            // 首尾两格向内收，避免溢出玻璃圆角边界。
            const double bleed = 4;
            final double indicatorW = slot + bleed * 2;
            final double rawLeft = index * slot - bleed;
            final double left = rawLeft.clamp(0.0, constraints.maxWidth - indicatorW);
            final double width = index == 0 || index == count - 1
                ? indicatorW - bleed
                : indicatorW;

            return SizedBox(
              height: 56,
              child: Stack(
                children: <Widget>[
                  if (index >= 0)
                    AnimatedPositioned(
                      duration: DshMotion.reduced(context)
                          ? Duration.zero
                          : DshMotion.normal,
                      curve: DshMotion.standard,
                      left: left,
                      top: 16,
                      bottom: 16,
                      width: width,
                      child: DecoratedBox(
                        decoration: TgaGlass.panel(context, radius: 12),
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
