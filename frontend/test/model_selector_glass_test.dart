import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/design/tga_glass.dart';
import 'package:tangram/flai/core/theme/flai_theme.dart';
import 'package:tangram/flai/flows/chat/chat_experience_config.dart';
import 'package:tangram/flai/flows/chat/widgets/model_selector_sheet.dart';

void main() {
  testWidgets('液态玻璃模型选择器保留真实选择与选中态', (tester) async {
    ModelOption? selected;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => FlaiTheme(data: FlaiThemeData.light(), child: child ?? const SizedBox.shrink()),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  selected = await showModelSelector(
                    context: context,
                    currentModelId: 'local-1',
                    models: const <ModelOption>[
                      ModelOption(id: 'local-1', name: 'Tangram 本地', description: 'GGUF · 设备内推理', group: '本地模型'),
                      ModelOption(id: 'cloud-1', name: '云端模型', group: '云端模型'),
                    ],
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(TgaLiquidGlass), findsOneWidget);
    expect(find.text('Tangram 本地'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(find.descendant(of: find.byType(ListTile).last, matching: find.text('云端模型')));
    await tester.pumpAndSettle();
    expect(selected?.id, 'cloud-1');
  });
}
