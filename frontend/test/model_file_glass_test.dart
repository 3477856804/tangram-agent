import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/design/tga_glass.dart';
import 'package:tangram/harness/gguf_probe.dart';
import 'package:tangram/ui/pages/tga_hf_panel.dart';

void main() {
  test('模型文件用途分类准确', () {
    expect(classifyGgufPath('MTP/mtp-Qwen4-Q5_K.gguf').canRunAlone, isFalse);
    expect(
      classifyGgufPath('Q4_K_M/Qwen-00001-of-00002.gguf').canRunAlone,
      isTrue,
    );
  });

  testWidgets('已下载 MTP 显示玻璃用途卡且没有运行按钮', (tester) async {
    bool? downloaded;
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HfModelFileCard(
            fileName: 'mtp-Qwen4-Q5_K.gguf',
            role: classifyGgufPath('MTP/mtp-Qwen4-Q5_K.gguf'),
            sizeBytes: 1685523936,
            running: false,
            done: true,
            received: 1685523936,
            total: 1685523936,
            error: '',
            onDownload: () => downloaded = true,
            onRun: () {},
          ),
        ),
      ),
    );

    expect(find.byType(TgaLiquidGlass), findsOneWidget);
    expect(find.text('MTP/DFlash 辅助草稿 · 不可单独运行'), findsOneWidget);
    expect(find.text('已保存 · 辅助文件'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '运行'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(downloaded, isNull);
  });

  testWidgets('普通主模型下载完成后保留真实运行回调', (tester) async {
    bool ran = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HfModelFileCard(
            fileName: 'Qwen2.5-0.5B.gguf',
            role: classifyGgufPath('Qwen2.5-0.5B.gguf'),
            sizeBytes: 400000000,
            running: false,
            done: true,
            received: 400000000,
            total: 400000000,
            error: '',
            onDownload: () {},
            onRun: () => ran = true,
          ),
        ),
      ),
    );
    await tester.tap(find.widgetWithText(FilledButton, '运行'));
    expect(ran, isTrue);
  });
}
