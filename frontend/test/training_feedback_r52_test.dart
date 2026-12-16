import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/design/tga_training_feedback.dart';
import 'package:tangram/flai/core/theme/flai_theme.dart';

void main() {
  testWidgets('训练成功显示真实耗时、内存、缓存和激活状态', (tester) async {
    await tester.pumpWidget(
      FlaiTheme(
        data: FlaiThemeData.light(),
        child: const MaterialApp(
          home: Scaffold(
            body: TgaTrainingFeedback.success(
              result: <String, dynamic>{
                'activated': true,
                'elapsed_ms': 46121,
                'threads': 1,
                'final_loss': 0.47306,
                'sampled_peak_rss_kib': 25984,
                'token_count_cache_hit': true,
                'model_name': 'sft-real.gguf',
                'output_bytes': 1202400,
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('训练完成，新模型已生效'), findsOneWidget);
    expect(find.textContaining('46.1 s', findRichText: true), findsWidgets);
    expect(find.textContaining('25.4 MiB', findRichText: true), findsWidgets);
    expect(
      find.textContaining('token 预检命中缓存', findRichText: true),
      findsWidgets,
    );
    expect(find.textContaining('1.1 MiB', findRichText: true), findsWidgets);
    expect(
      find.byKey(const ValueKey<String>('training-result')),
      findsOneWidget,
    );
  });

  testWidgets('训练失败使用同一玻璃容器并保留完整错误', (tester) async {
    await tester.pumpWidget(
      FlaiTheme(
        data: FlaiThemeData.dark(),
        child: const MaterialApp(
          home: Scaffold(
            body: TgaTrainingFeedback.failure(error: '训练失败：corpus tokens 不足'),
          ),
        ),
      ),
    );
    expect(find.text('训练未完成'), findsOneWidget);
    expect(find.text('训练失败：corpus tokens 不足'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('training-error')),
      findsOneWidget,
    );
  });
}
