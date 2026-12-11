import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/design/muse_ia.dart';
import 'package:tangram/flai/flows/shell/muse_tab_page.dart';
import 'package:tangram/flai/flows/sidebar/sidebar_config.dart';
import 'package:tangram/flai/flows/workspace/workspace_sections.dart';
import 'package:tangram/ui/i18n/tga_strings.dart';

Widget _app({
  required MuseTab tab,
  required List<NavItem> items,
  required void Function(NavItem) onOpen,
  required VoidCallback onMenu,
  TextScaler scaler = TextScaler.noScaling,
}) {
  return MediaQuery(
    data: MediaQueryData(textScaler: scaler),
    child: MaterialApp(
      localizationsDelegates: TgaL10n.delegates,
      supportedLocales: TgaL10n.supported,
      home: Scaffold(
        body: MuseTabPage(
          tab: tab,
          navItems: items,
          onOpen: onOpen,
          onMenu: onMenu,
        ),
      ),
    ),
  );
}

void main() {
  // 内容页要呈现分组内的全部真实入口，而不只是侧栏的高频子集。
  final List<NavItem> items = buildCommandNavItems();

  testWidgets('六个功能 Tab 的页头菜单与真实功能回调可用', (tester) async {
    for (final MuseTab tab in kMuseTabs.skip(1)) {
      NavItem? opened;
      bool menu = false;
      await tester.pumpWidget(_app(
        tab: tab,
        items: items,
        onOpen: (item) => opened = item,
        onMenu: () => menu = true,
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('muse-open-sidebar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('muse-open-sidebar')));
      expect(menu, isTrue);

      final Finder feature = find.byWidgetPredicate(
        (Widget widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('muse-feature-'),
      );
      if (feature.evaluate().isNotEmpty) {
        await tester.tap(feature.first);
        await tester.pump();
        expect(opened, isNotNull);
        expect(opened!.labelKey, isNotEmpty);
      }
    }
  });

  testWidgets('Library 窄屏大字体不溢出且所有网格项可滚动到达', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final MuseTab tab = kMuseTabs.firstWhere((t) => t.group == MuseTabGroup.library);
    final List<NavItem> library = items
        .where((item) => museGroupOf(item.labelKey) == MuseTabGroup.library)
        .toList();
    expect(library.length, 3, reason: '资源库当前为 artifacts/knowledge/mosaic 三个真实入口');

    await tester.pumpWidget(_app(
      tab: tab,
      items: items,
      onOpen: (_) {},
      onMenu: () {},
      scaler: const TextScaler.linear(1.6),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final NavItem item in library) {
      final Finder finder = find.byKey(ValueKey<String>('muse-feature-${item.labelKey}'));
      await tester.scrollUntilVisible(finder, 180, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget);
      expect(tester.takeException(), isNull);
      final Rect rect = tester.getRect(finder);
      expect(rect.width, lessThanOrEqualTo(320));
    }
  });
}
