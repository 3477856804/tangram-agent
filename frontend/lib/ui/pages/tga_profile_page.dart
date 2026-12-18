import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/tga_design.dart';
import '../../services/announcements.dart';
import '../../services/persona_store.dart';
import '../../services/update_service.dart';
import '../i18n/tga_strings.dart';
import '../voice_sheet.dart';
import 'tga_agents_page.dart';
import 'tga_messages_page.dart';
import 'tga_persona_page.dart';
import 'tga_settings_page.dart';
import 'tga_works_page.dart';
import '../../design/tga_glass_controls.dart';

class TgaProfilePage extends StatefulWidget {
  const TgaProfilePage({super.key});

  @override
  State<TgaProfilePage> createState() => _TgaProfilePageState();
}

class _TgaProfilePageState extends State<TgaProfilePage> {
  bool _hasUnread = false;
  String _version = '';

  @override
  void initState() {
    super.initState();
    _loadUnread();
    _loadVersion();
  }

  Future<void> _loadUnread() async {
    final int n = await Announcements.unreadCount();
    if (!mounted) return;
    setState(() => _hasUnread = n > 0);
  }

  Future<void> _loadVersion() async {
    final String v = await UpdateService.installedVersion();
    if (!mounted) return;
    setState(() => _version = v);
  }

  void _push(Widget page) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (BuildContext _) => page));
  }

  @override
  Widget build(BuildContext context) {
    final PersonaStore store = context.watch<PersonaStore>();
    return TgaPage(
      title: context.t('profile.title'),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Tga.pagePad, 8, Tga.pagePad, 40),
        children: <Widget>[
          Builder(
            builder: (BuildContext context) {
              final String? avatar = store.avatarPath;
              final File? custom = (avatar != null && File(avatar).existsSync())
                  ? File(avatar)
                  : null;
              return TgaCard(
                onTap: () => _push(const TgaPersonaPage()),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 20,
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: <Color>[Tga.iconBlue, Tga.iconPurple],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        shape: BoxShape.circle,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: custom != null
                          ? Image.file(
                              custom,
                              width: 58,
                              height: 58,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Image.asset(
                                'assets/brand/tga_mascot_avatar.webp',
                                width: 58,
                                height: 58,
                                fit: BoxFit.cover,
                              ),
                            )
                          : Image.asset(
                              'assets/brand/tga_mascot_avatar.webp',
                              width: 58,
                              height: 58,
                              fit: BoxFit.cover,
                            ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(store.aiName, style: Tga.h2),
                          const SizedBox(height: 4),
                          Text('本地 AI 使用者 · 模型与数据都归自己', style: Tga.sub),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: Tga.textDim),
                  ],
                ),
              );
            },
          ),

          const SizedBox(height: 14),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Row(
              children: <Widget>[
                _Entry(
                  icon: Icons.folder_copy_outlined,
                  label: context.t('profile.works'),
                  bg: Tga.iconBlueBg,
                  fg: Tga.iconBlue,
                  onTap: () => _push(const TgaWorksPage()),
                ),
                _Entry(
                  icon: Icons.smart_toy_outlined,
                  label: context.t('profile.agents'),
                  bg: Tga.iconPurpleBg,
                  fg: Tga.iconPurple,
                  onTap: () => _push(const TgaAgentsPage()),
                ),
                _Entry(
                  icon: Icons.mark_chat_unread_outlined,
                  label: context.t('profile.messages'),
                  bg: Tga.iconCyanBg,
                  fg: Tga.iconCyan,
                  badge: _hasUnread,
                  onTap: () => _push(const TgaMessagesPage()),
                ),
              ],
            ),
          ),

          const TgaGroupTitle('偏好'),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: <Widget>[
                TgaIconTile(
                  icon: Icons.color_lens_outlined,
                  title: '外观设置',
                  subtitle: store.themeMode,
                  onTap: () => _pickTheme(context, store),
                ),
                TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.record_voice_over_outlined,
                  iconBg: Tga.iconPurpleBg,
                  iconColor: Tga.iconPurple,
                  title: context.t('settings.voice'),
                  subtitle: '标准女声',
                  onTap: () => showTgaVoiceSheet(context),
                ),
              ],
            ),
          ),

          const TgaGroupTitle('其他'),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: TgaIconTile(
              icon: Icons.settings_outlined,
              iconBg: Tga.iconBlueBg,
              iconColor: Tga.iconBlue,
              title: context.t('settings.title'),
              subtitle: '通用 / 模型与服务 / 数据 / 关于',
              onTap: () => _push(const TgaSettingsPage()),
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: Text(
              _version.isEmpty ? 'tangram-agent' : 'tangram-agent · $_version',
              style: Tga.caption,
            ),
          ),
        ],
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
    required this.onTap,
    this.badge = false,
  });
  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;

  final bool badge;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Icon(icon, size: 22, color: fg),
                ),
                if (badge)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: Tga.red,
                        shape: BoxShape.circle,
                        border: Border.all(color: Tga.card, width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 9),
            Text(label, style: Tga.sub.copyWith(color: Tga.text)),
          ],
        ),
      ),
    );
  }
}

Future<void> _pickTheme(BuildContext context, PersonaStore store) async {
  final String? picked = await showTgaGlassDialog<String>(
    context: context,
    builder: (BuildContext ctx) => TgaGlassSimpleDialog(
      title: const Text('外观设置'),
      children: <Widget>[
        for (final String mode in const <String>['跟随系统', '浅色', '深色'])
          RadioMenuButton<String>(
            value: mode,
            groupValue: store.themeMode,
            onChanged: (String? v) => Navigator.of(ctx).pop(v),
            child: Text(mode),
          ),
      ],
    ),
  );
  if (picked != null && picked != store.themeMode) {
    store.setThemeMode(picked);
  }
}
