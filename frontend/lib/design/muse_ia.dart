import 'package:flutter/material.dart';

/// Muse（反编译目标 App）信息架构的单一数据源。
///
/// 证据分两层（见 docs/ui-reference/design-tokens.md §10）：
/// 1. DEX 实测：`FixedTab` 枚举 7 项（CHAT/FEED/IDEAS/GOALS/CONNECTIONS/
///    CONNECTORS/LIBRARY），选中 filled/未选中 outline 图标、alpha 0.7；
/// 2. `resources.arsc` 中文 strings.xml 实测（本轮新增证据）——**这才是
///    Tab 的真实文案来源**，此前用英文语义直译是错的：
///      CHAT=聊天(0x7f120602)  FEED=动态(0x7f120606)  IDEAS=点子(0x7f120608)
///      GOALS=目标(0x7f120607) CONNECTIONS=网络(0x7f120603)
///      CONNECTORS=连接器(0x7f120263) LIBRARY=资源库(0x7f12060a)
///    侧栏分区（0x7f120996-0x7f1209b5）：主聊天 / 旁聊 / 空间 /
///    选项卡 / 已归档，另有「收起版块 / 展开版块 / 创建空间 / 移至资源库」。
///
/// 设计原则：**结构对齐 Muse，功能一个不丢**。每个 Tab 映射到 TGA 现有
/// 真实入口（sidebar.* key），35 个入口全量归入侧栏分组，0 遗漏。

/// Muse 侧栏功能分组（承载 TGA 的功能入口）。
/// 命名沿用内部稳定标识（不改枚举名以兼容既有引用），文案见 [kMuseGroupTitles]。
enum MuseTabGroup {
  chat,
  feed,
  ideas,
  goals,
  connections,
  connectors,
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

  /// 无障碍 / 语义标签 —— Muse strings.xml 实测中文文案。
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
/// label 用 strings.xml 实测中文（不是英文直译）。
const List<MuseTab> kMuseTabs = <MuseTab>[
  MuseTab(
    key: 'chat',
    label: '聊天', // 0x7f120602 Chat
    group: MuseTabGroup.chat,
    filledIcon: Icons.chat_bubble_rounded,
    outlineIcon: Icons.chat_bubble_outline_rounded,
    navKey: 'chat',
  ),
  MuseTab(
    key: 'sidebar.overview',
    label: '动态', // 0x7f120606 Feed
    group: MuseTabGroup.feed,
    filledIcon: Icons.dynamic_feed_rounded,
    outlineIcon: Icons.dynamic_feed_outlined,
    navKey: 'sidebar.overview',
  ),
  MuseTab(
    key: 'sidebar.appMarket',
    label: '点子', // 0x7f120608 Ideas（实测中文为「点子」，非「灵感」）
    group: MuseTabGroup.ideas,
    filledIcon: Icons.auto_awesome_rounded,
    outlineIcon: Icons.auto_awesome_outlined,
    navKey: 'sidebar.appMarket',
  ),
  MuseTab(
    key: 'sidebar.schedule',
    label: '目标', // 0x7f120607 Goals
    group: MuseTabGroup.goals,
    filledIcon: Icons.flag_rounded,
    outlineIcon: Icons.flag_outlined,
    navKey: 'sidebar.schedule',
  ),
  MuseTab(
    key: 'sidebar.channels',
    label: '网络', // 0x7f120603 Connections（实测中文为「网络」，非「连接」）
    group: MuseTabGroup.connections,
    filledIcon: Icons.language_rounded,
    outlineIcon: Icons.language_outlined,
    navKey: 'sidebar.channels',
  ),
  MuseTab(
    key: 'sidebar.integration',
    label: '连接器', // 0x7f120263 Connectors
    group: MuseTabGroup.connectors,
    filledIcon: Icons.extension_rounded,
    outlineIcon: Icons.extension_outlined,
    navKey: 'sidebar.integration',
  ),
  MuseTab(
    key: 'sidebar.artifacts',
    label: '资源库', // 0x7f12060a Library（实测中文为「资源库」，非「资料库」）
    group: MuseTabGroup.library,
    filledIcon: Icons.folder_copy_rounded,
    outlineIcon: Icons.folder_copy_outlined,
    navKey: 'sidebar.artifacts',
  ),
];

/// Muse 侧栏功能分组的中文标题与 i18n key —— 用 strings.xml 实测文案。
/// 顺序对齐侧栏渲染；主聊天单独置顶不参与折叠。
const Map<MuseTabGroup, ({String labelKey, String zh})> kMuseGroupTitles =
    <MuseTabGroup, ({String labelKey, String zh})>{
  MuseTabGroup.feed: (labelKey: 'sidebar.group.feed', zh: '动态'),
  MuseTabGroup.ideas: (labelKey: 'sidebar.group.ideas', zh: '点子'),
  MuseTabGroup.goals: (labelKey: 'sidebar.group.goals', zh: '目标'),
  MuseTabGroup.connections: (labelKey: 'sidebar.group.connections', zh: '网络'),
  MuseTabGroup.connectors: (
    labelKey: 'sidebar.group.connectors',
    zh: '连接器',
  ),
  MuseTabGroup.library: (labelKey: 'sidebar.group.library', zh: '资源库'),
};

/// Muse 侧栏的真实分区文案（strings.xml 0x7f120996-0x7f1209b5 实测）。
/// 供侧栏头部「主聊天 / 旁聊 / 空间 / 选项卡 / 已归档」与折叠提示使用。
const Map<String, ({String labelKey, String zh})> kMuseSideSections =
    <String, ({String labelKey, String zh})>{
  'mainChat': (labelKey: 'muse.mainChat', zh: '主聊天'),
  'sideChats': (labelKey: 'muse.sideChats', zh: '旁聊'),
  'spaces': (labelKey: 'muse.spaces', zh: '空间'),
  'tabs': (labelKey: 'muse.tabs', zh: '选项卡'),
  'archived': (labelKey: 'muse.archived', zh: '已归档'),
  'newSideChat': (labelKey: 'muse.newSideChat', zh: '新旁聊'),
  'createSpace': (labelKey: 'muse.createSpace', zh: '创建空间'),
  'collapse': (labelKey: 'muse.collapse', zh: '收起版块'),
  'expand': (labelKey: 'muse.expand', zh: '展开版块'),
  'moveToLibrary': (labelKey: 'muse.moveToLibrary', zh: '移至资源库'),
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
  // 点子 / 创作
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
  // 网络 / 协作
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
  // 资源库
  'sidebar.artifacts': MuseTabGroup.library,
  'sidebar.knowledge': MuseTabGroup.library,
  'sidebar.mosaic': MuseTabGroup.library,
};

/// 按 Muse IA 查分组；未登记 key 回落到资源库。
MuseTabGroup museGroupOf(String labelKey) =>
    kNavKeyToMuseGroup[labelKey] ?? MuseTabGroup.library;

/// 按 key 查 Muse Tab（底部导航用）。
MuseTab? museTabByKey(String key) {
  for (final MuseTab tab in kMuseTabs) {
    if (tab.key == key) return tab;
  }
  return null;
}
