import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';
import '../../../design/tga_glass.dart';
import '../../../ui/i18n/tga_strings.dart';
import '../sidebar/sidebar_config.dart';

class MuseTabPage extends StatelessWidget {
  const MuseTabPage({
    super.key,
    required this.tab,
    required this.navItems,
    required this.onOpen,
    required this.onMenu,
  });

  final MuseTab tab;

  final List<NavItem> navItems;

  final ValueChanged<NavItem> onOpen;

  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final List<NavItem> items = navItems
        .where((NavItem item) => museGroupOf(item.labelKey) == tab.group)
        .toList(growable: false);

    final bool grid = tab.group == MuseTabGroup.library;
    const double horizontalPadding = DshSpace.x16 * 2;
    const double gridSpacing = DshSpace.x12;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double cardWidth = math.max(
          0,
          (constraints.maxWidth - horizontalPadding - gridSpacing) / 2,
        );
        final TextScaler textScaler = MediaQuery.textScalerOf(context);
        final TextStyle titleStyle = DshType.subheadline15.copyWith(
          fontWeight: FontWeight.w600,
        );
        double gridHeight = 132;
        for (final NavItem item in items) {
          final TextPainter painter = TextPainter(
            text: TextSpan(text: context.t(item.labelKey), style: titleStyle),
            textDirection: Directionality.of(context),
            textScaler: textScaler,
            maxLines: 2,
          )..layout(maxWidth: math.max(0, cardWidth - 48));

          gridHeight = math.max(gridHeight, 84 + painter.height + 2);
          painter.dispose();
        }

        return CustomScrollView(
          key: PageStorageKey<String>('muse-tab-${tab.key}'),
          slivers: <Widget>[
            SliverToBoxAdapter(
              child: _PageHeader(tab: tab, onMenu: onMenu),
            ),
            if (items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyHint(tab: tab),
              )
            else if (grid)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  DshSpace.x16,
                  DshSpace.x4,
                  DshSpace.x16,
                  DshSpace.x32,
                ),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: DshSpace.x12,
                    crossAxisSpacing: DshSpace.x12,
                    mainAxisExtent: gridHeight,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (BuildContext context, int index) => _FeatureCard(
                      key: ValueKey<String>(
                        'muse-feature-${items[index].labelKey}',
                      ),
                      item: items[index],
                      onTap: () => onOpen(items[index]),
                    ),
                    childCount: items.length,
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  DshSpace.x16,
                  DshSpace.x4,
                  DshSpace.x16,
                  DshSpace.x32,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (BuildContext context, int index) => Padding(
                      padding: const EdgeInsets.only(bottom: DshSpace.x10),
                      child: _FeatureRow(
                        key: ValueKey<String>(
                          'muse-feature-${items[index].labelKey}',
                        ),
                        item: items[index],
                        onTap: () => onOpen(items[index]),
                      ),
                    ),
                    childCount: items.length,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.tab, required this.onMenu});

  final MuseTab tab;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.x16,
        DshSpace.x8,
        DshSpace.x20,
        DshSpace.x12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[

          Material(
            color: Colors.transparent,
            child: Semantics(
              button: true,
              label: '打开侧栏',
              child: InkWell(
                key: const ValueKey<String>('muse-open-sidebar'),
                onTap: onMenu,
                borderRadius: BorderRadius.circular(DshR.lg),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: TgaGlass.panel(context, radius: 20),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.menu_rounded,
                    size: 20,
                    color: c.labelPrimary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: DshSpace.x12),
          Text(
            tab.label,
            style: DshType.largeTitle3.copyWith(color: c.labelPrimary),
          ),
        ],
      ),
    );
  }
}

Widget _iconTile(BuildContext context, IconData icon) {
  final DshPalette c = DshPalette.of(context);
  return Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      color: c.brandDimmed,
      borderRadius: BorderRadius.circular(DshR.lg),
    ),
    alignment: Alignment.center,
    child: Icon(icon, size: 24, color: c.brandPrimary),
  );
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({super.key, required this.item, required this.onTap});

  final NavItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(DshR.auraCard),
        child: Container(
          decoration: TgaGlass.panel(context, radius: DshR.auraCard),
          padding: const EdgeInsets.all(DshSpace.x14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _iconTile(context, item.icon),
              const Spacer(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      context.t(item.labelKey),
                      style: DshType.subheadline15.copyWith(
                        color: c.labelPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: DshSpace.x4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: c.labelTertiary,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({super.key, required this.item, required this.onTap});

  final NavItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(DshR.auraCard),
        child: Container(
          decoration: TgaGlass.panel(context, radius: DshR.auraCard),
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.x14,
            vertical: DshSpace.x12,
          ),
          child: Row(
            children: <Widget>[
              _iconTile(context, item.icon),
              const SizedBox(width: DshSpace.x14),
              Expanded(
                child: Text(
                  context.t(item.labelKey),
                  style: DshType.subheadline15.copyWith(
                    color: c.labelPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: DshSpace.x4),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: c.labelTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.tab});

  final MuseTab tab;

  static const Map<MuseTabGroup, ({String labelKey, String zh})>
  _hints = <MuseTabGroup, ({String labelKey, String zh})>{
    MuseTabGroup.feed: (labelKey: 'muse.empty.feed', zh: '暂无动态'),
    MuseTabGroup.ideas: (labelKey: 'muse.empty.ideas', zh: '暂无点子'),
    MuseTabGroup.goals: (labelKey: 'muse.empty.goals', zh: '暂无目标'),
    MuseTabGroup.connections: (labelKey: 'muse.empty.connections', zh: '暂无网络'),
    MuseTabGroup.connectors: (labelKey: 'muse.empty.connectors', zh: '暂无连接器'),
    MuseTabGroup.library: (labelKey: 'muse.empty.library', zh: '暂无资源'),
  };

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final ({String labelKey, String zh}) hint =
        _hints[tab.group] ?? (labelKey: 'muse.empty.generic', zh: '暂无内容');
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.inbox_outlined, size: 48, color: c.labelCaption),
          const SizedBox(height: DshSpace.x12),
          Text(
            context.t(hint.labelKey, zh: hint.zh),
            style: DshType.body17.copyWith(color: c.labelSecondary),
          ),
        ],
      ),
    );
  }
}
