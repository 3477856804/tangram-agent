
abstract final class SecretPatterns {

  static final RegExp authScheme = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]+',
    caseSensitive: false,
  );

  static final RegExp secretKeyValue = RegExp(
    r'''(?<![A-Za-z0-9_])(api[_-]?key|access[_-]?token|refresh[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|authorization)(["']?\s*[:=]\s*["']?)(?!Bearer\b|Basic\b)([^"'\s,;&}\]]+)''',
    caseSensitive: false,
  );

  static final RegExp tokenPrefix = RegExp(
    r'\b(sk-proj-[A-Za-z0-9_-]{8,}|sk-[A-Za-z0-9]{8,}|ghp_[A-Za-z0-9]{8,}|gho_[A-Za-z0-9]{8,}|xox[baprs]-[A-Za-z0-9\-]{8,})\b',
  );

  static final RegExp privateKeyHeader = RegExp(
    r'-----BEGIN (?:[A-Z ]*)PRIVATE KEY-----',
  );

  static final RegExp privateKeyBlock = RegExp(
    r'-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----',
    dotAll: true,
  );
}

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
