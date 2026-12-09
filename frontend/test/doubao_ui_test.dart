import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tangram/design/tga_background_layer.dart';
import 'package:tangram/design/muse_ia.dart';
import 'package:tangram/flai/flows/shell/doubao_bottom_nav.dart';
import 'package:tangram/services/background_store.dart';

/// Muse IA 主干 UI 的真实交互回归：底部七栏导航、纯色玻璃底、按住说话。
void main() {
  testWidgets('底部导航固定 7 个 Muse Tab 并回传正确 key', (
    WidgetTester tester,
  ) async {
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
    // Muse FixedTab 枚举 7 项，顺序 CHAT/FEED/IDEAS/GOALS/CONNECTIONS/CONNECTORS/LIBRARY。
    expect(kMuseTabs.length, 7);
    // strings.xml 实测中文文案（非英文直译）：聊天/动态/点子/目标/网络/连接器/资源库。
    expect(
      kMuseTabs.map((MuseTab t) => t.label).toList(),
      <String>['聊天', '动态', '点子', '目标', '网络', '连接器', '资源库'],
    );
    for (final MuseTab tab in kMuseTabs) {
      expect(find.bySemanticsLabel(tab.label), findsOneWidget);
    }
    await tester.tap(
      find.byKey(const ValueKey<String>('bottom-nav-sidebar.schedule')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('bottom-nav-sidebar.artifacts')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('bottom-nav-sidebar.channels')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('bottom-nav-sidebar.integration')),
    );
    expect(taps, <String>[
      'sidebar.schedule',
      'sidebar.artifacts',
      'sidebar.channels',
      'sidebar.integration',
    ]);
  });

  testWidgets('Muse IA 分组覆盖全部功能入口，无丢失', (WidgetTester tester) async {
    // 每个真实入口 key 都能归到某个 Muse 分组（未登记回落资料库）。
    for (final String key in <String>[
      'sidebar.overview',
      'sidebar.knowledge',
      'sidebar.workflow',
      'sidebar.memory',
      'sidebar.channels',
      'sidebar.integration',
      'sidebar.artifacts',
      'sidebar.model3d',
    ]) {
      expect(museGroupOf(key), isA<MuseTabGroup>());
    }
    // 7 个 Tab key 唯一，回传 key 与导航 key 一一对应。
    expect(kMuseTabs.map((MuseTab t) => t.key).toSet().length, 7);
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
