import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tangram/services/pet_store.dart';
import 'package:tangram/ui/widgets/tga_deer_pet.dart';

/// 鹿灵桌宠的真实行为回归：状态持久化、点击提示、双击睡觉、拖动落点。
/// 不 mock 组件，直接 pump 真实 widget；SharedPreferences 用官方内存实现。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<PetStore> newStore() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final PetStore store = PetStore(prefs: prefs);
    await store.load();
    return store;
  }

  test('桌宠状态真实落盘并可在重启后恢复', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final PetStore store = PetStore(prefs: prefs);
    await store.load();
    expect(store.enabled, isTrue);
    expect(store.x, PetStore.defaultX);

    await store.setEnabled(false);
    await store.setPosition(0.21, 0.37);
    await store.setSleeping(true);

    final PetStore reloaded = PetStore(prefs: prefs);
    await reloaded.load();
    expect(reloaded.enabled, isFalse);
    expect(reloaded.x, closeTo(0.21, 1e-9));
    expect(reloaded.y, closeTo(0.37, 1e-9));
    expect(reloaded.sleeping, isTrue);
  });

  test('poke 会唤醒并轮换真实提示', () async {
    final PetStore store = await newStore();
    await store.setSleeping(true);
    final String tip = store.poke();
    expect(PetStore.tips.contains(tip), isTrue);
    expect(store.sleeping, isFalse);
  });

  testWidgets('点击显示气泡，双击切换睡觉', (WidgetTester tester) async {
    final PetStore store = await newStore();
    await tester.pumpWidget(
      MaterialApp(
        home: ChangeNotifierProvider<PetStore>.value(
          value: store,
          child: const TgaDeerPet(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final Finder pet = find.bySemanticsLabel('鹿灵桌宠');
    expect(pet, findsOneWidget);

    await tester.tap(pet);
    // onTap 与 onDoubleTap 共存时，单击要等双击判定窗口结束才触发。
    await tester.pump(const Duration(milliseconds: 360));
    // 第一条提示来自真实能力清单。
    expect(find.text(PetStore.tips[0]), findsOneWidget);

    await tester.tap(pet);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(pet);
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.sleeping, isTrue);
    expect(find.bySemanticsLabel('鹿灵桌宠（睡眠中）'), findsOneWidget);

    // 收尾：停掉 idle 动画，避免测试结束时有活动 ticker。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('拖动后相对坐标改变且落盘', (WidgetTester tester) async {
    final PetStore store = await newStore();
    await tester.pumpWidget(
      MaterialApp(
        home: ChangeNotifierProvider<PetStore>.value(
          value: store,
          child: const TgaDeerPet(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final double x0 = store.x;
    final double y0 = store.y;

    await tester.drag(find.bySemanticsLabel('鹿灵桌宠'), const Offset(-180, -90));
    await tester.pump(const Duration(milliseconds: 120));

    expect(store.x, lessThan(x0));
    expect(store.y, lessThan(y0));

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('tga.pet.x'), closeTo(store.x, 1e-9));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
