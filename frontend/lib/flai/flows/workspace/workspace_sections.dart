import 'package:flutter/material.dart';

import 'package:tangram/mosaic/generated_registry.dart';
import 'package:tangram/mosaic/host.dart';
import 'package:tangram/mosaic/panel.dart';
import 'package:tangram/mosaic/registry.dart';
import 'package:tangram/ui/pages/tga_3d_page.dart';
import 'package:tangram/ui/pages/tga_account_ops_page.dart';
import 'package:tangram/ui/pages/tga_app_market_page.dart';
import 'package:tangram/ui/pages/tga_artifacts_page.dart';
import 'package:tangram/ui/pages/tga_channels_page.dart';
import 'package:tangram/ui/pages/tga_calls_page.dart';
import 'package:tangram/ui/pages/tga_compute_page.dart';
import 'package:tangram/ui/pages/tga_computer_page.dart';
import 'package:tangram/ui/pages/tga_experience_page.dart';
import 'package:tangram/ui/pages/tga_group_chat_page.dart';
import 'package:tangram/ui/pages/tga_knowledge_page.dart';
import 'package:tangram/ui/pages/tga_mapping_page.dart';
import 'package:tangram/ui/pages/tga_memory_page.dart';
import 'package:tangram/ui/pages/tga_image_page.dart';
import 'package:tangram/ui/pages/tga_integrations_page.dart';
import 'package:tangram/ui/pages/tga_models_page.dart';
import 'package:tangram/ui/pages/tga_pages_page.dart';
import 'package:tangram/ui/pages/tga_performance_page.dart';
import 'package:tangram/ui/pages/tga_persona_page.dart';
import 'package:tangram/ui/pages/tga_overview_page.dart';
import 'package:tangram/ui/pages/tga_run_page.dart';
import 'package:tangram/ui/pages/tga_sandbox_page.dart';
import 'package:tangram/ui/pages/tga_schedule_page.dart';
import 'package:tangram/ui/pages/tga_search_page.dart';
import 'package:tangram/ui/pages/tga_security_page.dart';
import 'package:tangram/ui/pages/tga_snapshot_page.dart';
import 'package:tangram/ui/pages/tga_sphere_graph_page.dart';
import 'package:tangram/ui/pages/tga_store_page.dart';
import 'package:tangram/ui/pages/tga_sun_run_page.dart';
import 'package:tangram/ui/pages/tga_team_page.dart';
import 'package:tangram/ui/pages/tga_training_page.dart';
import 'package:tangram/ui/pages/tga_video_studio_page.dart';
import 'package:tangram/ui/pages/tga_workflow_page.dart';
import 'package:tangram/ui/pages/tga_workspace_page.dart';

import '../sidebar/sidebar_config.dart';

List<NavItem> buildWorkspaceNavItems({Iterable<String>? visibleKeys}) {
  final List<NavItem> all = _allWorkspaceNavItems();
  if (visibleKeys == null) return all;
  final List<String> keys = visibleKeys.toList();
  if (keys.isEmpty) return all;
  final Map<String, NavItem> byKey = <String, NavItem>{
    for (final NavItem item in all) item.labelKey: item,
  };

  final List<NavItem> filtered = <NavItem>[];
  if (visibleKeys is List<String>) {
    for (final String key in keys) {
      final NavItem? item = byKey[key];
      if (item != null) filtered.add(item);
    }
  } else {
    for (final NavItem item in all) {
      if (keys.contains(item.labelKey)) filtered.add(item);
    }
  }
  return filtered.isEmpty ? all : filtered;
}

const List<String> kPrimaryNavKeys = <String>[
  'sidebar.overview',
  'sidebar.store',
  'sidebar.knowledge',
  'sidebar.workflow',
  'sidebar.pages',
  'sidebar.schedule',
];

const Set<String> kBuiltinCoreNavKeys = <String>{
  'sidebar.sandbox',
  'sidebar.kernel',
  'sidebar.plugins',
  'sidebar.superAgent',
};

List<NavItem> buildPrimaryNavItems({Iterable<String>? visibleKeys}) {
  final List<NavItem> all = _allWorkspaceNavItems();
  final Set<String>? visible = _visibleSet(visibleKeys);
  final List<NavItem> picked = all
      .where((NavItem item) => kPrimaryNavKeys.contains(item.labelKey))
      .where((NavItem item) => !kBuiltinCoreNavKeys.contains(item.labelKey))
      .where(
        (NavItem item) => visible == null || visible.contains(item.labelKey),
      )
      .toList(growable: false);

  if (picked.isEmpty) {
    return all
        .where((NavItem item) => kPrimaryNavKeys.contains(item.labelKey))
        .where((NavItem item) => !kBuiltinCoreNavKeys.contains(item.labelKey))
        .toList(growable: false);
  }
  return picked;
}

List<NavItem> buildCommandNavItems({Iterable<String>? visibleKeys}) {
  final List<NavItem> all = _allWorkspaceNavItems();
  final Set<String>? visible = _visibleSet(visibleKeys);
  final List<NavItem> picked = all
      .where((NavItem item) => !kBuiltinCoreNavKeys.contains(item.labelKey))
      .where(
        (NavItem item) => visible == null || visible.contains(item.labelKey),
      )
      .toList(growable: false);
  if (picked.isEmpty) {
    return all
        .where((NavItem item) => !kBuiltinCoreNavKeys.contains(item.labelKey))
        .toList(growable: false);
  }
  return picked;
}

Set<String>? _visibleSet(Iterable<String>? visibleKeys) {
  if (visibleKeys == null) return null;
  final List<String> keys = visibleKeys.toList();
  if (keys.isEmpty) return null;
  return keys.toSet();
}

List<NavItem> _allWorkspaceNavItems() => <NavItem>[
  NavItem(
    icon: Icons.dashboard_outlined,
    labelKey: 'sidebar.overview',
    page: const TgaOverviewPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.tune_outlined,
    labelKey: 'sidebar.training',
    page: const TgaTrainingPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.psychology_outlined,
    labelKey: 'sidebar.persona',
    page: const TgaPersonaPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.terminal_outlined,
    labelKey: 'sidebar.sandbox',
    page: const TgaSandboxPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.directions_run_rounded,
    labelKey: 'sidebar.sunRun',
    page: const TgaSunRunPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.storefront_outlined,
    labelKey: 'sidebar.store',
    page: const TgaStorePage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.play_circle_outline_rounded,
    labelKey: 'sidebar.run',
    page: const TgaRunPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.schedule_rounded,
    labelKey: 'sidebar.schedule',
    page: const TgaSchedulePage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.folder_outlined,
    labelKey: 'sidebar.workspace',
    page: const TgaWorkspacePage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.folder_copy_outlined,
    labelKey: 'sidebar.mapping',
    page: const TgaMappingPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.menu_book_outlined,
    labelKey: 'sidebar.knowledge',
    page: const TgaKnowledgePage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.account_tree_outlined,
    labelKey: 'sidebar.workflow',
    page: const TgaWorkflowPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.auto_awesome_mosaic_outlined,
    labelKey: 'sidebar.pages',
    page: const TgaPagesPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.inventory_2_outlined,
    labelKey: 'sidebar.snapshot',
    page: const TgaSnapshotPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.auto_stories_outlined,
    labelKey: 'sidebar.experience',
    page: const TgaExperiencePage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.storefront_rounded,
    labelKey: 'sidebar.appMarket',
    page: const TgaAppMarketPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.brush_outlined,
    labelKey: 'sidebar.imageStudio',
    page: const TgaImageStudioPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.movie_filter_outlined,
    labelKey: 'sidebar.videoStudio',
    page: const TgaVideoStudioPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.view_in_ar_outlined,
    labelKey: 'sidebar.model3d',
    page: const Tga3DPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.forum_outlined,
    labelKey: 'sidebar.channels',
    page: const TgaChannelsPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.memory_outlined,
    labelKey: 'sidebar.models',
    page: const TgaModelsPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.dashboard_outlined,
    labelKey: 'sidebar.mosaic',

    page: MosaicHost(
      registry: MosaicRegistry(panels: tgaPanels()),
      available: MosaicCapability.values.toSet(),
    ),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.speed_rounded,
    labelKey: 'sidebar.compute',
    page: const TgaComputePage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.gpp_good_outlined,
    labelKey: 'sidebar.security',
    page: const TgaSecurityPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.monitor_heart_outlined,
    labelKey: 'sidebar.performance',
    page: const TgaPerformancePage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.forum_rounded,
    labelKey: 'sidebar.groupChat',
    page: const TgaGroupChatPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.groups_2_outlined,
    labelKey: 'sidebar.team',
    page: const TgaTeamPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.desktop_windows_outlined,
    labelKey: 'sidebar.computer',
    page: const TgaComputerPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.extension_outlined,
    labelKey: 'sidebar.integration',
    page: const TgaIntegrationsPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.call_outlined,
    labelKey: 'sidebar.calls',
    page: const TgaCallsPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.travel_explore_rounded,
    labelKey: 'sidebar.globalSearch',
    page: const TgaSearchPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.inventory_outlined,
    labelKey: 'sidebar.artifacts',
    page: const TgaArtifactsPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.psychology_outlined,
    labelKey: 'sidebar.memory',
    page: const TgaMemoryPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.alternate_email_rounded,
    labelKey: 'sidebar.accountOps',
    page: const TgaAccountOpsPage(),
    fullPage: true,
  ),
  NavItem(
    icon: Icons.hub_outlined,
    labelKey: 'sidebar.graph',
    page: const TgaSphereGraphPage(),
    fullPage: true,
  ),
];
