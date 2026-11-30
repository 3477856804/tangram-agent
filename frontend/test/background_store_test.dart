import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/services/background_store.dart';

void main() {
  group('BackgroundPreset 官方背景图', () {
    test('共 7 张官方实拍背景图', () {
      expect(BackgroundPreset.presets.length, 7);
    });

    test('每张都有稳定 id、asset 路径与标题', () {
      for (final BackgroundPreset p in BackgroundPreset.presets) {
        expect(p.id, isNotEmpty);
        expect(p.asset, startsWith('assets/backgrounds/'));
        expect(p.asset, endsWith('.webp'));
        expect(p.label, isNotEmpty);
      }
    });

    test('id 唯一', () {
      final Set<String> ids =
          BackgroundPreset.presets.map((BackgroundPreset p) => p.id).toSet();
      expect(ids.length, BackgroundPreset.presets.length);
    });

    test('byId 命中返回对应项，未知 id 回退第一张', () {
      expect(BackgroundPreset.byId('terminal').id, 'terminal');
      expect(BackgroundPreset.byId('code-close').asset,
          endsWith('code-close.webp'));
      expect(BackgroundPreset.byId('not-exist').id,
          BackgroundPreset.presets.first.id);
      expect(BackgroundPreset.byId(null).id,
          BackgroundPreset.presets.first.id);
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

    test('next 循环遍历 7 张后回到第一张', () async {
      final BackgroundStore store = BackgroundStore();
      final List<String> seen = <String>[store.current.id];
      for (int i = 0; i < BackgroundPreset.presets.length; i++) {
        final BackgroundPreset p = await store.next();
        seen.add(p.id);
      }
      expect(seen.length, BackgroundPreset.presets.length + 1);
      expect(seen.last, seen.first,
          reason: '循环一整轮后应回到起点');
      expect(seen.toSet().length, BackgroundPreset.presets.length,
          reason: '7 张应全部被覆盖一次');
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
  });
}
