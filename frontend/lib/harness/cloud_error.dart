import 'dart:convert';
import 'dart:io' show HttpDate;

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
    for (final key in const [
      'message',
      'errorMessage',
      'msg',
      'error_description',
    ]) {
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
  const String placeholder = '\u0000';
  return value
      .replaceAll(r'\\', placeholder)
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\"', '"')
      .replaceAll(placeholder, r'\')
      .trim();
}

String _extractMessage(String raw) {
  final objectStart = raw.indexOf('{');
  if (objectStart >= 0) {
    try {
      final decoded = jsonDecode(raw.substring(objectStart));
      final message = _findJsonMessage(decoded);
      if (message != null && message.isNotEmpty) return message;
    } catch (_) {}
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

String? extractCloudProviderMessage(String raw) {
  final start = raw.indexOf('{');
  if (start < 0) return null;
  try {
    return _findJsonMessage(jsonDecode(raw.substring(start)));
  } catch (_) {
    final match = RegExp(
      r'"message"\s*:\s*"((?:[^"\\]|\\.)*)"',
    ).firstMatch(raw);
    if (match == null) return null;
    final value = _unescapeJsonFragment(match.group(1) ?? '');
    return value.isEmpty ? null : value;
  }
}

int? extractCloudHttpStatus(String raw) {
  final explicit = RegExp(
    r'\b(?:HTTP|status(?:Code)?|code)\s*[:=]?\s*(\d{3})\b',
    caseSensitive: false,
  ).firstMatch(raw)?.group(1);
  if (explicit != null) return int.tryParse(explicit);
  final parenthesized = RegExp(r'\((\d{3})\)').firstMatch(raw)?.group(1);
  return parenthesized == null ? null : int.tryParse(parenthesized);
}

const int kCloudMaxRetryAfterMs = 5 * 60 * 1000;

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

Duration cloudRateLimitBackoff(
  int attempt, {
  int baseMs = 900,
  int maxMs = 4000,
}) {
  final safeAttempt = attempt < 0 ? 0 : attempt;
  var delay = baseMs.clamp(0, maxMs);
  for (var i = 0; i < safeAttempt; i++) {
    delay = (delay * 2).clamp(0, maxMs);
    if (delay >= maxMs) break;
  }
  return Duration(milliseconds: delay);
}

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

String _briefLine(String raw) {
  String s = _extractMessage(raw).replaceAll(RegExp(r'\s+'), ' ').trim();

  s = s.replaceAll(RegExp(r'^HTTP\s+\d+\s*[：:]\s*'), '');
  if (s.length > 100) s = '${s.substring(0, 100)}…';
  return s.isEmpty ? '未返回具体原因' : s;
}

String friendlyCloudError(String raw) {
  final String s = raw.toLowerCase();

  if (isRateLimitError(raw)) {
    return '免费模型请求过于频繁或额度用尽（HTTP 429），服务暂时不可用。'
        '请稍等片刻再点「重新生成」，或在模型选择器切换到其它模型 / 内置引擎。';
  }

  if (s.contains('401') ||
      s.contains('403') ||
      s.contains('unauthorized') ||
      s.contains('invalid api key') ||
      s.contains('incorrect api key') ||
      s.contains('authentication')) {
    return 'API Key 无效或已过期，请到「训练设置」核对后重新保存';
  }

  if (s.contains('404') ||
      s.contains('not found') ||
      s.contains('does not exist') ||
      s.contains('unknown model')) {
    return '该模型在此 Base URL 下不存在，请核对模型名或切换模型';
  }

  // 推理模型生成长内容（如写代码）可能超过响应超时。单独归类，
  // 避免误报成"无法连接"误导用户去检查网络。
  if (s.contains('timeoutexception') ||
      s.contains('timed out') ||
      s.contains('timeout')) {
    return '云端响应超时：模型生成时间过长（多见于推理模型写代码）。'
        '请稍后重试，或在模型选择器切换到更快的模型 / 内置引擎。';
  }

  if (s.contains('connection') ||
      s.contains('socket') ||
      s.contains('enotfound') ||
      s.contains('econnrefused') ||
      s.contains('network') ||
      s.contains('failed to host')) {
    return '无法连接该 API 地址，请检查网络或 Base URL 是否正确';
  }

  return '云端调用失败：${_briefLine(raw)}';
}
