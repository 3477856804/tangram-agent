import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tangram/design/tga_anchor_menu.dart';
import 'package:tangram/design/tga_glass.dart';
import 'package:tangram/design/tga_glass_controls.dart';
import 'package:tangram/flai/core/theme/flai_theme.dart';
import 'package:tangram/flai/flows/chat/chat_experience_config.dart';
import 'package:tangram/flai/flows/chat/widgets/attachment_menu.dart';
import 'package:tangram/flai/flows/sidebar/command_palette.dart';
import 'package:tangram/flai/flows/sidebar/screens/sidebar_drawer.dart';
import 'package:tangram/flai/flows/sidebar/sidebar_config.dart';
import 'package:tangram/services/background_store.dart';
import 'package:tangram/services/persona_store.dart';

Widget _frame({required Widget child}) {
  return ChangeNotifierProvider<BackgroundStore>(
    create: (_) => BackgroundStore(enabled: true),
    child: ChangeNotifierProvider<PersonaStore>.value(
      value: PersonaStore(),
      child: FlaiTheme(
        data: FlaiThemeData.light(),
        child: MaterialApp(
          home: Theme(
            data: ThemeData(useMaterial3: true),
            child: child,
          ),
        ),
      ),
    ),
  );
}

List<String> _scanViolations(WidgetTester tester) {
  final List<String> bad = <String>[];
  for (final Element element in tester.allElements) {
    int scopeDepth = 0;
    int backdropCount = 0;
    Widget? parentWidget;
    bool first = true;
    element.visitAncestorElements((Element ancestor) {
      if (first) {
        parentWidget = ancestor.widget;
        first = false;
      }
      if (ancestor.widget is TgaGlassScope) scopeDepth++;
      if (ancestor.widget is BackdropFilter) backdropCount++;
      return true;
    });
    final Widget widget = element.widget;
    if (scopeDepth > 1) {
      bad.add('glassDepth>1:${widget.runtimeType}');
    }
    if (backdropCount > 1) {
      bad.add('backdrop>1:${widget.runtimeType}');
    }
    if (widget is TgaLiquidGlass &&
        !widget.isolated &&
        scopeDepth > 0 &&
        (widget.opacity ?? 0) > 0.15) {
      bad.add('innerHeavyGlass:${widget.radius}');
    }
    if (widget is DecoratedBox &&
        widget.decoration is BoxDecoration &&
        scopeDepth > 0 &&
        parentWidget is! BackdropFilter) {
      final BoxDecoration decoration = widget.decoration as BoxDecoration;
      if (decoration.border != null ||
          (decoration.boxShadow?.isNotEmpty ?? false)) {
        bad.add('innerBorderedFrame:${decoration.border}');
      }
    }
  }
  return bad;
}

void _expectSingleFrame(WidgetTester tester) {
  final List<String> violations = _scanViolations(tester);
  expect(violations, isEmpty, reason: '框套框命中 ${violations.length} 处：$violations');
}

void _expectBareFields(WidgetTester tester) {
  for (final TextField field in tester.widgetList<TextField>(find.byType(TextField))) {
    expect(field.decoration?.border, InputBorder.none);
    expect(field.decoration?.enabledBorder, InputBorder.none);
    expect(field.decoration?.focusedBorder, InputBorder.none);
    expect(field.decoration?.filled, isFalse);
  }
}

void main() {
  testWidgets('single visible frame across glass widget tree', (WidgetTester tester) async {
    await tester.pumpWidget(
      _frame(
        child: Scaffold(
          body: Stack(
            children: <Widget>[
              TgaLiquidGlass(
                radius: 24,
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: <Widget>[
                    TgaGlassIconButton(icon: Icons.menu_rounded, onTap: () {}),
                    TgaGlassControlSurface(radius: 999, opacity: 0.08, child: const Text('深度思考')),
                    TgaTextField(
                      borderless: true,
                      decoration: const InputDecoration(hintText: '发消息或按住说话'),
                    ),
                  ],
                ),
              ),
              TgaLiquidGlass(
                radius: 999,
                isolated: true,
                padding: const EdgeInsets.all(6),
                child: const Text('松开发送'),
              ),
            ],
          ),
        ),
      ),
    );
    _expectSingleFrame(tester);
    _expectBareFields(tester);
  });

  testWidgets('anchor menu is one glass frame with interactive item states', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final GlobalKey anchorKey = GlobalKey();
    int taps = 0;
    await tester.pumpWidget(
      _frame(
        child: Scaffold(
          body: Builder(
            builder: (BuildContext context) {
              return Column(
                children: <Widget>[
                  KeyedSubtree(
                    key: anchorKey,
                    child: TgaGlassIconButton(
                      icon: Icons.more_horiz_rounded,
                      expanded: true,
                      onTap: () {
                        showTgaAnchorMenu<void>(
                          context: context,
                          anchorKey: anchorKey,
                          items: <TgaAnchorMenuItem>[
                            TgaAnchorMenuItem(icon: Icons.edit_outlined, label: '重命名', onTap: () => taps++),
                            TgaAnchorMenuItem(icon: Icons.share_outlined, label: '分享', onTap: () {}),
                            TgaAnchorMenuItem(
                              icon: Icons.delete_outline_rounded,
                              label: '删除',
                              destructive: true,
                              enabled: false,
                              onTap: () => taps += 100,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget);
    expect(tester.widgetList<TgaLiquidGlass>(find.byType(TgaLiquidGlass)).isNotEmpty, isTrue);
    _expectSingleFrame(tester);
    await tester.tap(find.text('删除'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(taps, 0);
    expect(find.text('重命名'), findsOneWidget);
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('drawer is transparent single glass frame', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey<ScaffoldState>();
    await tester.pumpWidget(
      _frame(
        child: Scaffold(
          key: scaffoldKey,
          drawer: const FlaiSidebarDrawer(
            config: SidebarConfig(
              appName: 'Tangram',
              enableSearch: true,
              navItems: <NavItem>[
                NavItem(icon: Icons.chat_bubble_outline_rounded, labelKey: 'nav.chat'),
              ],
            ),
          ),
          body: const SizedBox.shrink(),
        ),
      ),
    );
    scaffoldKey.currentState!.openDrawer();
    await tester.pumpAndSettle();
    final Iterable<TgaLiquidGlass> glasses = tester.widgetList<TgaLiquidGlass>(find.byType(TgaLiquidGlass));
    final TgaLiquidGlass drawerGlass = glasses.firstWhere((TgaLiquidGlass g) => g.borderRadius != null);
    expect(drawerGlass.tint, isNull);
    expect(drawerGlass.opacity, isNull);
    expect(tester.widgetList<TgaLiquidGlass>(find.byType(TgaLiquidGlass)).isNotEmpty, isTrue);
    _expectSingleFrame(tester);
  });

  testWidgets('command palette uses unique outer glass and bare search input', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _frame(
        child: Scaffold(
          body: Builder(
            builder: (BuildContext context) {
              return Center(
                child: TgaGlassButton(
                  onPressed: () {
                    showTgaCommandPalette(
                      context,
                      items: const <NavItem>[
                        NavItem(icon: Icons.chat_bubble_outline_rounded, labelKey: 'nav.chat'),
                      ],
                      actions: <TgaCommandAction>[
                        TgaCommandAction(label: '新对话', icon: Icons.add_comment_outlined, onTap: () {}),
                      ],
                      onSelect: (_) {},
                    );
                  },
                  child: const Text('打开'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('command-search')), findsOneWidget);
    expect(tester.widgetList<TgaLiquidGlass>(find.byType(TgaLiquidGlass)).isNotEmpty, isTrue);
    _expectSingleFrame(tester);
    _expectBareFields(tester);
  });

  testWidgets('attachment sheet single glass frame', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _frame(
        child: Scaffold(
          body: Builder(
            builder: (BuildContext context) {
              return Center(
                child: TgaGlassButton(
                  onPressed: () {
                    showAttachmentMenu(
                      context: context,
                      config: const ComposerConfig(),
                      onCall: () {},
                    );
                  },
                  child: const Text('打开附件'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开附件'));
    await tester.pumpAndSettle();
    expect(find.text('拍照'), findsOneWidget);
    expect(tester.widgetList<TgaLiquidGlass>(find.byType(TgaLiquidGlass)).isNotEmpty, isTrue);
    _expectSingleFrame(tester);
  });

  test('global glass tokens stay high-transmission', () {
    expect(TgaGlass.defaultBlurSigma, 20);
    expect(TgaGlass.defaultSaturation, 1.35);
    expect(TgaGlass.panelOpacityLight, 0.04);
    expect(TgaGlass.panelOpacityDark, 0.02);
    expect(TgaGlass.controlFillAlphaLight, 0.03);
    expect(TgaGlass.bezelWidth, 1.0);
  });
}
