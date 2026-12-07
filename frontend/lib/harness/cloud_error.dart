/// 云端 / OpenAI 兼容外部推理的错误转译（纯 Dart，无 Flutter / native 依赖）。
///
/// 设计目标：
///  * 绝不伪造成功；只把底层错误翻译成用户能看懂、能行动的一句话。
///  * 把网关返回的裸 JSON（如 `HTTP 429：{"error":{...}}`）压成人话，
///    去掉 diagnostics / 堆栈噪声，但保留关键线索便于排查。
///  * 供内嵌后端（embedded_backend）与 flai provider 共用同一套语义，
///    避免两处转译不一致导致同一错误显示两遍 / 一处转译一处裸奔。
///
/// 本文件只依赖 Dart 自带库，便于用 `flutter test` / Dart VM 直接单测。
/// Retry-After 解析与退避钳制参考 Rakazo 312b669119aa61e6b3bfc30a0368fb7f892a4eb4
/// 的 `packages/core/src/primitives/retry-policy.ts`（Apache-2.0）规则，
/// 已按 TGA 移动端单次前台重试上限独立翻译，不是逐行复制。

import 'dart:convert';
import 'dart:io' show HttpDate;

/// 是否为「限流 / 免费额度用尽 / 服务暂时不可用」类错误（HTTP 429 等）。
///
/// 用于：① 决定是否自动重试一次；② 决定给用户哪句提示。
/// 采用多信号判断，兼容不同网关的文案：
///  - 状态码 `429`
///  - `rate limit` / `too many requests` / `quota` / `throttl*`
///  - 免费端点常见的 `... is temporarily ...` / `overload` / `capacity`
bool isRateLimitError(String raw) {
  final String s = raw.toLowerCase();
  if (s.contains('429')) return true;
  const List<String> signals = <String>[
    'rate limit',
    'rate_limit',
    'ratelimit',
    'too many requests',
    'quota',
    'throttl',
    'overload',
    'capacity',
    'retry later',
    'slow down',
    'temporarily',
    'temporary unavailable',
  ];
  for (final String k in signals) {
    if (s.contains(k)) return true;
  }
  // 中文网关文案（部分国内中转）。
  if (s.contains('请求过于频繁') ||
      s.contains('限流') ||
      s.contains('额度') ||
      s.contains('稍后重试')) {
    return true;
  }
  return false;
}

Object? _tryDecodeEmbeddedJson(String value) {
  final text = value.trim();
  if (!text.startsWith('{') || !text.endsWith('}')) return null;
  try {
    return jsonDecode(text);
  } catch (_) {
    return null;
  }
}

String? _messageFromString(String value, int depth) {
  if (value.trim().isEmpty) return null;
  final embedded = depth < 5 ? _tryDecodeEmbeddedJson(value) : null;
  if (embedded != null) {
    final inner = _findJsonMessage(embedded, depth: depth + 1);
    if (inner != null && inner.isNotEmpty) return inner;
  }
  return value.trim();
}

String? _findJsonMessage(Object? node, {int depth = 0}) {
  if (node == null || depth > 5) return null;
  if (node is Map) {
    for (final key in const ['message', 'errorMessage', 'msg', 'error_description']) {
      final value = node[key];
      if (value is String) {
        final message = _messageFromString(value, depth);
        if (message != null) return message;
      }
    }
    final error = node['error'];
    if (error is String) {
      final message = _messageFromString(error, depth);
      if (message != null) return message;
    }
    final nested = error ?? node['details'] ?? node['data'];
    if (nested != null) return _findJsonMessage(nested, depth: depth + 1);
  } else if (node is List) {
    for (final item in node.take(4)) {
      final found = _findJsonMessage(item, depth: depth + 1);
      if (found != null) return found;
    }
  }
  return null;
}

String _unescapeJsonFragment(String value) {
  // 先把转义反斜杠占位，避免 `\\n`（反斜杠 + n，如路径 `C:\notes` 经
  // JSON 转义后的 `C:\\notes`）被误当成换行转义；直接调换替换顺序修
  // 不好（`\\`→`\` 后仍会被后一步的 `\n` 匹配）。占位符 \u0000 在
  // 错误文本中实际不可能出现。
  const String placeholder = '\u0000';
  return value
      .replaceAll(r'\\', placeholder)
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\"', '"')
      .replaceAll(placeholder, r'\')
      .trim();
}

/// 从裸错误里提取网关 message 字段（若有），用于兜底展示时去掉 `{...}` 噪声。
///
/// 优先做真正的 JSON 解码，兼容 `error.message`、顶层 `message`、双层 envelope
/// 和 message 本身为转义 JSON 字符串；解析失败时退回正则提取。
String _extractMessage(String raw) {
  final objectStart = raw.indexOf('{');
  if (objectStart >= 0) {
    try {
      final decoded = jsonDecode(raw.substring(objectStart));
      final message = _findJsonMessage(decoded);
      if (message != null && message.isNotEmpty) return message;
    } catch (_) {
      // 供应商可能在 JSON 前后输出日志/状态行，继续使用容错正则。
    }
  }
  final RegExp msgRe = RegExp(
    r'"(?:error\.)?message"\s*:\s*"((?:[^"\\]|\\.)*)"',
  );
  final RegExpMatch? m = msgRe.firstMatch(raw);
  if (m != null && m.group(1) != null && m.group(1)!.isNotEmpty) {
    return _unescapeJsonFragment(m.group(1)!);
  }
  return raw;
}

/// 仅提取供应商错误正文中的人类可读 message；不是 JSON envelope 时返回 null。
String? extractCloudProviderMessage(String raw) {
  final start = raw.indexOf('{');
  if (start < 0) return null;
  try {
    return _findJsonMessage(jsonDecode(raw.substring(start)));
  } catch (_) {
    final match = RegExp(r'"message"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(raw);
    if (match == null) return null;
    final value = _unescapeJsonFragment(match.group(1) ?? '');
    return value.isEmpty ? null : value;
  }
}

/// 从 `HTTP 429`、`status":429`、`(429)` 等包装文本提取状态码。
int? extractCloudHttpStatus(String raw) {
  final explicit = RegExp(
    r'\b(?:HTTP|status(?:Code)?|code)\s*[:=]?\s*(\d{3})\b',
    caseSensitive: false,
  ).firstMatch(raw)?.group(1);
  if (explicit != null) return int.tryParse(explicit);
  final parenthesized = RegExp(r'\((\d{3})\)').firstMatch(raw)?.group(1);
  return parenthesized == null ? null : int.tryParse(parenthesized);
}

/// Retry-After 允许解析的最长等待（毫秒）；与 Rakazo retry-policy 的钳顶一致。
const int kCloudMaxRetryAfterMs = 5 * 60 * 1000;

/// 解析 Retry-After：兼容 delta-seconds 与 HTTP-date；非法/缺失返回 null。
int? parseCloudRetryAfterMs(String? value, {DateTime? now}) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final seconds = int.tryParse(trimmed);
  if (seconds != null) {
    return seconds.clamp(0, kCloudMaxRetryAfterMs ~/ 1000) * 1000;
  }
  try {
    final parsed = HttpDate.parse(trimmed);
    final delta = parsed.difference(now ?? DateTime.now()).inMilliseconds;
    if (!delta.isFinite) return null;
    return delta.clamp(0, kCloudMaxRetryAfterMs);
  } catch (_) {
    return null;
  }
}

/// 确定性指数退避：900ms → 1.8s → 3.6s，上限 4s。
Duration cloudRateLimitBackoff(int attempt, {int baseMs = 900, int maxMs = 4000}) {
  final safeAttempt = attempt < 0 ? 0 : attempt;
  var delay = baseMs.clamp(0, maxMs);
  for (var i = 0; i < safeAttempt; i++) {
    delay = (delay * 2).clamp(0, maxMs);
    if (delay >= maxMs) break;
  }
  return Duration(milliseconds: delay);
}

/// 前台单次自动重试的实际等待。
///
/// 完整 Retry-After 可由 [parseCloudRetryAfterMs] 解析用于提示；但自动重试不应
/// 让聊天 UI 挂起数分钟，因此实际等待钳在 [maxAutoWait] 内。无合法响应头时退避。
Duration cloudRateLimitAutoRetryDelay({
  String? retryAfterHeader,
  required int attempt,
  DateTime? now,
  Duration maxAutoWait = const Duration(milliseconds: 2500),
}) {
  final backoff = cloudRateLimitBackoff(attempt);
  final serverMs = parseCloudRetryAfterMs(retryAfterHeader, now: now);
  if (serverMs == null || serverMs <= 0) return backoff;
  final capMs = maxAutoWait.inMilliseconds.clamp(0, kCloudMaxRetryAfterMs);
  return Duration(milliseconds: serverMs.clamp(0, capMs));
}

/// 把底层错误压成一句「去掉裸 JSON / 堆栈」的简短线索。
String _briefLine(String raw) {
  String s = _extractMessage(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
  // 去掉开头的 "HTTP 429：" 之类前缀，只留可读核心。
  s = s.replaceAll(RegExp(r'^HTTP\s+\d+\s*[：:]\s*'), '');
  if (s.length > 100) s = '${s.substring(0, 100)}…';
  return s.isEmpty ? '未返回具体原因' : s;
}

/// 把外部推理底层错误转成用户可懂、可行动的中文，绝不伪造成功。
///
/// 覆盖顺序遵循「先具体、后兜底」，避免 429 的 message 里含 "not found"
/// 之类的词被误判到 404 分支。
String friendlyCloudError(String raw) {
  final String s = raw.toLowerCase();

  // 1) 限流 / 免费额度 / 服务暂时不可用 —— 最常见，也最容易误显示为裸 JSON。
  if (isRateLimitError(raw)) {
    return '免费模型请求过于频繁或额度用尽（HTTP 429），服务暂时不可用。'
        '请稍等片刻再点「重新生成」，或在模型选择器切换到其它模型 / 内置引擎。';
  }

  // 2) 凭据。
  if (s.contains('401') ||
      s.contains('403') ||
      s.contains('unauthorized') ||
      s.contains('invalid api key') ||
      s.contains('incorrect api key') ||
      s.contains('authentication')) {
    return 'API Key 无效或已过期，请到「训练设置」核对后重新保存';
  }

  // 3) 模型名 / 地址。
  if (s.contains('404') ||
      s.contains('not found') ||
      s.contains('does not exist') ||
      s.contains('unknown model')) {
    return '该模型在此 Base URL 下不存在，请核对模型名或切换模型';
  }

  // 4) 网络。
  if (s.contains('connection') ||
      s.contains('socket') ||
      s.contains('timed out') ||
      s.contains('timeout') ||
      s.contains('enotfound') ||
      s.contains('econnrefused') ||
      s.contains('network') ||
      s.contains('failed to host')) {
    return '无法连接该 API 地址，请检查网络或 Base URL 是否正确';
  }

  // 5) 兜底：提取 message、去裸 JSON、截断，仍如实携带原始线索。
  return '云端调用失败：${_briefLine(raw)}';
}
