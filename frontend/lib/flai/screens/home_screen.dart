import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../design/dsh_motion.dart';
import '../../design/dsh_tokens.dart';
import '../../design/dsh_widgets.dart';
import '../../services/pet_store.dart';
import '../../services/presence_store.dart';
import '../../ui/i18n/tga_strings.dart';
import '../../ui/pages/tga_calls_page.dart';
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

  /// 发送回调：文本 + 深度思考 / 智能搜索开关（见 composer_v2 的 FlaiSendHandler）。
  final FlaiSendHandler? onSendMessage;

  final VoidCallback? onNewChat;

  final void Function(ConversationItem)? onConversationTap;

  final VoidCallback? onOpenSettings;

  /// 打开「在场状态」底部弹窗的回调，由主流程注入。
  /// 为空时不渲染模式按钮，页面本身不直接依赖 Provider。
  final VoidCallback? onPresenceTap;

  /// 当前场景模式，仅用于切换顶栏按钮图标；由主流程随 PresenceStore 更新。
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
    this.onNewChat,
    this.onConversationTap,
    this.onOpenSettings,
    this.onPresenceTap,
    this.presenceMode,
  });

  @override
  State<FlaiHomeScreen> createState() => _FlaiHomeScreenState();
}

class _FlaiHomeScreenState extends State<FlaiHomeScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  FlaiVoiceController? _voiceController;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _initVoiceController();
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
        ).showSnackBar(SnackBar(content: Text(message)));
      },
    )..addListener(_onVoiceStateChanged);
  }

  void _onVoiceStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    // rakazo 式全局快捷键：⌘/Ctrl+K 随时唤起命令面板。
    HardwareKeyboard.instance.addHandler(_onGlobalKey);
  }

  bool _onGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final bool mod =
        HardwareKeyboard.instance.isControlPressed ||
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

  /// 命令面板：除内置核心外的全部真实页面 + 常用操作。
  Future<void> _openCommandPalette() async {
    if (!mounted) return;
    // 从抽屉里点搜索时先收起抽屉，避免页面 push 后抽屉还留在背后。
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

  /// 命令面板与侧栏共用的页面打开逻辑（整页 push，避免双标题栏）。
  void _openNavItem(NavItem item) {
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
      onConversationStar: widget.sidebarConfig.onConversationStar,
      onConversationRename: widget.sidebarConfig.onConversationRename,
      onConversationShare: widget.sidebarConfig.onConversationShare,
      onConversationDelete: widget.sidebarConfig.onConversationDelete,
    );
  }

  /// 顶栏标题：当前会话的标题；空会话时展示产品名，避免标题区留白。
  String _activeTitle() {
    final String appName = widget.sidebarConfig.appName.trim().isEmpty
        ? 'TGA'
        : widget.sidebarConfig.appName.trim();
    final String? id = widget.activeConversationId;
    if (id == null) return appName;
    for (final ConversationItem item in widget.conversations) {
      if (item.id == id && item.title.trim().isNotEmpty) return item.title;
    }
    return appName;
  }

  Widget _composer(BuildContext context) {
    final FlaiVoiceController? vc = _voiceController;
    return FlaiComposerV2(
      config: widget.chatExperienceConfig,
      onSend: widget.onSendMessage ?? ((_, __, ___) {}),
      isRecording: vc?.isRecording ?? false,
      isTranscribing: vc?.isTranscribing ?? false,
      voiceTranscript: vc?.lastTranscript,
      voiceTranscriptSeq: vc?.transcriptSeq ?? 0,
      amplitude: vc?.amplitude,
      onVoiceStart: vc != null ? () => vc.startRecording() : null,
      onVoiceStop: vc != null ? () => vc.stopRecording() : null,
      onVoiceCancel: vc != null ? () => vc.cancelRecording() : null,
      onCall: _openCallPage,
    );
  }

  /// 底部导航：对话留在本页，其余 4 个主入口打开真实页面。
  void _onBottomNav(String key) {
    if (key == 'chat') return;
    final NavItem? item = _navItemByKey(key);
    if (item != null) _openNavItem(item);
  }

  NavItem? _navItemByKey(String key) {
    for (final NavItem item in <NavItem>[
      ..._effectiveSidebarConfig.navItems,
      ..._effectiveSidebarConfig.commandItems,
    ]) {
      if (item.labelKey == key) return item;
    }
    return null;
  }

  void _openCallPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => const TgaCallsPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final SidebarConfig effectiveConfig = _effectiveSidebarConfig;
    final bool hasActiveChat = widget.chatContent != null;

    return Scaffold(
      key: _scaffoldKey,
      // 透明让全局液态玻璃背景图透出；消息气泡 / 输入区自带表面保证可读。
      backgroundColor: Colors.transparent,
      drawerScrimColor: c.scrim,
      // 豆包式底部导航：模型库 / 知识库 / 工作流 / 页面 全部从侧栏移到这里。
      bottomNavigationBar: TgaDoubaoNav(
        selectedKey: 'chat',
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
          // 透明背景：全局背景图 + 暗化遮罩在下方，毛玻璃卡片浮于其上。
          color: Colors.transparent,
          child: Column(
            children: <Widget>[
              // 顶栏（设计稿 2026-11-13）：白底圆形按钮 —— 菜单 · 标题 · 静音 · 新会话。
              SizedBox(
                height: 56,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DshSpace.x12),
                  child: Row(
                    children: <Widget>[
                      _CircleButton(
                        icon: Icons.menu_rounded,
                        tooltip: context.t('sidebar.openDrawer', zh: '打开侧边栏'),
                        semanticsLabel: context.t(
                          'sidebar.openDrawer',
                          zh: '打开侧边栏',
                        ),
                        onTap: () => _scaffoldKey.currentState?.openDrawer(),
                      ),
                      const SizedBox(width: DshSpace.x4),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: GestureDetector(
                            // 豆包式：点顶栏标题进入应用设置。
                            onTap: () => _openSettings(context),
                            behavior: HitTestBehavior.opaque,
                            child: Tooltip(
                              message: '应用设置',
                              child: AnimatedSwitcher(
                                duration: DshMotion.fast,
                                switchInCurve: DshMotion.standard,
                                layoutBuilder:
                                    (
                                      Widget? currentChild,
                                      List<Widget> previousChildren,
                                    ) {
                                      return Stack(
                                        alignment: Alignment.centerLeft,
                                        children: <Widget>[
                                          ...previousChildren,
                                          if (currentChild != null)
                                            currentChild,
                                        ],
                                      );
                                    },
                                child: Text(
                                  _activeTitle(),
                                  key: ValueKey<String>(_activeTitle()),
                                  style: DshType.s14m.copyWith(
                                    color: c.labelPrimary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      _CircleButton(
                        icon: Icons.call_outlined,
                        iconSize: 19,
                        tooltip: '打电话',
                        semanticsLabel: '打电话',
                        onTap: _openCallPage,
                      ),
                      const SizedBox(width: DshSpace.x2),
                      _CircleButton(
                        icon: Icons.search_rounded,
                        iconSize: 19,
                        tooltip: '搜索与命令（⌘/Ctrl+K）',
                        semanticsLabel: '搜索与命令',
                        onTap: _openCommandPalette,
                      ),
                      const SizedBox(width: DshSpace.x2),
                      ...effectiveConfig.topNavActions,
                      if (widget.onPresenceTap != null) ...<Widget>[
                        const SizedBox(width: DshSpace.x6),
                        _CircleButton(
                          icon: presenceModeIcon(
                            widget.presenceMode ?? PresenceMode.chat,
                          ),
                          iconSize: 19,
                          tooltip: context.t('presence.open', zh: '在场状态'),
                          semanticsLabel: context.t(
                            'presence.open',
                            zh: '在场状态',
                          ),
                          onTap: widget.onPresenceTap!,
                        ),
                      ],
                      const SizedBox(width: DshSpace.x6),
                      if (widget.onNewChat != null)
                        _CircleButton(
                          icon: Icons.add_rounded,
                          iconSize: 20,
                          tooltip: context.t('sidebar.newChat', zh: '新会话'),
                          semanticsLabel: context.t(
                            'sidebar.newChat',
                            zh: '新会话',
                          ),
                          onTap: widget.onNewChat!,
                        ),
                    ],
                  ),
                ),
              ),
              // rakazo 式发丝分隔线：让顶栏与内容分层，不加阴影。
              Container(height: 0.6, color: c.borderL2),
              if (hasActiveChat) ...<Widget>[
                Expanded(child: widget.chatContent!),
              ] else
                Expanded(
                  // 设计稿 2026-11-13：logo + 问候语在剩余空间居中，
                  // 输入区固定在屏幕底部。
                  child: Column(
                    children: <Widget>[
                      Expanded(
                        child: FlaiEmptyChatState(
                          config: widget.chatExperienceConfig,
                          // 空态快捷指令无开关语义，固定 false/false。
                          onSuggestion: widget.onSendMessage == null
                              ? null
                              : (String text) =>
                                    widget.onSendMessage!(text, false, false),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          DshSpace.x8,
                          0,
                          DshSpace.x8,
                          // 底部安全区由底部导航统一承担，这里只留呼吸间距。
                          DshSpace.x10,
                        ),
                        child: _composer(context),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶栏白底圆形图标按钮（设计稿 2026-11-13）：极淡投影，浮在蓝灰底上。
class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.onTap,
    this.iconSize = 18,
    this.tooltip,
    this.semanticsLabel,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double iconSize;
  final String? tooltip;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return DshPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      tooltip: tooltip,
      semanticsLabel: semanticsLabel ?? tooltip,
      haptic: true,
      child: Container(
        // rakazo 式扁平图标按钮：无圆形底、无投影，仅保留统一的点击热区。
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: iconSize, color: c.labelSecondary),
      ),
    );
  }
}
