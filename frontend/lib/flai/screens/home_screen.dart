import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../design/dsh_tokens.dart';
import '../../design/dsh_widgets.dart';
import '../../design/muse_ia.dart';
import '../../design/tga_anchor_menu.dart';
import '../../design/tga_glass.dart';
import '../../design/tga_glass_controls.dart';
import '../../design/tga_sidebar_toggle.dart';
import '../../services/persona_store.dart';
import '../../services/pet_store.dart';
import '../../services/presence_store.dart';
import '../../ui/i18n/tga_strings.dart';
import '../../ui/pages/tga_calls_page.dart';
import '../../ui/pages/tga_persona_page.dart';
import '../../ui/pages/tga_profile_page.dart';
import '../../ui/pages/tga_settings_page.dart';
import '../../ui/panels/presence_sheet.dart';
import '../flows/chat/chat_experience_config.dart';
import '../flows/chat/screens/empty_chat_state.dart';
import '../flows/chat/voice_controller.dart';
import '../flows/chat/widgets/composer_v2.dart';
import '../flows/sidebar/command_palette.dart';
import '../flows/sidebar/screens/sidebar_drawer.dart';
import '../flows/sidebar/settings_config.dart';
import '../flows/sidebar/sidebar_config.dart';
import '../flows/shell/doubao_bottom_nav.dart';
import '../flows/shell/muse_tab_page.dart';
import '../routing/route_observer.dart';
import '../providers.dart';

class FlaiHomeScreen extends StatefulWidget {
  final SidebarConfig sidebarConfig;

  final ChatExperienceConfig chatExperienceConfig;

  final SettingsConfig settingsConfig;

  final UserProfile? userProfile;

  final List<ConversationItem> conversations;

  final List<ConversationItem> starredConversations;

  final String? activeConversationId;

  final Widget? chatContent;

  final FlaiSendHandler? onSendMessage;

  final bool isStreaming;
  final VoidCallback? onStopGeneration;

  final VoidCallback? onNewChat;

  final void Function(ConversationItem)? onConversationTap;

  final VoidCallback? onOpenSettings;

  final VoidCallback? onPresenceTap;

  final PresenceMode? presenceMode;

  const FlaiHomeScreen({
    super.key,
    required this.sidebarConfig,
    required this.chatExperienceConfig,
    required this.settingsConfig,
    this.userProfile,
    this.conversations = const [],
    this.starredConversations = const [],
    this.activeConversationId,
    this.chatContent,
    this.onSendMessage,
    this.isStreaming = false,
    this.onStopGeneration,
    this.onNewChat,
    this.onConversationTap,
    this.onOpenSettings,
    this.onPresenceTap,
    this.presenceMode,
  });

  @override
  State<FlaiHomeScreen> createState() => _FlaiHomeScreenState();
}

class _FlaiHomeScreenState extends State<FlaiHomeScreen> with RouteAware {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  final GlobalKey _moreKey = GlobalKey();

  bool _muted = false;
  bool _moreOpen = false;
  FlaiVoiceController? _voiceController;

  String _selectedTabKey = 'chat';

  // ── 固定在左上角的侧栏开关浮层 ──────────────────────────────
  final ValueNotifier<bool> _drawerOpenNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _toggleVisibleNotifier = ValueNotifier<bool>(true);
  OverlayEntry? _sidebarToggleEntry;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _initVoiceController();
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route is ModalRoute<void>) {
      // didChangeDependencies 可能多次触发，先退订避免重复订阅。
      appRouteObserver.unsubscribe(this);
      appRouteObserver.subscribe(this, route);
    }
    _installSidebarToggle();
  }

  // RouteAware：被二级页面覆盖时隐藏开关，返回主页时恢复。
  @override
  void didPushNext() {
    if (!mounted) return;
    _toggleVisibleNotifier.value = false;
  }

  @override
  void didPopNext() {
    if (!mounted) return;
    _toggleVisibleNotifier.value = true;
  }

  void _installSidebarToggle() {
    if (_sidebarToggleEntry != null) return;
    final OverlayState overlay = Overlay.of(context, rootOverlay: true);
    _sidebarToggleEntry = OverlayEntry(
      builder: (BuildContext ctx) => AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[
          _drawerOpenNotifier,
          _toggleVisibleNotifier,
        ]),
        builder: (BuildContext _, Widget? __) => TgaSidebarToggleOverlay(
          drawerOpen: _drawerOpenNotifier.value,
          visible: _toggleVisibleNotifier.value,
          onToggle: _toggleDrawer,
        ),
      ),
    );
    overlay.insert(_sidebarToggleEntry!);
  }

  void _toggleDrawer() {
    final ScaffoldState? scaffold = _scaffoldKey.currentState;
    if (scaffold == null) return;
    if (scaffold.isDrawerOpen) {
      scaffold.closeDrawer();
    } else {
      scaffold.openDrawer();
    }
  }

  void _initVoiceController() {
    if (_voiceController != null) return;
    if (!widget.chatExperienceConfig.enableVoice) return;

    final voiceProvider = FlaiProviders.of(context).voiceProvider;
    if (voiceProvider == null) return;

    _voiceController = FlaiVoiceController(
      provider: voiceProvider,
      onError: (message) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(TgaGlassSnackBar(content: Text(message)));
      },
    )..addListener(_onVoiceStateChanged);
  }

  void _onVoiceStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();

    HardwareKeyboard.instance.addHandler(_onGlobalKey);
  }

  bool _onGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final bool mod = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (!mod || event.logicalKey != LogicalKeyboardKey.keyK) return false;
    _openCommandPalette();
    return true;
  }

  PetStore? _petOf(BuildContext context) {
    try {
      return Provider.of<PetStore>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  String _agentName() {
    try {
      final PersonaStore p = Provider.of<PersonaStore>(context, listen: false);
      final String name = p.aiName.trim();
      return name.isEmpty ? 'TGA' : name;
    } on Object {
      return 'TGA';
    }
  }

  String? _avatarPath() {
    try {
      final PersonaStore p = Provider.of<PersonaStore>(context, listen: false);
      final String? path = p.avatarPath;
      if (path == null || path.trim().isEmpty) return null;
      return File(path).existsSync() ? path : null;
    } on Object {
      return null;
    }
  }

  Future<void> _openTopMenu() async {
    if (!mounted) return;
    final PresenceMode? mode = widget.presenceMode;
    final List<TgaAnchorMenuItem> items = <TgaAnchorMenuItem>[
      TgaAnchorMenuItem(
        icon: _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        label: _muted ? '取消静音' : '静音',
        trailing: SizedBox(
          width: 40,
          child: Switch(
            value: _muted,
            onChanged: (bool v) => setState(() => _muted = v),
          ),
        ),
        onTap: () => setState(() => _muted = !_muted),
      ),
      TgaAnchorMenuItem(
        icon: Icons.search_rounded,
        label: '搜索与命令',
        onTap: _openCommandPalette,
      ),
      if (widget.onNewChat != null)
        TgaAnchorMenuItem(
          icon: Icons.add_comment_outlined,
          label: context.t('sidebar.newChat', zh: '新会话'),
          onTap: () => widget.onNewChat!(),
        ),
      TgaAnchorMenuItem(
        icon: Icons.call_outlined,
        label: '打电话',
        onTap: _openCallPage,
      ),
      if (widget.onPresenceTap != null)
        TgaAnchorMenuItem(
          icon: presenceModeIcon(mode ?? PresenceMode.chat),
          label: context.t('presence.open', zh: '在场状态'),
          onTap: () => widget.onPresenceTap!(),
        ),
      TgaAnchorMenuItem(
        icon: Icons.person_outline,
        label: '个人资料',
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (BuildContext _) => const TgaProfilePage(),
            ),
          );
        },
      ),
      TgaAnchorMenuItem(
        icon: Icons.settings_outlined,
        label: context.t('sidebar.settings', zh: '设置'),
        onTap: () => _openSettings(context),
      ),
    ];
    if (mounted) setState(() => _moreOpen = true);
    try {
      await showTgaAnchorMenu<void>(
        context: context,
        anchorKey: _moreKey,
        items: items,
      );
    } finally {
      if (mounted) setState(() => _moreOpen = false);
    }
  }

  Future<void> _openCommandPalette() async {
    if (!mounted) return;

    _scaffoldKey.currentState?.closeDrawer();
    final PetStore? pet = _petOf(context);
    await showTgaCommandPalette(
      context,
      items: _effectiveSidebarConfig.commandItems,
      onSelect: _openNavItem,
      actions: <TgaCommandAction>[
        if (widget.onNewChat != null)
          TgaCommandAction(
            label: '新建会话',
            icon: Icons.add_comment_outlined,
            onTap: widget.onNewChat!,
          ),
        TgaCommandAction(
          label: '设置',
          icon: Icons.settings_outlined,
          onTap: () => _openSettings(context),
        ),
        TgaCommandAction(
          label: '个人资料',
          icon: Icons.person_outline,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (BuildContext _) => const TgaProfilePage(),
            ),
          ),
        ),
        if (pet != null)
          TgaCommandAction(
            label: pet.enabled ? '隐藏鹿灵桌宠' : '显示鹿灵桌宠',
            icon: Icons.pets_rounded,
            onTap: () => pet.setEnabled(!pet.enabled),
          ),
        if (pet != null && pet.enabled)
          TgaCommandAction(
            label: '唤回鹿灵到默认位置',
            icon: Icons.my_location_rounded,
            onTap: pet.resetPosition,
          ),
      ],
    );
  }

  void _openSettings(BuildContext context) {
    final VoidCallback? callback = widget.onOpenSettings;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => const TgaSettingsPage(),
      ),
    );
  }

  void _openNavItem(NavItem item) {
    if (item.labelKey == 'sidebar.calls') {
      _openCallPage();
      return;
    }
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
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _sidebarToggleEntry?.remove();
    _sidebarToggleEntry = null;
    _drawerOpenNotifier.dispose();
    _toggleVisibleNotifier.dispose();
    HardwareKeyboard.instance.removeHandler(_onGlobalKey);
    _voiceController?.removeListener(_onVoiceStateChanged);
    _voiceController?.dispose();
    super.dispose();
  }

  SidebarConfig get _effectiveSidebarConfig {
    return SidebarConfig(
      appName: widget.sidebarConfig.appName,
      appLogo: widget.sidebarConfig.appLogo,
      navItems: widget.sidebarConfig.navItems,
      commandItems: widget.sidebarConfig.commandItems,
      onOpenCommandPalette:
          widget.sidebarConfig.onOpenCommandPalette ?? _openCommandPalette,
      enableSearch: widget.sidebarConfig.enableSearch,
      topNavActions: widget.sidebarConfig.topNavActions,
      settingsConfig: widget.settingsConfig,
      onNewChat: widget.onNewChat ?? widget.sidebarConfig.onNewChat,
      onConversationTap:
          widget.onConversationTap ?? widget.sidebarConfig.onConversationTap,
      groupSessions: widget.sidebarConfig.groupSessions,
      onNewGroupChat: widget.sidebarConfig.onNewGroupChat,
      onGroupChatTap: widget.sidebarConfig.onGroupChatTap,
      onGroupChatDelete: widget.sidebarConfig.onGroupChatDelete,
      onConversationStar: widget.sidebarConfig.onConversationStar,
      onConversationRename: widget.sidebarConfig.onConversationRename,
      onConversationShare: widget.sidebarConfig.onConversationShare,
      onConversationDelete: widget.sidebarConfig.onConversationDelete,
    );
  }

  Widget _composer(BuildContext context) {
    final FlaiVoiceController? vc = _voiceController;
    return FlaiComposerV2(
      config: widget.chatExperienceConfig,
      onSend: widget.onSendMessage ?? ((_, __, ___) {}),
      isStreaming: widget.isStreaming,
      onStop: widget.onStopGeneration,
      isRecording: vc?.isRecording ?? false,
      isTranscribing: vc?.isTranscribing ?? false,
      voiceTranscript: vc?.lastTranscript,
      liveTranscript: vc?.liveTranscript,
      voiceTranscriptSeq: vc?.transcriptSeq ?? 0,
      amplitude: vc?.amplitude,
      onVoiceStart: vc != null ? () => vc.startRecording() : null,
      onVoiceStop: vc != null ? () => vc.stopRecording() : null,
      onVoiceCancel: vc != null ? () => vc.cancelRecording() : null,
      onCall: _openCallPage,
    );
  }

  void _onBottomNav(String key) {
    if (!mounted || key == _selectedTabKey) return;
    setState(() => _selectedTabKey = key);
  }

  Widget _buildMuseTabPage(SidebarConfig config) {
    final MuseTab? tab = museTabByKey(_selectedTabKey);
    if (tab == null) {
      return const SizedBox.shrink();
    }
    return MuseTabPage(
      tab: tab,
      navItems: <NavItem>[
        ...config.navItems,
        ...config.commandItems.where(
          (NavItem item) =>
              !config.navItems.any((NavItem n) => n.labelKey == item.labelKey),
        ),
      ],
      onOpen: _openNavItem,
      onMenu: () => _scaffoldKey.currentState?.openDrawer(),
    );
  }

  void _openCallPage() {
    unawaited(startDirectCall(context));
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final SidebarConfig effectiveConfig = _effectiveSidebarConfig;
    final bool hasActiveChat = widget.chatContent != null;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.transparent,
      drawerScrimColor: c.scrim,
      onDrawerChanged: (bool isOpen) => _drawerOpenNotifier.value = isOpen,
      bottomNavigationBar: TgaDoubaoNav(
        selectedKey: _selectedTabKey,
        onSelect: _onBottomNav,
      ),
      drawer: FlaiSidebarDrawer(
        config: effectiveConfig,
        userProfile: widget.userProfile,
        starred: widget.starredConversations,
        recents: widget.conversations,
        selectedConversationId: widget.activeConversationId,
      ),
      body: SafeArea(
        bottom: false,
        child: Container(
          color: Colors.transparent,
          child: _selectedTabKey == 'chat'
              ? Stack(
                  children: <Widget>[
                    // 内容铺满整块，顶部留出悬浮顶栏高度，首屏不被遮挡；
                    // 上滚时文字会进入顶栏毛玻璃区域并被渐隐（图二效果）。
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 104),
                        child: hasActiveChat
                            ? widget.chatContent!
                            : Column(
                                children: <Widget>[
                                  Expanded(
                                    child: FlaiEmptyChatState(
                                      config: widget.chatExperienceConfig,
                                      onSuggestion: widget.onSendMessage == null
                                          ? null
                                          : (String text) =>
                                              widget.onSendMessage!(
                                                text,
                                                false,
                                                false,
                                              ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      DshSpace.x16,
                                      0,
                                      DshSpace.x16,
                                      DshSpace.x4,
                                    ),
                                    child: _composer(context),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    // 悬浮顶栏置于最上层，头像 / 名字始终固定可见。
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _FloatingHeaderDock(
                        child: _MuseHeader(
                          name: _agentName(),
                          avatarPath: _avatarPath(),
                          onMenu: () =>
                              _scaffoldKey.currentState?.openDrawer(),
                          onMore: _openTopMenu,
                          moreKey: _moreKey,
                          moreOpen: _moreOpen,
                          onAvatarTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (BuildContext _) =>
                                    const TgaPersonaPage(),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                )
              : _buildMuseTabPage(effectiveConfig),
        ),
      ),
    );
  }
}

/// 悬浮顶栏底座：给头像行铺一层晶莹毛玻璃背景，并在底部接一段渐变
/// 裙边，让上滚的聊天文字在头像下缘自然淡出（对齐图二的悬浮 / 渐隐手感）。
class _FloatingHeaderDock extends StatelessWidget {
  const _FloatingHeaderDock({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return ClipRect(
      child: BackdropFilter(
        filter: TgaGlass.blurFilter(TgaGlass.barBlurSigma),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.bgBase.withValues(alpha: c.isDark ? 0.62 : 0.72),
            border: Border(
              bottom: BorderSide(
                color: c.isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.white.withValues(alpha: 0.5),
                width: 0.6,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              child,
              // 底部渐变裙边：由背景色过渡到透明，制造文字淡出效果。
              Container(
                height: 14,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      c.bgBase.withValues(alpha: 0.85),
                      c.bgBase.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MuseHeader extends StatelessWidget {
  const _MuseHeader({
    required this.name,
    required this.avatarPath,
    required this.onMenu,
    required this.onMore,
    required this.moreKey,
    required this.moreOpen,
    required this.onAvatarTap,
  });

  final String name;
  final String? avatarPath;
  final VoidCallback onMenu;
  final VoidCallback onMore;
  final GlobalKey moreKey;
  final bool moreOpen;
  final VoidCallback onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.x16,
        DshSpace.x8,
        DshSpace.x16,
        DshSpace.x4,
      ),
      child: SizedBox(
        // 头像 58 + 间距 2 + 名字胶囊约 28，预留足够高度避免 Column 被裁剪。
        height: 92,
        // 顶部对齐：头像顶点、左三杠开关顶点、右「更多」按钮顶点共用一条
        // 水平线（三者均在 padding.top=8 处起排），对齐图一标准。
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // 侧栏开关已提升为固定在窗口左上角的浮层，此处保留等宽等高占位，
            // 让浮层开关与本行左右按钮顶端严丝合缝地对齐。
            const SizedBox(width: DshDs.minTap, height: DshDs.minTap),
            Expanded(
              child: GestureDetector(
                onTap: onAvatarTap,
                child: Semantics(
                  header: true,
                  button: true,
                  label: '$name，点击更换形象',
                  // 用 Column  vertically 顺序排布（头像在上、名字在下），
                  // 不再用 Stack+Positioned 重叠，彻底避免名字被头像或裁
                  // 剪遮挡；顶点仍从顶部起排，与左右按钮保持同一水平线。
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      // 头像 58：顶端与左右按钮齐平。
                      _AgentAvatar(size: 58, avatarPath: avatarPath),
                      // 紧贴头像下缘（图二效果）。
                      const SizedBox(height: 2),
                      // 名字胶囊：独立一行、17 粗体、主题对比色，确保可见。
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: DshSpace.x14,
                          vertical: 3,
                        ),
                        decoration: TgaGlass.panel(context, radius: 999),
                        child: Text(
                          name,
                          style: DshType.subheadline15.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: c.labelPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            TgaGlassIconButton(
              key: moreKey,
              icon: Icons.more_horiz_rounded,
              tooltip: '更多',
              expanded: moreOpen,
              size: DshDs.minTap,
              onTap: onMore,
            ),
          ],
        ),
      ),
    );
  }
}

class _AgentAvatar extends StatelessWidget {
  const _AgentAvatar({required this.size, this.avatarPath});

  final double size;
  final String? avatarPath;

  @override
  Widget build(BuildContext context) {
    final Widget fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: const Color(0xFFF2E4CE),
      child: Padding(
        padding: EdgeInsets.all(size * 0.06),
        child: const Image(
          image: AssetImage('assets/brand/tga_mascot_avatar.webp'),
          fit: BoxFit.contain,
        ),
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF3A3A3C)
              : const Color(0xFFE5E5EA),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: avatarPath == null
          ? fallback
          : Image.file(
              File(avatarPath!),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => fallback,
            ),
    );
  }
}
