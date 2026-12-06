import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tangram/design/tga_background_layer.dart';
import 'package:tangram/flai/flows/shell/doubao_bottom_nav.dart';
import 'package:tangram/services/background_store.dart';

/// 豆包式主干 UI 的真实交互回归：底部五栏导航、纯色玻璃底、按住说话。
void main() {
  testWidgets('底部导航固定 5 个主入口并回传正确 key', (WidgetTester tester) async {
    final List<String> taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          bottomNavigationBar: TgaDoubaoNav(
            selectedKey: 'chat',
            onSelect: taps.add,
          ),
        ),
      ),
    );
    for (final String label in <String>['对话', '模型库', '知识库', '工作流', '页面']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('知识库'));
    await tester.tap(find.text('页面'));
    expect(taps, <String>['sidebar.knowledge', 'sidebar.pages']);
  });

  testWidgets('背景层不再渲染任何壁纸图片', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final BackgroundStore store = BackgroundStore();
    await store.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: ChangeNotifierProvider<BackgroundStore>.value(
          value: store,
          child: const SizedBox.expand(child: TgaBackgroundLayer()),
        ),
      ),
    );
    expect(find.byType(Image), findsNothing);
  });
}
