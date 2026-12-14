import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../design/dsh_tokens.dart';
import '../../../../design/dsh_widgets.dart';
import '../../../../design/muse_ia.dart';
import '../../../../design/tga_glass.dart';
import '../../../../design/tga_glass_controls.dart';
import '../../../../harness/ui_customization.dart';
import '../../../../services/group_chat_store.dart';
import '../../../../services/persona_store.dart';
import '../../../../ui/i18n/tga_strings.dart';
import '../../../../ui/pages/tga_profile_page.dart';
import '../../../../ui/pages/tga_settings_page.dart';
import '../sidebar_config.dart';
import '../widgets/chat_list_item.dart';

const Map<String, String> _navFallbackZh = <String, String>{};

const List<MuseTabGroup> _museGroupOrder = <MuseTabGroup>[
  MuseTabGroup.feed,
  MuseTabGroup.ideas,
  MuseTabGroup.goals,
  MuseTabGroup.connections,
  MuseTabGroup.connectors,
  MuseTabGroup.library,
];

class FlaiSidebarDrawer extends StatefulWidget {
  final SidebarConfig config;

  final UserProfile? userProfile;

  final List<ConversationItem> starred;

  final List<ConversationItem> recents;

  final String? selectedConversationId;

  const FlaiSidebarDrawer({
    super.key,
    required this.config,
    this.userProfile,
    this.starred = const <ConversationItem>[],
    this.recents = const <ConversationItem>[],
    this.selectedConversationId,
  });

  @override
  State<FlaiSidebarDrawer> createState() => _FlaiSidebarDrawerState();
}

class _FlaiSidebarDrawerState extends State<FlaiSidebarDrawer> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _searching = false;

  final Set<MuseTabGroup> _collapsedGroups = <MuseTabGroup>{};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ConversationItem> _filtered(List<ConversationItem> items) {
    if (_searchQuery.isEmpty) return items;
    final String q = _searchQuery.toLowerCase();
    return items
        .where(
          (ConversationItem item) =>
              item.title.toLowerCase().contains(q) ||
              item.preview.toLowerCase().contains(q),
        )
        .toList();
  }

  Map<MuseTabGroup, List<NavItem>> _groupedNavItems() {
    final Map<MuseTabGroup, List<NavItem>> grouped =
        <MuseTabGroup, List<NavItem>>{};
    for (final NavItem item in widget.config.navItems) {
      grouped
          .putIfAbsent(museGroupOf(item.labelKey), () => <NavItem>[])
          .add(item);
    }
    return grouped;
  }

  UiCustomizationStore? _uiCustomizationOf(BuildContext context) {
    try {
      return Provider.of<UiCustomizationStore>(context);
    } on Object {
      return null;
    }
  }

  String _labelOf(BuildContext context, NavItem item) =>
      context.t(item.labelKey, zh: _navFallbackZh[item.labelKey]);

  List<Widget> _buildNavList(
    BuildContext context,
    DshPalette c, {
    required bool grouped,
  }) {
    if (!grouped) {
      return widget.config.navItems
          .map(
            (NavItem item) => _NavRow(
              icon: item.icon,
              label: _labelOf(context, item),
              onTap: () => _openNavItem(context, item),
            ),
          )
          .toList();
    }
    return _buildNavGroups(context, c);
  }

  List<Widget> _buildNavGroups(BuildContext context, DshPalette c) {
    final Map<MuseTabGroup, List<NavItem>> grouped = _groupedNavItems();
    final List<Widget> children = <Widget>[];
    for (final MuseTabGroup group in _museGroupOrder) {
      final List<NavItem>? items = grouped[group];
      if (items == null || items.isEmpty) continue;
      final bool collapsed = _collapsedGroups.contains(group);
      final ({String labelKey, String zh}) title = kMuseGroupTitles[group]!;

      children.add(
        Semantics(
          header: true,
          button: true,
          label: context.t(title.labelKey, zh: title.zh),
          child: InkWell(
            onTap: () => setState(() {
              if (collapsed) {
                _collapsedGroups.remove(group);
              } else {
                _collapsedGroups.add(group);
              }
            }),
            borderRadius: BorderRadius.circular(DshR.sm),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                DshSpace.x12,
                DshSpace.x8,
                DshSpace.x12,
                DshSpace.x2,
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    context.t(title.labelKey, zh: title.zh),
                    style: DshType.xxxs11m.copyWith(
                      color: c.labelTertiary,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const Spacer(),
                  Semantics(
                    label: context.t(
                      collapsed
                          ? kMuseSideSections['expand']!.labelKey
                          : kMuseSideSections['collapse']!.labelKey,
                      zh: collapsed
                          ? kMuseSideSections['expand']!.zh
                          : kMuseSideSections['collapse']!.zh,
                    ),
                    child: Icon(
                      collapsed
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_up_rounded,
                      size: 14,
                      color: c.labelCaption,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (collapsed) continue;
      children.addAll(
        items.map(
          (NavItem item) => _NavRow(
            icon: item.icon,
            label: _labelOf(context, item),
            onTap: () => _openNavItem(context, item),
          ),
        ),
      );
    }
    return children;
  }

  void _openSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => const TgaSettingsPage(),
      ),
    );
  }

  void _openNavItem(BuildContext context, NavItem item) {
    final Widget? page = item.page;
    if (page == null) return;

    if (item.fullPage) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (BuildContext _) => page));
      return;
    }
    final String label = context.t(item.labelKey);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext ctx) {
          final DshPalette c = DshPalette.of(ctx);
          return Scaffold(
            backgroundColor: c.bgBase,
            body: SafeArea(
              bottom: false,
              child: Column(
                children: <Widget>[
                  DshTopBar(
                    title: label,
                    onBack: () => Navigator.of(ctx).maybePop(),
                  ),
                  Expanded(child: page),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<PersonaStore>();

    final UiCustomizationStore? uiStore = _uiCustomizationOf(context);

    final bool grouped =
        (uiStore?.apply(uiStore.scope).sidebarGrouping ?? true) &&
            widget.config.navItems.length > 8;
    final DshPalette c = DshPalette.of(context);
    final List<ConversationItem> starred = _filtered(widget.starred);
    final List<ConversationItem> recents = _filtered(widget.recents);

    return Drawer(
      width: (MediaQuery.sizeOf(context).width - 56)
          .clamp(272.0, 340.0)
          .toDouble(),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          right: Radius.circular(DshR.panel),
        ),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.horizontal(
          right: Radius.circular(DshR.panel),
        ),
        child: BackdropFilter(
          filter: TgaGlass.glassFilter(
            TgaGlass.drawerBlurSigma,
            TgaGlass.defaultSaturation,
          ),
          child: DecoratedBox(
            decoration: TgaGlass.panel(context, radius: DshR.panel),
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      DshSpace.x16,
                      DshSpace.x12,
                      DshSpace.x6,
                      DshSpace.x8,
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: DshWordmark(
                            glyphSize: 32,
                            title: widget.config.appName,
                            suffix: 'TANGRAM',
                            titleSize: 17,
                          ),
                        ),
                        TgaGlassIconButton(
                          icon: Icons.vertical_split_rounded,
                          iconSize: 18,
                          tooltip: context.t('sidebar.collapse', zh: '收起'),
                          onTap: () => Scaffold.maybeOf(context)?.closeDrawer(),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: DshSpace.x12,
                    ),
                    child: _DrawerButton(
                      icon: Icons.add_circle_outline_rounded,
                      label: context.t(
                        kMuseSideSections['newSideChat']!.labelKey,
                        zh: kMuseSideSections['newSideChat']!.zh,
                      ),
                      onTap: () {
                        widget.config.onNewChat?.call();
                        Scaffold.maybeOf(context)?.closeDrawer();
                      },
                    ),
                  ),
                  if (widget.config.onNewGroupChat != null)
                    Padding(
                      // 与上方「新旁聊」留出间隙，避免两个黑色按钮紧贴成一块
                      padding: const EdgeInsets.fromLTRB(
                        DshSpace.x12,
                        DshSpace.x8,
                        DshSpace.x12,
                        0,
                      ),
                      child: _DrawerButton(
                        icon: Icons.group_add_outlined,
                        label: context.t('sidebar.newGroupChat', zh: '新建群聊'),
                        onTap: () {
                          widget.config.onNewGroupChat?.call();
                          Scaffold.maybeOf(context)?.closeDrawer();
                        },
                      ),
                    ),
                  if (widget.config.onOpenCommandPalette != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        DshSpace.x12,
                        DshSpace.x6,
                        DshSpace.x12,
                        0,
                      ),
                      child: Semantics(
                        button: true,
                        label: '搜索与命令',
                        child: TgaGlassControlSurface(
                          radius: 10,
                          padding: EdgeInsets.zero,
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: widget.config.onOpenCommandPalette,
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                height: 36,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: DshSpace.x10,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.search_rounded,
                                        size: 16,
                                        color: c.labelTertiary,
                                      ),
                                      const SizedBox(width: DshSpace.x8),
                                      Expanded(
                                        child: Text(
                                          '搜索或跳转…',
                                          style: DshType.xs13.copyWith(
                                            color: c.labelTertiary,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '⌘K',
                                        style: DshType.xxxs11m.copyWith(
                                          color: c.labelCaption,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (widget.config.navItems.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: DshSpace.x4),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: (MediaQuery.sizeOf(context).height * 0.32)
                              .clamp(96.0, 240.0),
                        ),
                        child: Scrollbar(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.only(bottom: DshSpace.x4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: _buildNavList(
                                context,
                                c,
                                grouped: grouped,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      DshSpace.x16,
                      DshSpace.x12,
                      DshSpace.x6,
                      DshSpace.x4,
                    ),
                    child: Row(
                      children: <Widget>[
                        Text(
                          context.t(
                            kMuseSideSections['sideChats']!.labelKey,
                            zh: kMuseSideSections['sideChats']!.zh,
                          ),
                          style: DshType.xs13m.copyWith(color: c.labelTertiary),
                        ),
                        const Spacer(),
                        if (widget.config.enableSearch)
                          DshIconButton(
                            icon: Icons.search_rounded,
                            size: 32,
                            iconSize: 17,
                            tint: c.labelTertiary,
                            onTap: () => setState(() {
                              _searching = !_searching;

                              if (!_searching) {
                                _searchController.clear();
                                _searchQuery = '';
                              }
                            }),
                            tooltip: context.t('sidebar.search', zh: '搜索会话'),
                          ),
                      ],
                    ),
                  ),
                  if (_searching)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        DshSpace.x12,
                        0,
                        DshSpace.x12,
                        DshSpace.x8,
                      ),
                      child: TgaGlassControlSurface(
                        radius: DshR.md,
                        padding: const EdgeInsets.symmetric(
                          horizontal: DshSpace.x10,
                        ),
                        child: SizedBox(
                          height: 28,
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.search_rounded,
                                size: 15,
                                color: c.labelTertiary,
                              ),
                              const SizedBox(width: DshSpace.x6),
                              Expanded(
                                child: TextField(
                                  controller: _searchController,
                                  autofocus: true,
                                  onChanged: (String v) =>
                                      setState(() => _searchQuery = v.trim()),
                                  style: DshType.s14.copyWith(
                                    color: c.labelPrimary,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    hintText: context.t(
                                      'sidebar.search',
                                      zh: '搜索会话',
                                    ),
                                    hintStyle: DshType.s14.copyWith(
                                      color: c.labelCaption,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(
                        left: DshSpace.x6,
                        right: DshSpace.x6,
                        bottom: DshSpace.x8,
                      ),
                      children: <Widget>[
                        if (widget.config.groupSessions.isNotEmpty) ...<Widget>[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              DshSpace.x10,
                              DshSpace.x6,
                              DshSpace.x10,
                              DshSpace.x2,
                            ),
                            child: Text(
                              context.t('sidebar.groupChat', zh: '群聊'),
                              style: DshType.xxxs11m.copyWith(
                                color: c.labelTertiary,
                              ),
                            ),
                          ),
                          ...widget.config.groupSessions.map(
                            (GroupChatSession s) => _groupItem(s, c),
                          ),
                          const SizedBox(height: DshSpace.x6),
                        ],
                        if (starred.isNotEmpty) ...<Widget>[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              DshSpace.x10,
                              DshSpace.x6,
                              DshSpace.x10,
                              DshSpace.x2,
                            ),
                            child: Text(
                              context.t('sidebar.starred', zh: '已收藏'),
                              style: DshType.xxxs11m.copyWith(
                                color: c.labelTertiary,
                              ),
                            ),
                          ),
                          ...starred.map(
                            (ConversationItem item) => _item(item),
                          ),
                        ],
                        ...recents.map((ConversationItem item) => _item(item)),
                        if (starred.isEmpty &&
                            recents.isEmpty &&
                            widget.config.groupSessions.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              DshSpace.x16,
                              DshSpace.x24,
                              DshSpace.x16,
                              DshSpace.x16,
                            ),
                            child: Column(
                              children: <Widget>[
                                Icon(
                                  _searchQuery.isEmpty
                                      ? Icons.forum_outlined
                                      : Icons.search_off_rounded,
                                  size: 28,
                                  color: c.labelCaption,
                                ),
                                const SizedBox(height: DshSpace.x8),
                                Text(
                                  _searchQuery.isEmpty
                                      ? context.t('sidebar.empty', zh: '还没有会话')
                                      : context
                                          .t(
                                            'sidebar.noMatch',
                                            zh: '没有匹配“{q}”的会话',
                                          )
                                          .replaceAll('{q}', _searchQuery),
                                  textAlign: TextAlign.center,
                                  style: DshType.xs13.copyWith(
                                    color: c.labelTertiary,
                                  ),
                                ),
                                if (_searchQuery.isNotEmpty) ...<Widget>[
                                  const SizedBox(height: DshSpace.x4),
                                  Semantics(
                                    button: true,
                                    label: context.t(
                                      'sidebar.clearSearch',
                                      zh: '清除搜索',
                                    ),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(
                                        DshR.sm,
                                      ),
                                      onTap: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: DshSpace.x10,
                                          vertical: DshSpace.x6,
                                        ),
                                        child: Text(
                                          context.t(
                                            'sidebar.clearSearch',
                                            zh: '清除搜索',
                                          ),
                                          style: DshType.xs13m.copyWith(
                                            color: c.link,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  DshDivider(color: c.borderL2),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      DshSpace.x12,
                      DshSpace.x8,
                      DshSpace.x12,
                      DshSpace.x8,
                    ),
                    child: Row(
                      children: <Widget>[
                        InkWell(
                          onTap: () => _openSettings(context),
                          borderRadius: BorderRadius.circular(DshR.sm),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: DshSpace.x4,
                              vertical: DshSpace.x6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.settings_outlined,
                                  size: 18,
                                  color: c.labelSecondary,
                                ),
                                const SizedBox(width: DshSpace.x6),
                                Text(
                                  context.t('sidebar.settings', zh: '设置'),
                                  style: DshType.s14.copyWith(
                                    color: c.labelPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        _account(context, c),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _groupItem(GroupChatSession session, DshPalette c) {
    final String subtitle = session.preview.isNotEmpty
        ? session.preview
        : (session.modelNames.isEmpty
            ? context.t('sidebar.groupChatEmpty', zh: '多模型讨论 · 尚无记录')
            : session.modelNames.join(' · '));
    return InkWell(
      borderRadius: BorderRadius.circular(DshR.sm),
      onTap: () {
        widget.config.onGroupChatTap?.call(session);
        Scaffold.maybeOf(context)?.closeDrawer();
      },
      onLongPress: widget.config.onGroupChatDelete == null
          ? null
          : () => widget.config.onGroupChatDelete?.call(session),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.x10,
          vertical: DshSpace.x6,
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.forum_outlined, size: 18, color: c.labelSecondary),
            const SizedBox(width: DshSpace.x10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    session.title,
                    style: DshType.xs13.copyWith(color: c.labelPrimary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: DshType.xxxs11.copyWith(color: c.labelCaption),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(ConversationItem item) {
    return ChatListItem(
      item: item,
      isSelected: item.id == widget.selectedConversationId,
      onTap: () {
        widget.config.onConversationTap?.call(item);
        Scaffold.maybeOf(context)?.closeDrawer();
      },
      onStar: () => widget.config.onConversationStar?.call(item),
      onRename: () => widget.config.onConversationRename?.call(item),
      onShare: () => widget.config.onConversationShare?.call(item),
      onDelete: () => widget.config.onConversationDelete?.call(item),
    );
  }

  Widget _account(BuildContext context, DshPalette c) {
    final String name = context.watch<PersonaStore>().displayName;
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (BuildContext _) => const TgaProfilePage(),
        ),
      ),
      borderRadius: BorderRadius.circular(999),
      child: TgaGlassControlSurface(
        radius: 999,
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.x8,
          vertical: 4,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.person_outline, size: 16, color: c.labelSecondary),
            const SizedBox(width: DshSpace.x6),
            Text(
              name.isEmpty ? context.t('sidebar.profile', zh: '个人') : name,
              style: DshType.xs13.copyWith(color: c.labelPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerButton extends StatelessWidget {
  const _DrawerButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);

    return Semantics(
      button: true,
      label: label,
      child: TgaGlassControlSurface(
        radius: 14,
        padding: EdgeInsets.zero,
        stateLayer: c.labelPrimary.withValues(alpha: TgaGlass.stateExpanded),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 16, color: c.labelPrimary),
                  const SizedBox(width: DshSpace.x6),
                  Text(
                    label,
                    style: DshType.s14m.copyWith(color: c.labelPrimary),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 42,
            margin: const EdgeInsets.symmetric(horizontal: DshSpace.x6),
            padding: const EdgeInsets.symmetric(horizontal: DshSpace.x10),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 18, color: c.labelSecondary),
                const SizedBox(width: DshSpace.x10),
                Expanded(
                  child: Text(
                    label,
                    style: DshType.s14.copyWith(color: c.labelPrimary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
