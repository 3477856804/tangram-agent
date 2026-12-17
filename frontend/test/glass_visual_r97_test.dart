import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tangram/design/tga_anchor_menu.dart';
import 'package:tangram/design/tga_glass.dart';
import 'package:tangram/design/tga_glass_controls.dart';
import 'package:tangram/design/tga_design.dart';
import 'package:tangram/flai/core/theme/flai_theme.dart';
import 'package:tangram/flai/core/theme/tangram_palette.dart';
import 'package:tangram/flai/flows/sidebar/screens/sidebar_drawer.dart';
import 'package:tangram/flai/flows/sidebar/sidebar_config.dart';
import 'package:tangram/flai/flows/sidebar/command_palette.dart';
import 'package:tangram/flai/flows/auth/widgets/auth_text_field.dart';
import 'package:tangram/services/persona_store.dart';
import 'package:tangram/services/background_store.dart';
import 'package:tangram/ui/i18n/tga_strings.dart';

const Size _screen = Size(390, 844);

Widget _backdrop({
  required bool dark,
  required Widget child,
  GlobalKey? scaffoldKey,
  GlobalKey? captureKey,
}) {
  final ThemeData theme = dark ? TangramTheme.dark() : TangramTheme.light();
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'),
    ),
    locale: const Locale('zh', 'CN'),
    supportedLocales: TgaL10n.supported,
    localizationsDelegates: TgaL10n.delegates,
    builder: (BuildContext context, Widget? navigator) => RepaintBoundary(
      key: captureKey,
      child: navigator ?? const SizedBox.shrink(),
    ),
    home: FlaiTheme(
      data: dark ? FlaiThemeData.dark() : FlaiThemeData.light(),
      child: Scaffold(
        key: scaffoldKey,
        backgroundColor: dark
            ? const Color(0xFF101418)
            : const Color(0xFFE8EEF5),
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            CustomPaint(painter: _BackdropPainter(dark)),
            child,
          ],
        ),
      ),
    ),
  );
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..style = PaintingStyle.fill;
    paint.color = const Color(0xFF2F80ED);
    canvas.drawCircle(Offset(size.width * .78, 150), 120, paint);
    paint.color = const Color(0xFFF2994A);
    canvas.drawCircle(Offset(size.width * .18, 350), 150, paint);
    paint.color = const Color(0xFF27AE60);
    canvas.drawCircle(Offset(size.width * .75, 610), 130, paint);
    final TextPainter text = TextPainter(
      text: TextSpan(
        text: '背景模糊验收 R97\nABC 123 玻璃折射',
        style: TextStyle(
          fontSize: 30,
          fontWeight: FontWeight.bold,
          color: Colors.white.withValues(alpha: .82),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width - 30);
    text.paint(canvas, const Offset(18, 210));
  }

  @override
  bool shouldRepaint(covariant _BackdropPainter oldDelegate) =>
      oldDelegate.dark != dark;
}

void main() {
  final String? requestedDir = Platform.environment['TGA_SCREENSHOT_DIR'];
  final bool capture = requestedDir != null && requestedDir.isNotEmpty;
  final String dir = capture
      ? requestedDir
      : '${Directory.systemTemp.path}/tga-glass-r97';

  setUpAll(() async {
    if (capture) await Directory(dir).create(recursive: true);
    final File icons = File(
      '/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (await icons.exists()) {
      final Future<ByteData> data = icons.readAsBytes().then(
        (List<int> bytes) => ByteData.sublistView(Uint8List.fromList(bytes)),
      );
      final FontLoader loader = FontLoader('MaterialIcons')..addFont(data);
      await loader.load();
    }
    final File cjk = File(
      '/usr/share/fonts/opentype/noto-cjk-otf/NotoSansCJKsc-Regular.otf',
    );
    if (await cjk.exists()) {
      final Future<ByteData> data = cjk.readAsBytes().then(
        (List<int> bytes) => ByteData.sublistView(Uint8List.fromList(bytes)),
      );
      final FontLoader loader = FontLoader('NotoSansCJK')..addFont(data);
      await loader.load();
    }
  });

  Future<void> shot(WidgetTester tester, GlobalKey key, String name) async {
    if (!capture) return;
    await expectLater(find.byKey(key), matchesGoldenFile('$dir/$name.png'));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
  }

  Size glassSize(WidgetTester tester, Type contentType) {
    final Finder surface = find
        .ancestor(
          of: find.byType(contentType),
          matching: find.byType(TgaLiquidGlass),
        )
        .first;
    return tester.getSize(surface);
  }

  for (final bool dark in <bool>[false, true]) {
    final String mode = dark ? 'dark' : 'light';

    testWidgets('$mode 按钮、三点菜单、对话框与底部弹层', (WidgetTester tester) async {
      tester.view.physicalSize = _screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final GlobalKey shotKey = GlobalKey();
      final GlobalKey anchor = GlobalKey();
      final GlobalKey scaffold = GlobalKey();

      await tester.pumpWidget(
        _backdrop(
          dark: dark,
          scaffoldKey: scaffold,
          captureKey: shotKey,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      TgaGlassIconButton(
                        icon: Icons.menu_rounded,
                        tooltip: '打开侧边栏',
                        onTap: () {},
                      ),
                      const Spacer(),
                      TgaGlassIconButton(
                        key: anchor,
                        icon: Icons.more_horiz_rounded,
                        tooltip: '更多',
                        expanded: true,
                        onTap: () {},
                      ),
                      const SizedBox(width: 8),
                      TgaGlassIconButton(
                        icon: Icons.settings_rounded,
                        tooltip: '禁用示例',
                        enabled: false,
                        onTap: () {},
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),
                  TgaLiquidGlass(
                    radius: 22,
                    child: Text(
                      '统一玻璃面板\nblur=${TgaGlass.defaultBlurSigma} '
                      'border=${TgaGlass.bezelWidth}',
                      style: TextStyle(
                        color: dark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await shot(tester, shotKey, '$mode-controls');

      final BuildContext context = scaffold.currentContext!;
      unawaited(
        showTgaGlassDialog<void>(
          context: context,
          builder: (BuildContext ctx) => TgaGlassAlertDialog(
            title: const Text('玻璃对话框'),
            content: const Text('背景文字和色块应在面板后模糊，而不是被纯白卡片遮住。'),
            actions: <Widget>[
              TextButton(onPressed: () {}, child: const Text('取消')),
              FilledButton(onPressed: () {}, child: const Text('保存')),
            ],
          ),
        ),
      );
      await settle(tester);
      final Size dialogSize = glassSize(tester, TgaGlassAlertDialog);
      expect(dialogSize.height, lessThan(430));
      expect(dialogSize.height, greaterThan(120));
      expect(dialogSize.width, lessThanOrEqualTo(560));
      expect(tester.takeException(), isNull);
      await shot(tester, shotKey, '$mode-dialog');

      Navigator.of(context, rootNavigator: true).pop();
      await settle(tester);

      unawaited(
        showTgaGlassDialog<void>(
          context: context,
          builder: (BuildContext ctx) => TgaGlassAlertDialog(
            title: const Text('长表单回归'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (int i = 0; i < 18; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: TextField(
                      decoration: InputDecoration(labelText: '字段 ${i + 1}'),
                    ),
                  ),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      );
      await settle(tester);
      final Size longSize = glassSize(tester, TgaGlassAlertDialog);
      expect(longSize.height, lessThanOrEqualTo(_screen.height - 48));
      expect(tester.takeException(), isNull);
      Navigator.of(context, rootNavigator: true).pop();
      await settle(tester);

      unawaited(
        showTgaAnchorMenu<void>(
          context: context,
          anchorKey: anchor,
          items: <TgaAnchorMenuItem>[
            TgaAnchorMenuItem(
              icon: Icons.volume_up_rounded,
              label: '声音',
              onTap: () {},
            ),
            TgaAnchorMenuItem(
              icon: Icons.history_rounded,
              label: '历史记录',
              onTap: () {},
            ),
            TgaAnchorMenuItem(
              icon: Icons.delete_outline_rounded,
              label: '删除对话',
              destructive: true,
              onTap: () {},
            ),
          ],
        ),
      );
      await settle(tester);
      expect(find.text('删除对话'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsWidgets);
      await shot(tester, shotKey, '$mode-menu');
      Navigator.of(context, rootNavigator: true).pop();
      await settle(tester);

      unawaited(
        showTgaGlassSheet<void>(
          context: context,
          builder: (BuildContext ctx) => Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const SizedBox(height: 8),
              for (final String label in <String>['重命名', '分享', '删除'])
                ListTile(
                  leading: const Icon(Icons.more_horiz_rounded),
                  title: Text(label),
                  onTap: () {},
                ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
      await settle(tester);
      expect(find.text('分享'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await shot(tester, shotKey, '$mode-sheet');
      Navigator.of(context, rootNavigator: true).pop();
      await settle(tester);

      ScaffoldMessenger.of(context).showSnackBar(
        TgaGlassSnackBar(
          content: const Text('已保存到本机，玻璃反馈统一继承 token。'),
          duration: const Duration(seconds: 30),
        ),
      );
      await settle(tester);
      expect(find.text('已保存到本机，玻璃反馈统一继承 token。'), findsOneWidget);
      expect(find.byType(TgaLiquidGlass), findsWidgets);
      expect(tester.takeException(), isNull);
      await shot(tester, shotKey, '$mode-snackbar');
    });

    testWidgets('$mode Tooltip 与二级顶栏玻璃截图', (WidgetTester tester) async {
      tester.view.physicalSize = _screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final GlobalKey shotKey = GlobalKey();
      await tester.pumpWidget(
        _backdrop(
          dark: dark,
          captureKey: shotKey,
          child: MultiProvider(
            providers: <InheritedProvider<dynamic>>[
              ChangeNotifierProvider<PersonaStore>(
                create: (_) => PersonaStore(),
              ),
              ChangeNotifierProvider<BackgroundStore>(
                create: (_) => BackgroundStore(enabled: true),
              ),
            ],
            child: TgaPage(
              title: '记忆与偏好',
              actions: <Widget>[
                TgaGlassIconButton(
                  icon: Icons.more_horiz_rounded,
                  tooltip: '更多',
                  onTap: () {},
                ),
              ],
              child: Column(
                children: <Widget>[
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 12),
                      children: <Widget>[
                        for (int i = 0; i < 9; i++)
                          TgaCard(child: Text('滚动内容 $i：玻璃卡片与顶栏共享 token。')),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TgaGlassBarBackground), findsOneWidget);
      expect(find.byType(BackdropFilter), findsWidgets);
      await shot(tester, shotKey, '$mode-page-appbar');

      final Finder more = find.byTooltip('更多');
      final TestGesture gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await gesture.addPointer(location: Offset.zero);
      await gesture.moveTo(tester.getCenter(more));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('更多'), findsWidgets);
      expect(find.byType(TgaGlassTooltip), findsWidgets);
      await shot(tester, shotKey, '$mode-tooltip');
      await gesture.removePointer();
    });

    testWidgets('$mode 命令面板与登录输入框玻璃截图', (WidgetTester tester) async {
      tester.view.physicalSize = _screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final GlobalKey shotKey = GlobalKey();
      final TextEditingController controller = TextEditingController();
      addTearDown(controller.dispose);
      final List<NavItem> items = <NavItem>[
        const NavItem(icon: Icons.memory_rounded, labelKey: 'nav.memory'),
        const NavItem(icon: Icons.book_rounded, labelKey: 'nav.knowledge'),
      ];

      await tester.pumpWidget(
        _backdrop(
          dark: dark,
          captureKey: shotKey,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: AuthTextField(
                controller: controller,
                label: '邮箱',
                hintText: 'name@example.com',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TgaGlassControlSurface), findsWidgets);
      await shot(tester, shotKey, '$mode-auth-field');

      await tester.pumpWidget(
        _backdrop(
          dark: dark,
          captureKey: shotKey,
          child: Builder(
            builder: (BuildContext context) => Center(
              child: TgaGlassButton(
                child: const Text('打开命令面板'),
                onPressed: () => showTgaCommandPalette(
                  context,
                  items: items,
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开命令面板'));
      await tester.pumpAndSettle();
      expect(find.byType(TgaLiquidGlass), findsWidgets);
      expect(
        find.byKey(const ValueKey<String>('command-search')),
        findsOneWidget,
      );
      await shot(tester, shotKey, '$mode-command-palette');
    });

    testWidgets('$mode 裸输入框、下拉和禁用态共享冷透玻璃', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = _screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final GlobalKey shotKey = GlobalKey();
      String selected = '本地模型';
      await tester.pumpWidget(
        _backdrop(
          dark: dark,
          captureKey: shotKey,
          child: Center(
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const TgaTextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: '搜索记忆',
                      hintText: '输入关键词',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const TgaTextField(
                    enabled: false,
                    decoration: InputDecoration(labelText: '禁用输入'),
                  ),
                  const SizedBox(height: 12),
                  TgaDropdownButton<String>(
                    value: selected,
                    onChanged: (String? value) {
                      if (value != null) selected = value;
                    },
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(
                        value: '本地模型',
                        child: Text('本地模型'),
                      ),
                      DropdownMenuItem<String>(
                        value: '云端模型',
                        child: Text('云端模型'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TgaLiquidGlass), findsWidgets);
      await shot(tester, shotKey, '$mode-fields');
      await tester.tap(find.text('本地模型').last);
      await tester.pumpAndSettle();
      expect(find.text('云端模型'), findsOneWidget);
      final Rect menuRect = tester.getRect(find.byType(TgaLiquidGlass).last);
      expect(menuRect.right, lessThanOrEqualTo(_screen.width));
      expect(menuRect.bottom, lessThanOrEqualTo(_screen.height));
      await shot(tester, shotKey, '$mode-dropdown');
      await tester.tap(find.text('云端模型'));
      await tester.pumpAndSettle();
      expect(selected, '云端模型');
      expect(tester.takeException(), isNull);
    });

    testWidgets('$mode 旧页面 popup 菜单继承玻璃并真实选中', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = _screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final GlobalKey shotKey = GlobalKey();
      String selected = '';
      await tester.pumpWidget(
        _backdrop(
          dark: dark,
          captureKey: shotKey,
          child: Center(
            child: TgaPopupMenuButton<String>(
              tooltip: '更多操作',
              onSelected: (String value) => selected = value,
              itemBuilder: (BuildContext context) =>
                  <PopupMenuEntry<String>>[
                    const PopupMenuItem<String>(
                      value: 'edit',
                      child: Text('编辑'),
                    ),
                    const PopupMenuItem<String>(
                      value: 'delete',
                      child: Text('删除'),
                    ),
                  ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('编辑'), findsOneWidget);
      expect(find.byType(TgaLiquidGlass), findsWidgets);
      final Rect menuRect = tester.getRect(find.byType(TgaLiquidGlass).last);
      expect(menuRect.left, greaterThanOrEqualTo(0));
      expect(menuRect.right, lessThanOrEqualTo(_screen.width));
      expect(menuRect.top, greaterThanOrEqualTo(0));
      expect(menuRect.bottom, lessThanOrEqualTo(_screen.height));
      await shot(tester, shotKey, '$mode-popup-menu');
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(selected, 'delete');
      expect(tester.takeException(), isNull);
    });

    testWidgets('$mode 真实侧栏与会话搜索截图', (WidgetTester tester) async {
      tester.view.physicalSize = _screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final GlobalKey shotKey = GlobalKey();
      final GlobalKey<ScaffoldState> drawerKey = GlobalKey<ScaffoldState>();
      final PersonaStore persona = PersonaStore();
      final DateTime now = DateTime.now();

      await tester.pumpWidget(
        _backdrop(
          dark: dark,
          captureKey: shotKey,
          child: ChangeNotifierProvider<PersonaStore>.value(
            value: persona,
            child: Scaffold(
              key: drawerKey,
              backgroundColor: Colors.transparent,
              drawer: FlaiSidebarDrawer(
                config: SidebarConfig(
                  appName: 'TGA',
                  enableSearch: true,
                  onNewChat: () {},
                  onOpenCommandPalette: () {},
                  navItems: const <NavItem>[
                    NavItem(
                      icon: Icons.forum_outlined,
                      labelKey: 'sidebar.workspace',
                    ),
                    NavItem(
                      icon: Icons.memory_outlined,
                      labelKey: 'sidebar.memory',
                    ),
                    NavItem(
                      icon: Icons.school_outlined,
                      labelKey: 'sidebar.knowledge',
                    ),
                    NavItem(
                      icon: Icons.terminal_rounded,
                      labelKey: 'sidebar.sandbox',
                    ),
                  ],
                ),
                starred: <ConversationItem>[
                  ConversationItem(
                    id: 'star',
                    title: '本地训练链路',
                    preview: '训练、校验、回载',
                    timestamp: now.subtract(const Duration(minutes: 8)),
                    isStarred: true,
                  ),
                ],
                recents: <ConversationItem>[
                  ConversationItem(
                    id: 'recent',
                    title: '把上下文压缩再做一轮回归',
                    preview: '保留近期原文，旧消息按需召回',
                    timestamp: now.subtract(const Duration(hours: 2)),
                  ),
                ],
                selectedConversationId: 'recent',
              ),
              body: const Center(child: Text('侧栏验收')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      drawerKey.currentState!.openDrawer();
      await settle(tester);
      expect(find.byType(FlaiSidebarDrawer), findsOneWidget);
      expect(find.byType(BackdropFilter), findsWidgets);
      expect(tester.takeException(), isNull);
      await shot(tester, shotKey, '$mode-drawer');

      await tester.tap(find.byTooltip('搜索会话'));
      await settle(tester);
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);
      await shot(tester, shotKey, '$mode-drawer-search');
    });
  }
}
