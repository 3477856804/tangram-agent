import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';
import '../../../design/tga_glass.dart';
import '../../../ui/i18n/tga_strings.dart';
import '../sidebar/sidebar_config.dart';

/// Muse 风格「Tab 内容页」—— 底部 7 Tab 里除聊天外的 6 个页面。
///
/// 反编译证据（design-tokens.md §10 / docs/ui-compare §7）：
/// - Muse 每个固定 Tab 是同级内容页，不是 push 出来的孤立工具页；
/// - 页面骨架按 Tab 分化：**只有 Library 是 2 列 LazyVerticalGrid**，
///   Feed / Ideas / Goals / Connections / Connectors 是单列内容流/卡片列表；
/// - 导航强调色是唯一的 `#0064D4`（§10.6），图标砖用克制单色而非六色彩虹；
/// - 空列表文案来自 strings.xml 实测（`c0f` 暂无连接器 / `2de` 暂无点子）。
///
/// 设计原则：**结构对齐 Muse，TGA 功能一个不丢**。每组真实入口由
/// [museGroupOf] 单一数据源归类后渲染；点击仍走原 `_openNavItem` 进真实页。
class MuseTabPage extends StatelessWidget {
  const MuseTabPage({
    super.key,
    required this.tab,
    required this.navItems,
    required this.onOpen,
    required this.onMenu,
  });

  final MuseTab tab;

  /// 全部 TGA 真实入口；本页只显示归属 [tab.group] 的那些。
  final List<NavItem> navItems;

  /// 点击功能卡片的回调（由外层走 _openNavItem 进真实页）。
  final ValueChanged<NavItem> onOpen;

  /// 打开侧栏抽屉（会话列表 / 设置 / 搜索仍可从任意 Tab 访问）。
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final List<NavItem> items = navItems
        .where((NavItem item) => museGroupOf(item.labelKey) == tab.group)
        .toList(growable: false);

    // Muse 实测：Library = 2 列网格；其余 5 个 Tab = 单列内容流。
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
          // 上下内边距 28 + 图标 44 + 间距 12 + 实际标题高度。
          // 保留原卡片的最小高度，普通字体下视觉基本不变。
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
                  hasScrollBody: false, child: _EmptyHint(tab: tab))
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
                          'muse-feature-${items[index].labelKey}'),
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
                            'muse-feature-${items[index].labelKey}'),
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

/// 页头：Muse 大标题 + 常驻侧栏入口。
/// 不写自创描述、不显示「N 项功能」计数 —— Muse 内容页没有这类开发者视角噪声。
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
          // 侧栏入口常驻：会话列表 / 设置 / 搜索从任意 Tab 都能访问。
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
                  decoration: TgaGlass.surface(
                    context: context,
                    radius: 20,
                    opacity: c.isDark ? 0.10 : 0.45,
                    borderColor: c.isDark ? null : c.borderL2,
                  ),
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

/// Muse 图标砖：强调蓝单色（§10.6 唯一 accent）+ 淡底，圆角 14。
/// 每个入口共用同一克制配色，取代此前 `hashCode % 6` 的六色彩虹。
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

/// Library 网格卡片：玻璃底 + 图标砖 + 标题 + chevron（圆角 22 = auraCard）。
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
          decoration: TgaGlass.surface(
            context: context,
            radius: DshR.auraCard,
            opacity: c.isDark ? 0.10 : 0.50,
            borderColor: c.isDark ? null : c.borderL2,
          ),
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

/// 其余 5 个 Tab 的单列内容行：玻璃卡片 + 图标砖 + 标题 + chevron。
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
          decoration: TgaGlass.surface(
            context: context,
            radius: DshR.auraCard,
            opacity: c.isDark ? 0.10 : 0.50,
            borderColor: c.isDark ? null : c.borderL2,
          ),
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

/// 空态：对齐 Muse strings.xml `c0f`/`2de` 的实测文案，按 Tab 分组取词。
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
