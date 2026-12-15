import 'deep_infer.dart';

class ContextBudgetResult {
  const ContextBudgetResult({
    required this.history,
    required this.recall,
    required this.beforeTokens,
    required this.afterTokens,
    required this.historyBeforeTokens,
    required this.historyAfterTokens,
    required this.droppedMessages,
    required this.recallItems,
  });

  final List<Map<String, dynamic>> history;
  final String recall;
  final int beforeTokens;
  final int afterTokens;
  final int historyBeforeTokens;
  final int historyAfterTokens;
  final int droppedMessages;
  final int recallItems;

  double get compressionRatio =>
      beforeTokens == 0 ? 1 : afterTokens / beforeTokens;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'before_tokens': beforeTokens,
    'after_tokens': afterTokens,
    'history_before_tokens': historyBeforeTokens,
    'history_after_tokens': historyAfterTokens,
    'compression_ratio': double.parse(compressionRatio.toStringAsFixed(4)),
    'saved_tokens': beforeTokens - afterTokens,
    'dropped_messages': droppedMessages,
    'recall_items': recallItems,
    'metric': 'character_estimate',
  };
}

/// 当前会话只保留近期原文；较早内容按相关性少量召回，避免把整段历史
/// 与“记忆摘要”重复塞进每一次请求。
abstract final class ContextBudget {
  static const int keepMessages = 8;
  static const int maxHistoryChars = 6000;
  static const int maxMessageChars = 1200;
  static const int maxRecallItems = 4;
  static const int maxRecallChars = 1400;
  static const int maxRecallItemChars = 280;
  static const int maxSummaryItems = 3;

  static ContextBudgetResult compactHistory(
    List<Map<String, dynamic>> source, {
    required String query,
    List<String> sessionPoints = const <String>[],
    bool learn = true,
    int keep = keepMessages,
  }) {
    // 压缩比分母必须是裁剪前的原始消息；若先截断单条长消息再计算，
    // 会把“截断收益”漏掉并得到虚高的 1.0。
    final int before = _tokens(source);
    final List<Map<String, dynamic>> normalized = <Map<String, dynamic>>[];
    for (final Map<String, dynamic> message in source) {
      final String role = message['role'] == 'user' ? 'user' : 'assistant';
      String content = (message['content'] ?? '').toString().trim();
      if (content.isEmpty) continue;
      if (content.length > maxMessageChars) {
        content = '${content.substring(0, maxMessageChars)}…';
      }
      normalized.add(<String, dynamic>{'role': role, 'content': content});
    }

    int start = normalized.length > keep ? normalized.length - keep : 0;
    int recentChars = 0;
    for (int i = start; i < normalized.length; i++) {
      recentChars += (normalized[i]['content'] as String).length;
    }
    while (start < normalized.length - 1 && recentChars > maxHistoryChars) {
      recentChars -= (normalized[start]['content'] as String).length;
      start++;
    }
    final List<Map<String, dynamic>> recent = normalized.sublist(start);
    final List<Map<String, dynamic>> older = start == 0
        ? const <Map<String, dynamic>>[]
        : normalized.sublist(0, start);

    final int recentTokens = _tokens(recent);
    final List<String> recallLines = <String>[];
    int recallChars = 0;
    int recallItems = 0;

    if (older.isNotEmpty) {
      final List<Map<String, dynamic>> ranked =
          List<Map<String, dynamic>>.of(older)..sort((a, b) {
            final int scoreB = relevance(query, b['content'] as String);
            final int scoreA = relevance(query, a['content'] as String);
            if (scoreB != scoreA) return scoreB.compareTo(scoreA);
            return 0;
          });
      for (final Map<String, dynamic> message in ranked) {
        if (recallItems >= maxRecallItems || recallChars >= maxRecallChars) {
          break;
        }
        final int score = relevance(query, message['content'] as String);
        if (score <= 0) continue;
        String body = message['content'] as String;
        if (body.length > maxRecallItemChars) {
          body = '${body.substring(0, maxRecallItemChars)}…';
        }
        final String line =
            '- [${message['role'] == 'user' ? '用户' : '助手'}] $body';
        if (recallChars + line.length > maxRecallChars) continue;
        recallLines.add(line);
        recallChars += line.length;
        recallItems++;
      }
    }

    final List<String> summaryLines = <String>[];
    if (learn && older.isNotEmpty && sessionPoints.isNotEmpty) {
      final List<String> points = sessionPoints.length > maxSummaryItems
          ? sessionPoints.sublist(sessionPoints.length - maxSummaryItems)
          : sessionPoints;
      for (final String point in points.reversed) {
        if (summaryLines.length >= maxSummaryItems) break;
        final String clean = point.trim();
        if (clean.isEmpty) continue;
        summaryLines.add(
          clean.length > maxRecallItemChars
              ? '${clean.substring(0, maxRecallItemChars)}…'
              : clean,
        );
      }
    }

    final StringBuffer recall = StringBuffer();
    if (recallLines.isNotEmpty) {
      recall.writeln('【本会话较早内容（仅召回相关片段）】');
      recall.writeAll(recallLines, '\n');
    }
    if (summaryLines.isNotEmpty) {
      if (recall.isNotEmpty) recall.write('\n\n');
      recall.writeln('【较早会话要点（与近期原文不重复时才参考）】');
      recall.writeAll(summaryLines.map((String e) => '- $e'), '\n');
    }
    final String recallText = recall.toString().trim();
    final int recallTokens = DeepInferPlanner.estimateTokens(recallText);

    return ContextBudgetResult(
      history: recent,
      recall: recallText,
      beforeTokens: before,
      afterTokens: recentTokens + recallTokens,
      historyBeforeTokens: before,
      historyAfterTokens: recentTokens,
      droppedMessages: older.length,
      recallItems: recallItems + summaryLines.length,
    );
  }

  static int _tokens(List<Map<String, dynamic>> messages) {
    int total = 0;
    for (final Map<String, dynamic> message in messages) {
      total += DeepInferPlanner.estimateTokens(
        (message['content'] ?? '').toString(),
      );
      total += 4;
    }
    return total;
  }

  static int relevance(String query, String text) {
    final Set<String> terms = termsOf(query);
    if (terms.isEmpty) return 0;
    final String haystack = text.toLowerCase();
    int score = 0;
    for (final String term in terms) {
      if (haystack.contains(term)) score += term.length > 2 ? 3 : 1;
    }
    return score;
  }

  static Set<String> termsOf(String input) {
    final String lower = input.toLowerCase();
    final Set<String> terms = <String>{};
    final RegExp latin = RegExp(r'[a-z0-9_.-]{2,}');
    for (final RegExpMatch match in latin.allMatches(lower)) {
      terms.add(match.group(0)!);
    }
    final String cjk = lower.replaceAll(RegExp(r'[^\u3400-\u9fff]+'), ' ');
    for (final String segment in cjk.split(RegExp(r'\s+'))) {
      if (segment.length == 1) {
        terms.add(segment);
      } else {
        for (int i = 0; i < segment.length - 1; i++) {
          terms.add(segment.substring(i, i + 2));
        }
      }
    }
    return terms;
  }

  /// 工具输出保留头尾，避免一条长日志挤掉全部对话上下文。
  static String toolOutput(
    String input, {
    int maxChars = 6000,
    int headChars = 3600,
    int tailChars = 1800,
  }) {
    if (input.length <= maxChars) return input;
    return '${input.substring(0, headChars)}\n\n'
        '… [已省略 ${input.length - headChars - tailChars} 字符] …\n\n'
        '${input.substring(input.length - tailChars)}';
  }
}
