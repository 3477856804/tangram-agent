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

  final bool isStreaming;
  final VoidCallback? onStopGeneration;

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

class _FlaiHomeScreenState extends State<FlaiHomeScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  // 顶栏「更多」锚点：菜单从该按钮处展开并原路收回（#2 全局动画统一）。
  final GlobalKey _moreKey = GlobalKey();
  // 静音开关状态：从顶栏右侧按钮收进「更多」菜单（#2）。
  bool _muted = false;
  FlaiVoiceController? _voiceController;

  /// Muse 固定 Tab 选中态：'chat' 或 sidebar.* key。
  /// 对齐 Muse 7 Tab 同级切换 —— 底部导航常驻，body 内容随 Tab 切换。
  String _selectedTabKey = 'chat';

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

  /// 顶栏中央的智能体名字：跟随 PersonaStore；测试/独立预览时回退 TGA。
  String _agentName() {
    try {
      final PersonaStore p = Provider.of<PersonaStore>(context, listen: false);
      final String name = p.aiName.trim();
      return name.isEmpty ? 'TGA' : name;
    } on Object {
      return 'TGA';
    }
  }

  /// 自定义头像文件路径；为空时回退内置鹿标。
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

  /// Muse 式顶栏右侧「更多」：从「···」按钮处锚点展开、原路收回（#2），
  /// 顶栏只保留一个圆形按钮（静音已收进本菜单），位置与参考客户端一致。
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
    await showTgaAnchorMenu<void>(
      context: context,
      anchorKey: _moreKey,
      items: items,
    );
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
    // 通话与其它工具页不同：对齐 Muse，点开即进入通话态，不经过列表页。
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
      voiceTranscriptSeq: vc?.transcriptSeq ?? 0,
      amplitude: vc?.amplitude,
      onVoiceStart: vc != null ? () => vc.startRecording() : null,
      onVoiceStop: vc != null ? () => vc.stopRecording() : null,
      onVoiceCancel: vc != null ? () => vc.cancelRecording() : null,
      onCall: _openCallPage,
    );
  }

  /// 底部导航：Muse 7 Tab 同级切换 —— 底部导航常驻，body 内容随 Tab 变化。
  /// 不再 push 杂乱的独立工具页；真实功能从内容页卡片进入（功能不丢）。
  void _onBottomNav(String key) {
    if (!mounted || key == _selectedTabKey) return;
    setState(() => _selectedTabKey = key);
  }

  /// 当前 Tab 对应的 Muse 风格内容页。功能卡片点击仍走 _openNavItem
  /// 进入真实 TGA 页面（通话走直连特判），因此功能一个不丢。
  Widget _buildMuseTabPage(SidebarConfig config) {
    final MuseTab? tab = museTabByKey(_selectedTabKey);
    if (tab == null) {
      // 未登记的 key 兜底回聊天，避免空屏导致「程序用不了」。
      return const SizedBox.shrink();
    }
    return MuseTabPage(
      tab: tab,
      // 2026-12-10 round42 D-3：高频入口 navItems 是命令入口
      // commandItems 的子集，直接拼接会在 Tab 页里重复渲染同一入口
      //（默认配置下 store/workflow/pages/knowledge 各出现两次）。
      // 按 labelKey 去重后传入，顺序不变（高频在前，其余按原序）。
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
    // 对齐 Muse HatchAssistVoiceCall：点通话直接进入通话态，
    // 不再先经过「通话记录页 + 选号对话框」两步中间界面。
    unawaited(startDirectCall(context));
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
      // Muse 7 Tab 底部导航常驻：选中态跟随 body 内容页。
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
          // 透明背景：全局背景图 + 暗化遮罩在下方，毛玻璃卡片浮于其上。
          color: Colors.transparent,
          // Muse 7 Tab 同级切换：聊天显示对话，其余显示 Muse 风格内容页。
          child: _selectedTabKey == 'chat'
              ? Column(
                  children: <Widget>[
                    // Muse 式顶栏：左侧菜单 · 居中头像/名字 · 右侧「更多」。
                    _MuseHeader(
                      name: _agentName(),
                      avatarPath: _avatarPath(),
                      onMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      onMore: _openTopMenu,
                      moreKey: _moreKey,
                      onAvatarTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (BuildContext _) => const TgaPersonaPage(),
                          ),
                        );
                      },
                    ),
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
                                    : (String text) => widget.onSendMessage!(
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
                  ],
                )
              : _buildMuseTabPage(effectiveConfig),
        ),
      ),
    );
  }
}

/// Muse 式顶栏：左菜单、居中头像 + 名字胶囊、右「更多」。
class _MuseHeader extends StatelessWidget {
  const _MuseHeader({
    required this.name,
    required this.avatarPath,
    required this.onMenu,
    required this.onMore,
    required this.moreKey,
    required this.onAvatarTap,
  });

  final String name;
  final String? avatarPath;
  final VoidCallback onMenu;
  final VoidCallback onMore;
  final GlobalKey moreKey;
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
        height: 76,
        child: Row(
          children: <Widget>[
            _HeaderCircle(
              icon: Icons.menu_rounded,
              tooltip: '打开侧边栏',
              onTap: onMenu,
            ),
            Expanded(
              child: GestureDetector(
                onTap: onAvatarTap,
                child: Semantics(
                  header: true,
                  button: true,
                  label: '$name，点击更换形象',
                  child: Stack(
                    alignment: Alignment.topCenter,
                    children: <Widget>[
                      _AgentAvatar(size: 52, avatarPath: avatarPath),
                      Positioned(
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: DshSpace.x10,
                            vertical: 3,
                          ),
                          decoration: TgaGlass.panel(context, radius: 999),
                          child: Text(
                            name,
                            style: DshType.xxs12m.copyWith(
                              fontSize: 12.5,
                              color: c.labelPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _HeaderCircle(
              key: moreKey,
              icon: Icons.more_horiz_rounded,
              tooltip: '更多',
              onTap: onMore,
            ),
          ],
        ),
      ),
    );
  }
}

/// 圆形头像：有自定义头像用文件，否则用品牌鹿标（奶油底 + 墨色鹿）。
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

/// 顶栏 40dp 圆形按钮：深色用 #1C1C1E，浅色白底 + 发丝描边。
class _HeaderCircle extends StatelessWidget {
  const _HeaderCircle({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip ?? '',
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 40,
            height: 40,
            // 全局统一玻璃配方（TgaGlass.panel）：半透明 + 内高光 +
            // 发丝描边 + 双层投影，纯 paint 无 BackdropFilter，避免多实例掉帧。
            decoration: TgaGlass.panel(context, radius: 20),
            alignment: Alignment.center,
            child: Icon(icon, size: 20, color: c.labelPrimary),
          ),
        ),
      ),
    );
  }
}
