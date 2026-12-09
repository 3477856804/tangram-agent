import 'package:flutter/material.dart';

import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';
import '../../../design/tga_glass.dart';
import '../../../ui/i18n/tga_strings.dart';
import '../sidebar/sidebar_config.dart';

/// Muse 风格「Tab 内容页」—— 底部 7 Tab 里除聊天外的 6 个页面骨架。
///
/// 反编译证据（design-tokens.md §10 / docs/ui-compare §7）：
/// - Muse 每个固定 Tab 是一个同级内容页，不是 push 出来的孤立工具页；
/// - 页面骨架 = 大标题(largeTitle) + 分区 header + 卡片网格/列表
///   （Library = LazyVerticalGrid 2 列；Connectors = 分区 header + 卡片列表）；
/// - Connectors 文案 `c0c` 搜索连接器 / `c10` 精选 / `c0f` 暂无连接器，
///   Ideas `2de` 暂无点子，Goals `ba3` 添加新目标 —— 均来自 strings.xml 实测。
///
/// 设计原则：**结构对齐 Muse，TGA 功能一个不丢**。每组的 TGA 真实入口
/// （由 [museGroupOf] 单一数据源归类）渲染成整齐一致的功能卡片；点击卡片
/// 仍走原有 `_openNavItem` 进入真实页面，侧栏/通话直连不受影响。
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

    return CustomScrollView(
      key: PageStorageKey<String>('muse-tab-${tab.key}'),
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: _PageHeader(tab: tab, count: items.length, onMenu: onMenu),
        ),
        if (items.isEmpty)
          const SliverFillRemaining(hasScrollBody: false, child: _EmptyHint())
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              DshSpace.x16,
              DshSpace.x4,
              DshSpace.x16,
              DshSpace.x32,
            ),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: DshSpace.x12,
                crossAxisSpacing: DshSpace.x12,
                childAspectRatio: 1.28,
              ),
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) => _FeatureCard(
                  item: items[index],
                  onTap: () => onOpen(items[index]),
                ),
                childCount: items.length,
              ),
            ),
          ),
      ],
    );
  }
}

/// 页头：Muse 大标题 + 分区说明。分组说明是 IA 语义，不编造业务数据。
class _PageHeader extends StatelessWidget {
  const _PageHeader({
    required this.tab,
    required this.count,
    required this.onMenu,
  });

  final MuseTab tab;
  final int count;
  final VoidCallback onMenu;

  static const Map<MuseTabGroup, String> _descriptions = <MuseTabGroup, String>{
    MuseTabGroup.feed: '掌握最新动态与态势',
    MuseTabGroup.ideas: '把想法变成作品',
    MuseTabGroup.goals: '规划并执行你的目标',
    MuseTabGroup.connections: '与人和设备保持连接',
    MuseTabGroup.connectors: '连接外部服务与能力',
    MuseTabGroup.library: '整理你的产物与知识',
  };

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.x16,
        DshSpace.x8,
        DshSpace.x20,
        DshSpace.x8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 侧栏入口常驻：会话列表 / 设置 / 搜索从任意 Tab 都能访问。
          Material(
            color: Colors.transparent,
            child: InkWell(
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
          const SizedBox(height: DshSpace.x12),
          Text(
            tab.label,
            style: DshType.largeTitle3.copyWith(color: c.labelPrimary),
          ),
          const SizedBox(height: DshSpace.x4),
          Text(
            _descriptions[tab.group] ?? '',
            style: DshType.footnote13.copyWith(color: c.labelSecondary),
          ),
          const SizedBox(height: DshSpace.x4),
          Text(
            '$count 项功能',
            style: DshType.caption12.copyWith(color: c.labelTertiary),
          ),
        ],
      ),
    );
  }
}

/// Muse 功能卡片：玻璃底 + 彩色图标砖 + 标题 + chevron。
/// 圆角 22 = DshR.auraCard（DEX 实测），图标底 44，对齐 Muse 卡片风格。
class _FeatureCard extends StatelessWidget {
  const _FeatureCard({required this.item, required this.onTap});

  final NavItem item;
  final VoidCallback onTap;

  static const List<Color> _tints = <Color>[
    Color(0xFF0064D4),
    Color(0xFF8B5CF6),
    Color(0xFF14B8A6),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
    Color(0xFF0EA5E9),
  ];

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final Color tint = _tints[item.icon.hashCode % _tints.length];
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
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: c.isDark ? 0.26 : 0.14),
                  borderRadius: BorderRadius.circular(DshR.lg),
                ),
                alignment: Alignment.center,
                child: Icon(item.icon, size: 24, color: tint),
              ),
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

/// 空态：对齐 Muse strings.xml `c0f`/`2de` 的空列表语义（不编造数据）。
class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.inbox_outlined, size: 48, color: c.labelCaption),
          const SizedBox(height: DshSpace.x12),
          Text('暂无内容', style: DshType.body17.copyWith(color: c.labelSecondary)),
        ],
      ),
    );
  }
}
