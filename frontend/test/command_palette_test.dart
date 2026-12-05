import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/flai/flows/sidebar/command_palette.dart';
import 'package:tangram/flai/flows/sidebar/sidebar_config.dart';
import 'package:tangram/flai/flows/workspace/workspace_sections.dart';

/// 精简导航 + 命令面板的真实行为：侧栏只留主要入口，其余仍能通过
/// 命令面板进入；内置核心（插件内核 / Super Agent / 沙箱）两边都不出现。
void main() {
  List<String> keysOf(List<NavItem> items) =>
      items.map((NavItem i) => i.labelKey).toList();

  test('侧栏只保留主要入口且永远剔除内置核心', () {
    final List<NavItem> primary = buildPrimaryNavItems();
    expect(primary.length, inInclusiveRange(3, 8));
    expect(keysOf(primary), contains('sidebar.store'));
    expect(keysOf(primary), isNot(contains('sidebar.sandbox')));
    expect(keysOf(primary), isNot(contains('sidebar.training')));
  });

  test('命令面板保留全部真实页面，但不含内置核心', () {
    final List<NavItem> all = buildCommandNavItems();
    final List<String> keys = keysOf(all);
    expect(keys.length, greaterThan(buildPrimaryNavItems().length));
    expect(keys, contains('sidebar.training'));
    expect(keys, contains('sidebar.models'));
    expect(keys, isNot(contains('sidebar.sandbox')));
    expect(keys, isNot(contains('sidebar.kernel')));
    expect(keys, isNot(contains('sidebar.plugins')));
    expect(keys, isNot(contains('sidebar.superAgent')));
  });

  test('用户显式可见集仍被尊重（不会把核心加回来）', () {
    final List<NavItem> primary = buildPrimaryNavItems(
      visibleKeys: <String>[
        'sidebar.store',
        'sidebar.knowledge',
        'sidebar.sandbox',
      ],
    );
    expect(keysOf(primary), <String>['sidebar.store', 'sidebar.knowledge']);
  });

  testWidgets('命令面板可搜索、回车打开第一条、快捷操作可执行', (
    WidgetTester tester,
  ) async {
    final List<String> opened = <String>[];
    int ran = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (BuildContext ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (BuildContext _) => TgaCommandPalette(
                    items: buildCommandNavItems(),
                    onSelect: (NavItem item) => opened.add(item.labelKey),
                    actions: <TgaCommandAction>[
                      TgaCommandAction(
                        label: '新建会话',
                        icon: Icons.add,
                        onTap: () => ran++,
                      ),
                    ],
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('command-search')), findsOneWidget);
    expect(find.text('新建会话'), findsOneWidget);

    // 过滤到「知识库」，回车应选中第一条导航结果。
    await tester.enterText(
      find.byKey(const ValueKey<String>('command-search')),
      '知识',
    );
    await tester.pump();
    expect(find.text('知识库'), findsOneWidget);

    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(opened, <String>['sidebar.knowledge']);
    expect(ran, 0);
  });

  testWidgets('命令面板的快捷操作优先于导航结果', (
    WidgetTester tester,
  ) async {
    int ran = 0;
    final List<String> opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (BuildContext ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (BuildContext _) => TgaCommandPalette(
                    items: buildCommandNavItems(),
                    onSelect: (NavItem i) => opened.add(i.labelKey),
                    actions: <TgaCommandAction>[
                      TgaCommandAction(
                        label: '设置',
                        icon: Icons.settings,
                        onTap: () => ran++,
                      ),
                    ],
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('command-search')),
      '设置',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(ran, 1);
    expect(opened, isEmpty);
  });
}
