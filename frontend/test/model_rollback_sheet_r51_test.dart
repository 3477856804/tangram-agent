import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/flai/core/theme/flai_theme.dart';
import 'package:tangram/flai/flows/chat/chat_experience_config.dart';
import 'package:tangram/flai/flows/chat/widgets/model_selector_sheet.dart';

void main() {
  testWidgets('回滚项使用统一玻璃行并返回真实模型 ID', (WidgetTester tester) async {
    ModelOption? selected;
    await tester.pumpWidget(
      FlaiTheme(
        data: FlaiThemeData.light(),
        child: MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    selected = await showModelSelector(
                      context: context,
                      currentModelId: 'local:second.gguf',
                      models: const <ModelOption>[
                        ModelOption(
                          id: 'local:first.gguf',
                          name: '回滚到 first',
                          description: '恢复最近一次切换前的本地权重',
                          group: '最近切换',
                          icon: Icons.history_rounded,
                          isRollback: true,
                        ),
                        ModelOption(
                          id: 'local:second.gguf',
                          name: 'second',
                          group: '本地模型（权重）',
                        ),
                      ],
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('回滚到 first'), findsOneWidget);
    expect(find.text('恢复最近一次切换前的本地权重'), findsOneWidget);

    await tester.tap(
      find.byKey(
        const ValueKey<String>('model-option-local:first.gguf-rollback'),
      ),
    );
    await tester.pumpAndSettle();
    expect(selected?.id, 'local:first.gguf');
    expect(selected?.isRollback, isTrue);
  });
}
