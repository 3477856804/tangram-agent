import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tangram/design/tga_background_layer.dart';
import 'package:tangram/design/muse_ia.dart';
import 'package:tangram/flai/flows/shell/doubao_bottom_nav.dart';
import 'package:tangram/services/background_store.dart';
import 'package:tangram/services/persona_store.dart';
import 'package:tangram/services/model_registry.dart';
import 'package:tangram/harness/store.dart';
import 'package:tangram/flai/flows/chat/chat_experience_config.dart';
import 'package:tangram/flai/flows/chat/widgets/composer_v2.dart';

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

    expect(kMuseTabs.length, 7);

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
  testWidgets('编辑时切换玻璃档位与纯色，草稿保留', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = BackgroundStore();
    final dir = Directory.systemTemp.createTempSync('tga-composer-');
    addTearDown(() => dir.deleteSync(recursive: true));
    HarnessStore.overrideForTest(dir);
    final registry = await tester.runAsync(ModelRegistry.load);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BackgroundStore>.value(value: store),
          ChangeNotifierProvider(create: (_) => PersonaStore()),
          ChangeNotifierProvider<ModelRegistry>.value(value: registry!),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: FlaiComposerV2(
                config: const ChatExperienceConfig(),
                onSend: (_, _, _) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '保留这段草稿');
    final filter = find.descendant(
      of: find.byType(FlaiComposerV2),
      matching: find.byType(BackdropFilter),
    );
    final distinct = <Object>{};
    for (final i in [0, 1, 2]) {
      await store.setIntensity(i);
      await tester.pumpAndSettle();
      final glass = tester.widget<BackdropFilter>(filter);
      expect(glass.enabled, isTrue);
      distinct.add(glass.filter!);
    }
    expect(distinct.length, 3);
    await store.setEnabled(false);
    await tester.pumpAndSettle();
    expect(tester.widget<BackdropFilter>(filter).enabled, isFalse);
    expect(find.text('保留这段草稿'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
