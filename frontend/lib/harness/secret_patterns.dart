/// 密钥模式唯一真源（round30，Rakazo #9 阶段一余项）。
///
/// Dart 侧密钥检测与脱敏的模式只在这里定义一份：
///  * [SecretScanner]（`agent_manager.dart`，写入侧拒写）引用这里的 4 个
///    模式，判定顺序与返回的模式名不变；
///  * [SecretRedactor]（`audit_log.dart`，落盘侧脱敏）经 [redactSecrets]
///    引用这里的全部模式。
///
/// 模式文本逐字照搬 `SecretScanner` 的原有 4 个正则，不得改动（改动即改
/// 判定边界，须另走评审）；新增的 [SecretPatterns.privateKeyBlock] 只
/// 用于脱敏（整块 PEM 私钥一次脱净），不进写入侧的拒绝判定。
///
/// 注意——本文件**不是**三方的唯一真源：
///  * Python 侧 `im/audit.py` 的 SecretRedactor 仍为独立 2 模式实现
///    （本轮不动，待用户拍板是否对齐；三方 diff 结论见
///    docs/CODE-AUDIT-0.0.41.md §26）；
///  * `MemorySecretRedactor`（`memory_store.dart`，记忆级检测）与
///    `SkillSecretScanner`（`skill_recorder.dart`，技能录制判定）是
///    目的性变体（各有额外规则），暂不并入。
///
/// round31 评审（docs/CODE-AUDIT-0.0.41.md §27，round30 §26.4 第 4 条
/// 的另走评审）：只给 [tokenPrefix] 补一条 `sk-proj-` 专支，通用 `sk-`
/// 支一字不动。放宽边界：`sk-proj-[A-Za-z0-9_-]{8,}`（专支在前，最具体
/// 者优先）；排除项：`sk-ant-` / `sk-svcacct-` / `github_pat_` / `AKIA`
/// / `glpat-` / `hf_` 等无仓库证据的形态一律不进；误伤面：含
/// `sk-proj-` + 8 位以上 base64url 尾的文本今后在写入侧被拒写、在落盘
/// 侧被脱敏，教学占位请用短哨兵（如 `sk-test-123`，无键名时可通过）或
/// `<redacted>`；与 `im/audit.py` 的落差仍在（Python 侧仍为独立 2 模式，
/// 待用户拍板是否对齐）。
///
/// 纯 Dart，不依赖 Flutter，便于独立回归测试与 Dart VM 断言。
abstract final class SecretPatterns {
  /// `Authorization: Bearer xxx` / `Basic xxx` 这类认证头。
  static final RegExp authScheme = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]+',
    caseSensitive: false,
  );

  /// `key=value` / `"key": "value"` 形式的敏感键值。
  /// 值不能是 Bearer/Basic，交给上一条规则处理，避免只吃掉方案名。
  static final RegExp secretKeyValue = RegExp(
    r'''(?<![A-Za-z0-9_])(api[_-]?key|access[_-]?token|refresh[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|authorization)(["']?\s*[:=]\s*["']?)(?!Bearer\b|Basic\b)([^"'\s,;&}\]]+)''',
    caseSensitive: false,
  );

  /// 常见令牌前缀（OpenAI `sk-…` / GitHub `ghp_` / `gho_` /
  /// Slack `xox…`）。round31：补 OpenAI 项目令牌 `sk-proj-…` 专支
  /// （尾部 base64url，含 `-` 与 `_`，约 48 位；专支置于通用 `sk-` 支
  /// 之前，脱敏时整条令牌一次脱净、不留残段）；通用 `sk-` 支一字不动
  /// （放宽连字符会误伤 `sk-test-123` 类哨兵串，见 §27）。
  static final RegExp tokenPrefix = RegExp(
    r'\b(sk-proj-[A-Za-z0-9_-]{8,}|sk-[A-Za-z0-9]{8,}|ghp_[A-Za-z0-9]{8,}|gho_[A-Za-z0-9]{8,}|xox[baprs]-[A-Za-z0-9\-]{8,})\b',
  );

  /// PEM 私钥头（只有头、无 END 块的截断头也命中）。
  static final RegExp privateKeyHeader = RegExp(
    r'-----BEGIN (?:[A-Z ]*)PRIVATE KEY-----',
  );

  /// PEM 私钥整块（含多行 base64 体），仅用于脱敏：整块一次脱净，
  /// 防止块内 base64 行被后两条规则误伤。dotAll 让 `.` 跨行。
  static final RegExp privateKeyBlock = RegExp(
    r'-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----',
    dotAll: true,
  );
}

/// 密钥脱敏：只替换敏感**值**，其余文本原样保留。顺序固定——
/// ① PEM 整块先脱（防止块内 base64 行被后两条规则误伤）；
/// ② 认证头；③ 敏感键值；④ 裸令牌前缀；⑤ 孤立的 PEM 头
/// （无 END 块的截断头）。空串原样返回。
String redactSecrets(String input) {
  if (input.isEmpty) return input;
  String out = input.replaceAll(SecretPatterns.privateKeyBlock, '***');
  out = out.replaceAllMapped(
    SecretPatterns.authScheme,
    (Match m) => '${m[1]} ***',
  );
  out = out.replaceAllMapped(
    SecretPatterns.secretKeyValue,
    (Match m) => '${m[1]}${m[2]}***',
  );
  out = out.replaceAll(SecretPatterns.tokenPrefix, '***');
  out = out.replaceAll(SecretPatterns.privateKeyHeader, '***');
  return out;
}
