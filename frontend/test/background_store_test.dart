import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tangram/design/tga_background_layer.dart';
import 'package:tangram/services/background_store.dart';

void main() {
  group('BackgroundPreset 内置背景图', () {
    test('共 2 张内置背景图（玫瑰灯串 + 纸飞机）', () {
      expect(BackgroundPreset.presets.length, 2);
    });

    test('每张都有稳定 id、asset 路径与标题', () {
      for (final BackgroundPreset p in BackgroundPreset.presets) {
        expect(p.id, isNotEmpty);
        expect(p.asset, startsWith('assets/backgrounds/'));
        expect(p.asset, endsWith('.webp'));
        expect(p.label, isNotEmpty);
        expect(p.isCustom, isFalse);
      }
    });

    test('两张内置图确为用户提供的图片文件', () {
      final Set<String> ids = BackgroundPreset.presets
          .map((BackgroundPreset p) => p.id)
          .toSet();
      expect(ids, <String>{'roses', 'paper-plane'});
      expect(
        BackgroundPreset.byId('roses').asset,
        'assets/backgrounds/roses.webp',
      );
      expect(
        BackgroundPreset.byId('paper-plane').asset,
        'assets/backgrounds/paper-plane.webp',
      );
    });

    test('id 唯一', () {
      final Set<String> ids = BackgroundPreset.presets
          .map((BackgroundPreset p) => p.id)
          .toSet();
      expect(ids.length, BackgroundPreset.presets.length);
    });

    test('byId 命中返回对应项，未知 id 回退第一张', () {
      expect(BackgroundPreset.byId('paper-plane').id, 'paper-plane');
      expect(BackgroundPreset.byId('roses').asset, endsWith('roses.webp'));
      expect(
        BackgroundPreset.byId('not-exist').id,
        BackgroundPreset.presets.first.id,
      );
      expect(BackgroundPreset.byId(null).id, BackgroundPreset.presets.first.id);
    });
  });

  group('BackgroundStore 切换逻辑', () {
    test('默认第一张且启用', () {
      final BackgroundStore store = BackgroundStore();
      expect(store.enabled, isTrue);
      expect(store.current.id, BackgroundPreset.presets.first.id);
      expect(store.assetPath, BackgroundPreset.presets.first.asset);
      store.dispose();
    });

    test('next 循环遍历 2 张后回到第一张', () async {
      final BackgroundStore store = BackgroundStore();
      final List<String> seen = <String>[store.current.id];
      for (int i = 0; i < BackgroundPreset.presets.length; i++) {
        final BackgroundPreset p = await store.next();
        seen.add(p.id);
      }
      expect(seen.length, BackgroundPreset.presets.length + 1);
      expect(seen.last, seen.first, reason: '循环一整轮后应回到起点');
      expect(
        seen.toSet().length,
        BackgroundPreset.presets.length,
        reason: '2 张应全部被覆盖一次',
      );
      store.dispose();
    });

    test('setEnabled 更新并通知', () {
      final BackgroundStore store = BackgroundStore();
      int notifications = 0;
      store.addListener(() => notifications++);
      store.setEnabled(false);
      expect(store.enabled, isFalse);
      expect(notifications, 1);
      // 重复设置同值不触发通知。
      store.setEnabled(false);
      expect(notifications, 1);
      store.dispose();
    });

    test('内置背景的 imageProvider 可用（不区分 asset/文件）', () {
      final BackgroundStore store = BackgroundStore();
      expect(store.imageProvider, isNotNull);
      expect(store.current.isCustom, isFalse);
      store.dispose();
    });

    testWidgets('开关与强度真实驱动背景绘制器重绘', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final BackgroundStore store = BackgroundStore();
      await tester.pumpWidget(
        ChangeNotifierProvider<BackgroundStore>.value(
          value: store,
          child: const MaterialApp(home: TgaBackgroundLayer()),
        ),
      );

      CustomPaint paint() => tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(TgaBackgroundLayer),
          matching: find.byType(CustomPaint),
        ),
      );
      dynamic painter() => paint().painter;
      expect(painter().intensity, 1);

      await store.setIntensity(2);
      await tester.pump();
      expect(painter().intensity, 2);

      await store.setEnabled(false);
      await tester.pump();
      expect(painter().intensity, isNull, reason: '关闭后只保留主题纯色');

      store.dispose();
    });
  });
}
