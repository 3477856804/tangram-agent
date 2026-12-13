import 'package:flutter/widgets.dart';

import '../../../services/group_chat_store.dart';
import 'settings_config.dart';

class NavItem {
  final IconData icon;

  final String labelKey;

  final Widget? page;

  final bool fullPage;

  const NavItem({
    required this.icon,
    required this.labelKey,
    this.page,
    this.fullPage = false,
  });
}

class UserProfile {
  final String name;

  final String email;

  final String? avatarUrl;

  final String initials;

  final String? workspaceLabel;

  const UserProfile({
    required this.name,
    required this.email,
    this.avatarUrl,
    required this.initials,
    this.workspaceLabel,
  });
}

class ConversationItem {
  final String id;

  final String title;

  final String preview;

  final DateTime timestamp;

  final bool isStarred;

  final int unreadCount;

  const ConversationItem({
    required this.id,
    required this.title,
    required this.preview,
    required this.timestamp,
    this.isStarred = false,
    this.unreadCount = 0,
  });

  ConversationItem copyWith({
    String? id,
    String? title,
    String? preview,
    DateTime? timestamp,
    bool? isStarred,
    int? unreadCount,
  }) {
    return ConversationItem(
      id: id ?? this.id,
      title: title ?? this.title,
      preview: preview ?? this.preview,
      timestamp: timestamp ?? this.timestamp,
      isStarred: isStarred ?? this.isStarred,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }
}

class SidebarConfig {
  final String appName;

  final Widget? appLogo;

  final List<NavItem> navItems;

  final List<NavItem> commandItems;

  final VoidCallback? onOpenCommandPalette;

  final bool enableSearch;

  final List<Widget> topNavActions;

  final SettingsConfig? settingsConfig;

  final VoidCallback? onNewChat;

  final void Function(ConversationItem)? onConversationTap;

  /// 群聊会话列表（独立于普通会话，见 GroupChatStore）。
  final List<GroupChatSession> groupSessions;

  /// 新建群聊：创建会话并打开群聊页（无参，异步创建会话）。
  final Future<void> Function()? onNewGroupChat;

  /// 打开一个已有群聊会话。
  final void Function(GroupChatSession)? onGroupChatTap;

  /// 删除一个群聊会话。
  final void Function(GroupChatSession)? onGroupChatDelete;

  final void Function(ConversationItem)? onConversationStar;

  final void Function(ConversationItem)? onConversationRename;

  final void Function(ConversationItem)? onConversationShare;

  final void Function(ConversationItem)? onConversationDelete;

  const SidebarConfig({
    required this.appName,
    this.appLogo,
    this.navItems = const [],
    this.commandItems = const [],
    this.onOpenCommandPalette,
    this.enableSearch = false,
    this.topNavActions = const [],
    this.settingsConfig,
    this.onNewChat,
    this.onConversationTap,
    this.groupSessions = const <GroupChatSession>[],
    this.onNewGroupChat,
    this.onGroupChatTap,
    this.onGroupChatDelete,
    this.onConversationStar,
    this.onConversationRename,
    this.onConversationShare,
    this.onConversationDelete,
  });
}
