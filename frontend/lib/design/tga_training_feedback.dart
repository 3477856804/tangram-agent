import 'package:flutter/material.dart';

import 'tga_design.dart';
import 'tga_glass.dart';

/// 训练任务的统一玻璃反馈：只呈现后端真实返回的结果或错误。
class TgaTrainingFeedback extends StatelessWidget {
  const TgaTrainingFeedback.success({
    super.key,
    required this.result,
  }) : error = null;

  const TgaTrainingFeedback.failure({
    super.key,
    required this.error,
  }) : result = null;

  final Map<String, dynamic>? result;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final bool failed = error != null;
    final Color accent = failed ? Tga.red : Tga.green;
    final String title = failed
        ? '训练未完成'
        : result?['activated'] == true
        ? '训练完成，新模型已生效'
        : '训练完成，GGUF 已保存';
    final String details = failed
        ? error!
        : <String>[
            '耗时 ${_seconds(result?['elapsed_ms'])} s · '
                '${result?['threads'] ?? '-'} 线程 · '
                'loss ${result?['final_loss'] ?? '未解析'}',
            if (result?['sampled_peak_rss_kib'] is num)
              '沙箱峰值 RSS ${_mib(result?['sampled_peak_rss_kib'])} MiB',
            if (result?['token_count_cache_hit'] == true) 'token 预检命中缓存',
            '输出 ${result?['model_name'] ?? ''} · '
                '${_mib(result?['output_bytes'], kib: false)} MiB',
          ].join('\n');

    return TgaLiquidGlass(
      radius: 14,
      padding: const EdgeInsets.all(11),
      opacity: failed ? 0.07 : 0.08,
      tint: accent,
      borderColor: accent.withValues(alpha: failed ? 0.24 : 0.20),
      blurSigma: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                failed
                    ? Icons.error_outline_rounded
                    : Icons.check_circle_rounded,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Tga.sub.copyWith(
                    color: Tga.text,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            details,
            key: ValueKey<String>(failed ? 'training-error' : 'training-result'),
            style: Tga.caption.copyWith(height: 1.5),
          ),
        ],
      ),
    );
  }

  static String _seconds(Object? milliseconds) {
    final num value = milliseconds is num ? milliseconds : 0;
    return (value / 1000).toStringAsFixed(1);
  }

  static String _mib(Object? value, {bool kib = true}) {
    final num amount = value is num ? value : 0;
    return (amount / (kib ? 1024 : 1048576)).toStringAsFixed(1);
  }
}
