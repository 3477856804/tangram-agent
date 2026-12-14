import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/flai/flows/shell/doubao_bottom_nav.dart';

void main() {
  testWidgets('底栏保留触摸与选中语义', (WidgetTester tester) async {
    final List<String> selected = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TgaDoubaoNav(selectedKey: 'chat', onSelect: selected.add),
        ),
      ),
    );

    final SemanticsNode chat = tester.getSemantics(
      find.byKey(const ValueKey<String>('bottom-nav-chat')),
    );
    expect(chat.hasFlag(SemanticsFlag.isButton), isTrue);
    expect(chat.hasFlag(SemanticsFlag.isSelected), isTrue);

    await tester.tap(
      find.byKey(const ValueKey<String>('bottom-nav-sidebar.schedule')),
    );
    await tester.pump();
    expect(selected, <String>['sidebar.schedule']);
  });

  testWidgets('底栏支持 Tab 焦点及 Enter/Space 激活', (WidgetTester tester) async {
    final List<String> selected = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TgaDoubaoNav(selectedKey: 'chat', onSelect: selected.add),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    AnimatedContainer focus = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey<String>('bottom-nav-focus-chat')),
    );
    expect(
      (focus.decoration as BoxDecoration).border!.top.color.a,
      greaterThan(0),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(selected, <String>['chat']);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    focus = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey<String>('bottom-nav-focus-sidebar.overview')),
    );
    expect(
      (focus.decoration as BoxDecoration).border!.top.color.a,
      greaterThan(0),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(selected, <String>['chat', 'sidebar.overview']);
  });
}
