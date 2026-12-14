import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../design/tga_design.dart';
import '../../services/background_store.dart';
import '../../services/cache_cleaner.dart';
import '../../services/persona_store.dart';
import '../../services/pet_store.dart';
import '../../services/update_service.dart';
import '../i18n/tga_strings.dart';
import '../voice_sheet.dart';
import 'tga_models_page.dart';
import 'tga_sphere_graph_page.dart';
import 'tga_training_page.dart';
import '../../design/tga_glass_controls.dart';

class TgaSettingsPage extends StatefulWidget {
  const TgaSettingsPage({super.key});

  @override
  State<TgaSettingsPage> createState() => _TgaSettingsPageState();
}

class _TgaSettingsPageState extends State<TgaSettingsPage> {

  String _version = UpdateService.currentVersion;

  final PetStore _petFallback = PetStore();

  PetStore _petOf(BuildContext context) {
    try {
      return context.watch<PetStore>();
    } on ProviderNotFoundException {
      return _petFallback;
    }
  }

  @override
  void initState() {
    super.initState();
    UpdateService.installedVersion().then((String v) {
      if (mounted) setState(() => _version = v);
    });
  }

  @override
  void dispose() {
    _petFallback.dispose();
    super.dispose();
  }

  Future<void> _checkUpdate() async {
    _toast(context, context.t('settings.checkUpdate') + '…');
    final UpdateInfo info = await UpdateService().checkLatest();
    if (!mounted) return;
    if (info.error != null) {
      _toast(context, '检查更新失败：${info.error}');
      return;
    }
    if (!info.available) {
      _toast(context, '${context.t('settings.latest')} v${info.current}');
      return;
    }
    await showTgaGlassDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => TgaSettingsUpdateDialog(info: info),
    );
  }

  Future<void> _clearCache() async {
    _toast(context, '正在清理…');
    final CacheCleanResult r = await CacheCleaner.clean();
    if (!mounted) return;
    _toast(
      context,
      r.fileCount == 0
          ? '没有可清理的缓存'
          : '已清理 ${r.fileCount} 个临时文件，释放 ${r.freedText}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final PersonaStore store = context.watch<PersonaStore>();
    final BackgroundStore bg = context.watch<BackgroundStore>();
    final PetStore pet = _petOf(context);
    return TgaPage(
      title: context.t('settings.title'),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Tga.pagePad, 4, Tga.pagePad, 40),
        children: <Widget>[

          TgaGroupTitle(context.t('settings.general')),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: <Widget>[
                TgaIconTile(
                  icon: Icons.notifications_none_rounded,
                  title: context.t('settings.notifications'),
                  subtitle: context.t('settings.notificationsSub'),
                  trailing: TgaSwitch(
                    value: store.permissionNotifications,
                    onChanged: (bool v) => store.setPermissionNotifications(v),
                  ),
                  showArrow: false,
                ),
                const TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.language_rounded,
                  iconBg: Tga.iconPurpleBg,
                  iconColor: Tga.iconPurple,
                  title: context.t('settings.language'),
                  subtitle: store.language,
                  onTap: () => _pickLanguage(context, store),
                ),
                const TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.volume_up_outlined,
                  iconBg: Tga.iconCyanBg,
                  iconColor: Tga.iconCyan,
                  title: context.t('settings.voice'),
                  subtitle: store.voiceName.isEmpty
                      ? '晓伊（微软 neural）'
                      : store.voiceName,
                  onTap: () => showTgaVoiceSheet(context),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),
          TgaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Tga.iconBlueBg,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.palette_outlined,
                        size: 18,
                        color: Tga.iconBlue,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(context.t('settings.theme'), style: Tga.body),
                  ],
                ),
                const SizedBox(height: 14),
                TgaSegmented<String>(
                  items: const <String>['跟随系统', '浅色', '深色'],
                  value: store.themeMode,
                  labelOf: (String s) => switch (s) {
                    '跟随系统' => context.t('settings.themeSystem'),
                    '浅色' => context.t('settings.themeLight'),
                    _ => context.t('settings.themeDark'),
                  },
                  onChanged: (String v) => store.setThemeMode(v),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TgaIconTile(
                  icon: Icons.wallpaper_rounded,
                  iconBg: Tga.iconCyanBg,
                  iconColor: Tga.iconCyan,
                  title: '液态玻璃背景',
                  subtitle: bg.enabled
                      ? '纯色底 · 玻璃强度 ${bg.intensityLabel}'
                      : '已关闭（使用主题纯色）',
                  trailing: TgaSwitch(
                    value: bg.enabled,
                    onChanged: (bool v) => bg.setEnabled(v),
                  ),
                  showArrow: false,
                ),
                const TgaTileDivider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.blur_on_rounded,
                        size: 18,
                        color: Tga.iconCyan,
                      ),
                      const SizedBox(width: 12),
                      Text('玻璃强度', style: Tga.body),
                      const Spacer(),
                      Text(bg.intensityLabel, style: Tga.sub),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: TgaSegmented<int>(
                    items: const <int>[0, 1, 2],
                    value: bg.intensity,
                    labelOf: (int i) => BackgroundStore.intensityLabels[i],
                    onChanged: (int i) => bg.setIntensity(i),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: Text(
                    '柔和档让输入框底色更实，强烈档让背景透出更多。关闭后使用纯色。',
                    style: Tga.caption,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),

          const SizedBox(height: 12),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: <Widget>[
                TgaIconTile(
                  icon: Icons.pets_rounded,
                  iconBg: Tga.iconGoldBg,
                  iconColor: Tga.iconGold,
                  title: '鹿灵桌宠',
                  subtitle: pet.enabled
                      ? (pet.sleeping ? '已启用 · 正在睡觉' : '已启用 · 可拖动互动')
                      : '已隐藏（不影响对话与沙箱）',
                  trailing: TgaSwitch(
                    value: pet.enabled,
                    onChanged: (bool v) => pet.setEnabled(v),
                  ),
                  showArrow: false,
                ),
                if (pet.enabled) ...<Widget>[
                  const TgaTileDivider(),
                  TgaIconTile(
                    icon: Icons.my_location_rounded,
                    iconBg: Tga.iconCyanBg,
                    iconColor: Tga.iconCyan,
                    title: '唤回默认位置',
                    subtitle: '同时唤醒鹿灵并恢复右下角停靠',
                    onTap: () => pet.resetPosition(),
                  ),
                ],
              ],
            ),
          ),

          TgaGroupTitle(context.t('settings.modelService')),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: <Widget>[
                TgaIconTile(
                  icon: Icons.hub_outlined,
                  iconBg: Tga.iconPurpleBg,
                  iconColor: Tga.iconPurple,
                  title: context.t('settings.defaultModel'),
                  subtitle: 'agent = model + harness',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (BuildContext _) => const TgaModelsPage(),
                    ),
                  ),
                ),
                const TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.api_outlined,
                  title: context.t('settings.apiService'),
                  subtitle: '本地加密存储，不落盘明文',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (BuildContext _) => const TgaTrainingPage(),
                    ),
                  ),
                ),
                const TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.memory_outlined,
                  iconBg: Tga.iconCyanBg,
                  iconColor: Tga.iconCyan,
                  title: context.t('settings.onDevice'),
                  subtitle: 'GGUF · llamadart',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (BuildContext _) => const TgaModelsPage(),
                    ),
                  ),
                ),
              ],
            ),
          ),

          TgaGroupTitle(context.t('settings.data')),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: <Widget>[
                TgaIconTile(
                  icon: Icons.storage_outlined,
                  iconBg: Tga.iconGoldBg,
                  iconColor: Tga.iconGold,
                  title: context.t('settings.localData'),
                  subtitle: '记忆 / 图谱 / 日记存于本机',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (BuildContext _) => const TgaSphereGraphPage(),
                    ),
                  ),
                ),
                const TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.system_update_outlined,
                  title: context.t('settings.checkUpdate'),
                  subtitle: '更新源 GitHub Releases · 启动时自动检查一次',
                  onTap: _checkUpdate,
                ),
                const TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.cleaning_services_outlined,
                  iconBg: Tga.iconPinkBg,
                  iconColor: Tga.iconPink,
                  title: context.t('settings.clearCache'),
                  subtitle: '清理临时文件，不动用户数据',
                  onTap: _clearCache,
                ),
              ],
            ),
          ),

          TgaGroupTitle(context.t('settings.about')),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: <Widget>[
                TgaIconTile(
                  icon: Icons.tag_rounded,
                  iconBg: Tga.iconCyanBg,
                  iconColor: Tga.iconCyan,
                  title: context.t('settings.version'),
                  subtitle: 'v$_version',
                  onTap: _showAboutCard,
                ),
                const TgaTileDivider(),
                TgaIconTile(
                  icon: Icons.favorite_rounded,
                  iconBg: Tga.iconPinkBg,
                  iconColor: Tga.iconPink,
                  title: context.t('settings.sponsor'),
                  subtitle: '赞助 TGA，让鹿跑得更快',
                  onTap: _showSponsorSheet,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: Text(context.t('settings.tagline'), style: Tga.caption),
          ),
        ],
      ),
    );
  }

  void _showAboutCard() {
    showTgaGlassDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (BuildContext ctx) => const _AboutBrandCard(),
    );
  }

  void _showSponsorSheet() {
    showTgaGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => const _SponsorSheet(),
    );
  }
}

const String kSponsorWxLink =
    'wxp://f2f0XhTuzRTVM8i1MTxPMMzXkFYr08Zp5CHTPbjV1LNvQyY';

void _toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      TgaGlassSnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(12),
      ),
    );
}

Future<void> _pickLanguage(BuildContext context, PersonaStore store) async {
  final String? picked = await showTgaGlassDialog<String>(
    context: context,
    builder: (BuildContext ctx) => TgaGlassSimpleDialog(
      title: const Text('语言 / Language'),
      backgroundColor: Tga.card,
      children: <Widget>[
        for (final String lang in const <String>['简体中文', '繁體中文', 'English'])
          RadioMenuButton<String>(
            value: lang,
            groupValue: store.language,
            onChanged: (String? v) => Navigator.of(ctx).pop(v),
            child: Text(lang),
          ),
      ],
    ),
  );
  if (picked != null && picked != store.language) {
    store.setLanguage(picked);
  }
}

class _AboutBrandCard extends StatelessWidget {
  const _AboutBrandCard();

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Tga.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Tga.divider),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[

            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Tga.primary.withValues(alpha: 0.22),
                    Tga.purple.withValues(alpha: 0.12),
                    Tga.cyan.withValues(alpha: 0.10),
                  ],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(

                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: Tga.primary, width: 2),
                      boxShadow: <BoxShadow>[Tga.softShadow],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Image.asset(
                        'assets/brand/tga_mascot_avatar.webp',
                        fit: BoxFit.contain,

                        errorBuilder: (_, __, ___) => Icon(
                          Icons.pets_rounded,
                          size: 62,
                          color: Tga.primary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('TGA · Tangram Agent', style: Tga.h1),
                  const SizedBox(height: 4),
                  Text('檀阁瑞木 · 让每个人拥有自己的模型', style: Tga.sub),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  FutureBuilder<String>(
                    future: UpdateService.installedVersion(),
                    builder: (BuildContext _, AsyncSnapshot<String> s) =>
                        Column(
                          children: <Widget>[
                            _infoRow(
                              icon: Icons.widgets_rounded,
                              iconBg: Tga.iconBlueBg,
                              iconFg: Tga.iconBlue,
                              keyLabel: '产品',
                              value: 'tangram-agent（TGA）',
                            ),
                            _infoRow(
                              icon: Icons.memory_rounded,
                              iconBg: Tga.iconPurpleBg,
                              iconFg: Tga.iconPurple,
                              keyLabel: '内核',
                              value: 'agent = model + harness',
                            ),
                            _infoRow(
                              icon: Icons.tag_rounded,
                              iconBg: Tga.iconCyanBg,
                              iconFg: Tga.iconCyan,
                              keyLabel: '版本',
                              value:
                                  'v${s.data ?? UpdateService.currentVersion}',
                            ),
                            _infoRow(
                              icon: Icons.auto_awesome_rounded,
                              iconBg: Tga.iconGoldBg,
                              iconFg: Tga.iconGold,
                              keyLabel: '能力',
                              value: '工作蒸馏 · 产出私人模型',
                            ),
                          ],
                        ),
                  ),
                  const SizedBox(height: 12),
                  TgaGlassButton(
                    kind: TgaGlassButtonKind.filled,
                    style: FilledButton.styleFrom(
                      backgroundColor: Tga.primary,
                      foregroundColor: Tga.onPrimary,
                      minimumSize: const Size.fromHeight(44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      context.t('common.close', zh: '关闭'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow({
    required IconData icon,
    required Color iconBg,
    required Color iconFg,
    required String keyLabel,
    required String value,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Tga.bgSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Tga.divider.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 16, color: iconFg),
          ),
          const SizedBox(width: 10),
          Container(
            width: 1,
            height: 18,
            color: Tga.divider.withValues(alpha: 0.7),
          ),
          const SizedBox(width: 10),
          Text(
            keyLabel,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Tga.textDim,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: Tga.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SponsorSheet extends StatelessWidget {
  const _SponsorSheet();

  Future<void> _openWeChat(BuildContext context) async {
    final Uri uri = Uri.parse(kSponsorWxLink);
    bool ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      ok = false;
    }
    if (!ok && context.mounted) {
      _toast(context, '本机未能直接拉起微信识别，请截图后用微信扫一扫');
    }
  }

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.5,
        maxChildSize: 0.92,
        builder: (BuildContext ctx, ScrollController ctrl) => Container(
          decoration: BoxDecoration(
            color: Tga.card,
            borderRadius: BorderRadius.circular(20),
          ),
          child: ListView(
            controller: ctrl,
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '赞助 TGA',
                      style: Tga.h2,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: Icon(Icons.close_rounded, color: Tga.textSub),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: QrImageView(
                    data: kSponsorWxLink,
                    size: 220,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '微信「扫一扫」识别上方二维码即可赞助；'
                '或点击下方按钮尝试直接拉起微信。',
                style: Tga.sub,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              TgaGlassButton.icon(
                kind: TgaGlassButtonKind.filled,
                style: FilledButton.styleFrom(
                  backgroundColor: Tga.green,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(46),
                ),
                icon: const Icon(Icons.wechat_rounded),
                label: const Text('打开微信识别'),
                onPressed: () => _openWeChat(ctx),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TgaSettingsUpdateDialog extends StatefulWidget {
  const TgaSettingsUpdateDialog({super.key, required this.info});

  final UpdateInfo info;

  @override
  State<TgaSettingsUpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<TgaSettingsUpdateDialog> {
  bool _downloading = false;
  bool _installerStarted = false;
  bool _pendingPermission = false;
  int _received = 0;
  int _total = 0;
  String? _error;
  final Stopwatch _watch = Stopwatch();

  String get _speed {
    if (!_watch.isRunning || _watch.elapsedMilliseconds < 500) return '';
    final double mbps =
        _received / 1048576.0 / (_watch.elapsedMilliseconds / 1000.0);
    return ' · ${mbps.toStringAsFixed(1)} MB/s';
  }

  Future<void> _startDownload() async {
    setState(() {
      _downloading = true;
      _error = null;
      _pendingPermission = false;
      _received = 0;
      _total = widget.info.size ?? 0;
      _watch
        ..reset()
        ..start();
    });
    final InstallOutcome outcome = await UpdateService().downloadAndInstall(
      widget.info,
      onProgress: (int received, int total) {
        if (mounted) {
          setState(() {
            _received = received;
            if (total > 0) _total = total;
          });
        }
      },
    );
    _watch.stop();
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _installerStarted = outcome.ok;
      _pendingPermission = outcome.pendingPermission;
      _error = outcome.ok ? null : (outcome.error ?? '未知错误');
    });
    if (outcome.ok) {

      Future<void>.delayed(const Duration(milliseconds: 900), () {
        if (mounted) Navigator.of(context).pop();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final UpdateInfo info = widget.info;
    final List<Widget> content;
    final List<Widget> actions;
    if (_downloading) {
      content = <Widget>[
        Text('正在下载 v${info.latest}…'),
        const SizedBox(height: 12),
        LinearProgressIndicator(
          value: _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null,
        ),
        const SizedBox(height: 8),
        Text(
          '${_received > 0 ? UpdateService.formatSize(_received) : '0 B'} / '
          '${_total > 0 ? UpdateService.formatSize(_total) : '大小未知'}$_speed',
          style: Tga.caption,
        ),
      ];
      actions = const <Widget>[];
    } else if (_installerStarted) {
      content = <Widget>[Text('下载完成，已调起系统安装器：请在弹窗中确认覆盖安装（不卸载、数据保留）。')];
      actions = <Widget>[
        TgaGlassButton(
          kind: TgaGlassButtonKind.text,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ];
    } else if (_pendingPermission) {
      content = <Widget>[
        Text(
          'APK 已下载完成。系统尚未允许本应用「安装未知应用」，'
          '已跳转到授权页——请开启后回到设置页再点「检查更新 → 立即下载」，'
          '已下载的 APK 会直接复用，不会重复下载。',
        ),
      ];
      actions = <Widget>[
        TgaGlassButton(
          kind: TgaGlassButtonKind.text,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ];
    } else if (_error != null) {
      content = <Widget>[Text('下载 / 安装失败：$_error')];
      actions = <Widget>[
        TgaGlassButton(
          kind: TgaGlassButtonKind.text,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('以后再说'),
        ),
        TgaGlassButton(
      kind: TgaGlassButtonKind.filled,onPressed: _startDownload, child: const Text('重试')),
      ];
    } else {
      content = <Widget>[
        Text(
          'v${info.current} → v${info.latest} · '
          '安装包 ${UpdateService.formatSize(info.size)}',
        ),

        const SizedBox(height: 12),
        Text('更新说明', style: Tga.body),
        const SizedBox(height: 4),
        Text(UpdateService.releaseNotes, style: Tga.caption),
      ];
      actions = <Widget>[
        TgaGlassButton(
          kind: TgaGlassButtonKind.text,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('以后再说'),
        ),
        TgaGlassButton(
      kind: TgaGlassButtonKind.filled,onPressed: _startDownload, child: const Text('立即下载')),
      ];
    }
    return TgaGlassAlertDialog(
      backgroundColor: Tga.card,
      title: Text(
        _downloading
            ? '下载更新'
            : (_installerStarted || _pendingPermission
                  ? '更新'
                  : '发现新版本 v${info.latest}'),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: content,
      ),
      actions: actions,
    );
  }
}
