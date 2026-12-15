import 'package:flutter/material.dart';

enum MuseTabGroup {
  chat,
  feed,
  ideas,
  goals,
  connections,
  connectors,
  library,
}

class MuseTab {
  const MuseTab({
    required this.key,
    required this.label,
    required this.group,
    required this.groups,
    required this.filledIcon,
    required this.outlineIcon,
    required this.navKey,
  });

  final String key;

  final String label;

  /// 主分组：决定宫格布局与空态文案。
  final MuseTabGroup group;

  /// 该页实际聚合的分组。单个分组的页只含自身；
  /// 「应用」四宫格页聚合网络/连接器/资源库三组，保证底部收拢到 5 项后
  /// 功能一处不丢。
  final List<MuseTabGroup> groups;

  final IconData filledIcon;

  final IconData outlineIcon;

  final String navKey;
}

/// 图一标准：底部仅 5 项——聊天 / 卡片(动态) / 灯泡(点子) / 清单(目标) /
/// 四宫格(应用)。第 5 项聚合「网络/连接器/资源库」三组，收拢 tab 后功能不丢。
const List<MuseTab> kMuseTabs = <MuseTab>[
  MuseTab(
    key: 'chat',
    label: '聊天',
    group: MuseTabGroup.chat,
    groups: <MuseTabGroup>[MuseTabGroup.chat],
    filledIcon: Icons.chat_bubble_rounded,
    outlineIcon: Icons.chat_bubble_outline_rounded,
    navKey: 'chat',
  ),
  MuseTab(
    key: 'sidebar.overview',
    label: '卡片',
    group: MuseTabGroup.feed,
    groups: <MuseTabGroup>[MuseTabGroup.feed],
    // 图一为「叠放卡片/文档」图标。
    filledIcon: Icons.auto_stories_rounded,
    outlineIcon: Icons.auto_stories_outlined,
    navKey: 'sidebar.overview',
  ),
  MuseTab(
    key: 'sidebar.appMarket',
    label: '点子',
    group: MuseTabGroup.ideas,
    groups: <MuseTabGroup>[MuseTabGroup.ideas],
    // 图一为「灯泡」图标。
    filledIcon: Icons.lightbulb_rounded,
    outlineIcon: Icons.lightbulb_outlined,
    navKey: 'sidebar.appMarket',
  ),
  MuseTab(
    key: 'sidebar.schedule',
    label: '目标',
    group: MuseTabGroup.goals,
    groups: <MuseTabGroup>[MuseTabGroup.goals],
    // 图一为「勾选清单」图标。
    filledIcon: Icons.check_box_rounded,
    outlineIcon: Icons.check_box_outlined,
    navKey: 'sidebar.schedule',
  ),
  MuseTab(
    key: 'muse.apps',
    label: '应用',
    group: MuseTabGroup.library,
    groups: <MuseTabGroup>[
      MuseTabGroup.connections,
      MuseTabGroup.connectors,
      MuseTabGroup.library,
    ],
    // 图一为「四宫格」图标。
    filledIcon: Icons.apps_rounded,
    outlineIcon: Icons.apps_outlined,
    navKey: 'muse.apps',
  ),
];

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

const Map<String, MuseTabGroup> kNavKeyToMuseGroup = <String, MuseTabGroup>{

  'sidebar.overview': MuseTabGroup.feed,
  'sidebar.memory': MuseTabGroup.feed,
  'sidebar.snapshot': MuseTabGroup.feed,
  'sidebar.experience': MuseTabGroup.feed,
  'sidebar.graph': MuseTabGroup.feed,
  'sidebar.performance': MuseTabGroup.feed,
  'sidebar.globalSearch': MuseTabGroup.feed,

  'sidebar.appMarket': MuseTabGroup.ideas,
  'sidebar.store': MuseTabGroup.ideas,
  'sidebar.workspace': MuseTabGroup.ideas,
  'sidebar.mapping': MuseTabGroup.ideas,
  'sidebar.pages': MuseTabGroup.ideas,
  'sidebar.workflow': MuseTabGroup.ideas,
  'sidebar.imageStudio': MuseTabGroup.ideas,
  'sidebar.videoStudio': MuseTabGroup.ideas,
  'sidebar.model3d': MuseTabGroup.ideas,

  'sidebar.schedule': MuseTabGroup.goals,
  'sidebar.run': MuseTabGroup.goals,
  'sidebar.sunRun': MuseTabGroup.goals,
  'sidebar.training': MuseTabGroup.goals,
  'sidebar.persona': MuseTabGroup.goals,

  'sidebar.channels': MuseTabGroup.connections,
  'sidebar.groupChat': MuseTabGroup.connections,
  'sidebar.team': MuseTabGroup.connections,
  'sidebar.computer': MuseTabGroup.connections,
  'sidebar.calls': MuseTabGroup.connections,
  'sidebar.accountOps': MuseTabGroup.connections,

  'sidebar.integration': MuseTabGroup.connectors,
  'sidebar.models': MuseTabGroup.connectors,
  'sidebar.compute': MuseTabGroup.connectors,
  'sidebar.sandbox': MuseTabGroup.connectors,
  'sidebar.security': MuseTabGroup.connectors,

  'sidebar.artifacts': MuseTabGroup.library,
  'sidebar.knowledge': MuseTabGroup.library,
  'sidebar.mosaic': MuseTabGroup.library,
};

MuseTabGroup museGroupOf(String labelKey) =>
    kNavKeyToMuseGroup[labelKey] ?? MuseTabGroup.library;

MuseTab? museTabByKey(String key) {
  for (final MuseTab tab in kMuseTabs) {
    if (tab.key == key) return tab;
  }
  return null;
}
// build trigger: re-run after iOS runner capacity failure
