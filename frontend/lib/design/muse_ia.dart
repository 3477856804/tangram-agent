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
    required this.filledIcon,
    required this.outlineIcon,
    required this.navKey,
  });

  final String key;

  final String label;

  final MuseTabGroup group;

  final IconData filledIcon;

  final IconData outlineIcon;

  final String navKey;
}

const List<MuseTab> kMuseTabs = <MuseTab>[
  MuseTab(
    key: 'chat',
    label: '聊天',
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
    label: '点子',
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
    label: '网络',
    group: MuseTabGroup.connections,
    filledIcon: Icons.language_rounded,
    outlineIcon: Icons.language_outlined,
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
    label: '资源库',
    group: MuseTabGroup.library,
    filledIcon: Icons.folder_copy_rounded,
    outlineIcon: Icons.folder_copy_outlined,
    navKey: 'sidebar.artifacts',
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
