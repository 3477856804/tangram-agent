import 'package:flutter/material.dart';

/// Muse（反编译目标 App）信息架构的单一数据源。
///
/// 证据来自 Muse.apk DEX 实测（见 docs/ui-reference/design-tokens.md §10）：
/// - `FixedTab` 枚举恰有 7 项，顺序 CHAT/FEED/IDEAS/GOALS/CONNECTIONS/CONNECTORS/LIBRARY；
/// - 每项同时持有 `selectedIconRes`(filled) 与 `unselectedIconRes`(outline)，
///   未选中图标 alpha = 0.7（`AuraFixedNavBarKt` line 689）；
/// - `AuraSidePanelTabsKt`：侧栏 = 主聊天 + 固定 Tab 组 + Spaces 组，
///   分组标题可折叠（tabsCollapse / spacesCollapse）。
///
/// 设计原则：**结构对齐 Muse，功能一个不丢**。每个 Tab 映射到 TGA 现有的
/// 真实入口（sidebar.* key），无对应页面的 Tab（如连接/连接器）落到语义
/// 最接近的真实页，绝不新建空壳页。图标用 Material 同族 filled/outline
/// 近似 Muse 的 `aura_tab_*_filled_24/outline_24`。

/// Muse 固定 Tab 的语义分类，用于侧栏折叠分组。
enum MuseTabGroup {
  /// 主聊天（对话）——底部 CHAT，侧栏「主聊天」置顶项。
  chat,
  /// 动态 / 信息流（Muse FEED）。
  feed,
  /// 灵感 / 创作（Muse IDEAS）。
  ideas,
  /// 目标 / 计划（Muse GOALS）。
  goals,
  /// 连接 / 协作（Muse CONNECTIONS）。
  connections,
  /// 连接器 / 系统能力（Muse CONNECTORS）。
  connectors,
  /// 资料库 / 收藏（Muse LIBRARY）。
  library,
}

/// 一个 Muse 固定 Tab：既有底部导航图标，也有侧栏分组语义。
class MuseTab {
  const MuseTab({
    required this.key,
    required this.label,
    required this.group,
    required this.filledIcon,
    required this.outlineIcon,
    required this.navKey,
  });

  /// 底部导航 ValueKey 与回传 key。CHAT 用 'chat'，其余用 sidebar.* 真实入口 key。
  final String key;

  /// 无障碍 / 语义标签（Muse contentDescription 的中文近似）。
  final String label;

  /// 所属侧栏分组。
  final MuseTabGroup group;

  /// 选中态图标（Muse selectedIconRes, filled）。
  final IconData filledIcon;

  /// 未选中态图标（Muse unselectedIconRes, outline）。
  final IconData outlineIcon;

  /// 点击后打开的 TGA 真实入口 key；'chat' 表示留在对话页。
  final String navKey;
}

/// 7 个固定 Tab，顺序严格对齐 Muse `FixedTab.$VALUES`。
///
/// 保留原有 5 个 key（chat/overview/appMarket/schedule/artifacts）确保
/// `doubao_ui_test` 与既有功能不破；新增 CONNECTIONS/CONNECTORS 两 Tab
/// 映射到真实的协作/集成入口，功能不新增空壳。
const List<MuseTab> kMuseTabs = <MuseTab>[
  MuseTab(
    key: 'chat',
    label: '对话',
    group: MuseTabGroup.chat,
    filledIcon: Icons.chat_bubble_rounded,
    outlineIcon: Icons.chat_bubble_outline_rounded,
    navKey: 'chat',
  ),
  MuseTab(
    key: 'sidebar.overview',
    label: '动态',
    group: MuseTabGroup.feed,
    filledIcon: Icons.dynamic_feed_rounded,
    outlineIcon: Icons.dynamic_feed_outlined,
    navKey: 'sidebar.overview',
  ),
  MuseTab(
    key: 'sidebar.appMarket',
    label: '灵感',
    group: MuseTabGroup.ideas,
    filledIcon: Icons.auto_awesome_rounded,
    outlineIcon: Icons.auto_awesome_outlined,
    navKey: 'sidebar.appMarket',
  ),
  MuseTab(
    key: 'sidebar.schedule',
    label: '目标',
    group: MuseTabGroup.goals,
    filledIcon: Icons.flag_rounded,
    outlineIcon: Icons.flag_outlined,
    navKey: 'sidebar.schedule',
  ),
  MuseTab(
    key: 'sidebar.channels',
    label: '连接',
    group: MuseTabGroup.connections,
    filledIcon: Icons.forum_rounded,
    outlineIcon: Icons.forum_outlined,
    navKey: 'sidebar.channels',
  ),
  MuseTab(
    key: 'sidebar.integration',
    label: '连接器',
    group: MuseTabGroup.connectors,
    filledIcon: Icons.extension_rounded,
    outlineIcon: Icons.extension_outlined,
    navKey: 'sidebar.integration',
  ),
  MuseTab(
    key: 'sidebar.artifacts',
    label: '资料库',
    group: MuseTabGroup.library,
    filledIcon: Icons.folder_copy_rounded,
    outlineIcon: Icons.folder_copy_outlined,
    navKey: 'sidebar.artifacts',
  ),
];

/// Muse 侧栏折叠分组的中文标题与 i18n key。
/// 顺序对齐侧栏渲染；主聊天单独置顶不参与折叠。
const Map<MuseTabGroup, ({String labelKey, String zh})> kMuseGroupTitles =
    <MuseTabGroup, ({String labelKey, String zh})>{
  MuseTabGroup.feed: (labelKey: 'sidebar.group.feed', zh: '动态'),
  MuseTabGroup.ideas: (labelKey: 'sidebar.group.ideas', zh: '灵感与创作'),
  MuseTabGroup.goals: (labelKey: 'sidebar.group.goals', zh: '目标与计划'),
  MuseTabGroup.connections: (
    labelKey: 'sidebar.group.connections',
    zh: '连接与协作',
  ),
  MuseTabGroup.connectors: (
    labelKey: 'sidebar.group.connectors',
    zh: '连接器与能力',
  ),
  MuseTabGroup.library: (labelKey: 'sidebar.group.library', zh: '资料库'),
};

/// 把 TGA 的 sidebar.* labelKey 归到 Muse 语义分组。
/// 未登记的 key 回落到 [MuseTabGroup.library]，保证未来新增入口不消失。
///
/// 全部 35 个真实入口均已登记（见 workspace_sections.dart），
/// 分组后仍保持原声明顺序，功能一个不丢。
const Map<String, MuseTabGroup> kNavKeyToMuseGroup = <String, MuseTabGroup>{
  // 动态 / 信息流
  'sidebar.overview': MuseTabGroup.feed,
  'sidebar.memory': MuseTabGroup.feed,
  'sidebar.snapshot': MuseTabGroup.feed,
  'sidebar.experience': MuseTabGroup.feed,
  'sidebar.graph': MuseTabGroup.feed,
  'sidebar.performance': MuseTabGroup.feed,
  'sidebar.globalSearch': MuseTabGroup.feed,
  // 灵感 / 创作
  'sidebar.appMarket': MuseTabGroup.ideas,
  'sidebar.store': MuseTabGroup.ideas,
  'sidebar.workspace': MuseTabGroup.ideas,
  'sidebar.mapping': MuseTabGroup.ideas,
  'sidebar.pages': MuseTabGroup.ideas,
  'sidebar.workflow': MuseTabGroup.ideas,
  'sidebar.imageStudio': MuseTabGroup.ideas,
  'sidebar.videoStudio': MuseTabGroup.ideas,
  'sidebar.model3d': MuseTabGroup.ideas,
  // 目标 / 计划
  'sidebar.schedule': MuseTabGroup.goals,
  'sidebar.run': MuseTabGroup.goals,
  'sidebar.sunRun': MuseTabGroup.goals,
  'sidebar.training': MuseTabGroup.goals,
  'sidebar.persona': MuseTabGroup.goals,
  // 连接 / 协作
  'sidebar.channels': MuseTabGroup.connections,
  'sidebar.groupChat': MuseTabGroup.connections,
  'sidebar.team': MuseTabGroup.connections,
  'sidebar.computer': MuseTabGroup.connections,
  'sidebar.calls': MuseTabGroup.connections,
  'sidebar.accountOps': MuseTabGroup.connections,
  // 连接器 / 系统能力
  'sidebar.integration': MuseTabGroup.connectors,
  'sidebar.models': MuseTabGroup.connectors,
  'sidebar.compute': MuseTabGroup.connectors,
  'sidebar.sandbox': MuseTabGroup.connectors,
  'sidebar.security': MuseTabGroup.connectors,
  // 资料库
  'sidebar.artifacts': MuseTabGroup.library,
  'sidebar.knowledge': MuseTabGroup.library,
  'sidebar.mosaic': MuseTabGroup.library,
};

/// 按 Muse IA 查分组；未登记 key 回落到资料库。
MuseTabGroup museGroupOf(String labelKey) =>
    kNavKeyToMuseGroup[labelKey] ?? MuseTabGroup.library;

/// 按 key 查 Muse Tab（底部导航用）。
MuseTab? museTabByKey(String key) {
  for (final MuseTab tab in kMuseTabs) {
    if (tab.key == key) return tab;
  }
  return null;
}
