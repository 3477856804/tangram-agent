library;

class McpHardening {
  static const Duration requestTimeout = Duration(seconds: 20);

  static const int maxTools = 250;

  static const int maxPages = 20;

  static const Duration initialBackoff = Duration(seconds: 30);

  static const Duration maxBackoff = Duration(minutes: 5);

  static const Duration refreshAhead = Duration(seconds: 60);

  static Duration nextBackoffDelay(int consecutiveFailures) {
    if (consecutiveFailures <= 0) return Duration.zero;
    int seconds = initialBackoff.inSeconds;
    for (int i = 1; i < consecutiveFailures; i++) {
      seconds *= 2;
      if (seconds >= maxBackoff.inSeconds) return maxBackoff;
    }
    if (seconds > maxBackoff.inSeconds) return maxBackoff;
    return Duration(seconds: seconds);
  }

  static const List<String> secretKeySubstrings = <String>[
    'token',
    'secret',
    'password',
    'passwd',
    'api_key',
    'apikey',
    'access_key',
    'authorization',
    'credential',
    'private_key',
    'client_secret',
  ];

  static const Set<String> metadataKeys = <String>{
    'has_secret',
    'has_token',
    'secret_storage',
    'token_type',
  };

  static bool isSecretKey(String key) {
    final String k = key.toLowerCase();
    if (metadataKeys.contains(k)) return false;
    for (final String sub in secretKeySubstrings) {
      if (k.contains(sub)) return true;
    }
    return false;
  }

  static Map<String, dynamic> scrubSecrets(Map<String, dynamic> input) {
    final Map<String, dynamic> out = <String, dynamic>{};
    input.forEach((String key, dynamic value) {
      if (isSecretKey(key)) {
        out[key] = '[redacted]';
      } else if (value is Map) {
        out[key] = scrubSecrets(
          value.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
        );
      } else if (value is List) {
        out[key] = value
            .map(
              (dynamic e) => e is Map
                  ? scrubSecrets(
                      e.map(
                        (Object? k, Object? v) => MapEntry(k.toString(), v),
                      ),
                    )
                  : e,
            )
            .toList();
      } else {
        out[key] = value;
      }
    });
    return out;
  }

  static bool containsSecretValue(Map<String, dynamic> input) {
    bool found = false;
    void walk(dynamic value) {
      if (found) return;
      if (value is Map) {
        value.forEach((Object? k, Object? v) {
          if (found) return;
          if (isSecretKey(k.toString()) &&
              v != null &&
              v != '' &&
              v != '[redacted]') {
            found = true;
            return;
          }
          walk(v);
        });
      } else if (value is List) {
        for (final dynamic e in value) {
          walk(e);
          if (found) return;
        }
      }
    }

    walk(input);
    return found;
  }

  static bool leaksSecret(Map<String, dynamic> payload, String secret) {
    if (secret.isEmpty) return false;

    final StringBuffer buf = StringBuffer();
    void walk(dynamic value) {
      if (value is Map) {
        value.forEach((Object? k, Object? v) {
          buf.write(k.toString());
          walk(v);
        });
      } else if (value is List) {
        for (final dynamic e in value) {
          walk(e);
        }
      } else if (value != null) {
        buf.write(value.toString());
      }
    }

    walk(payload);
    return buf.toString().contains(secret);
  }
}

class StdioValidation {
  const StdioValidation({required this.ok, this.error = ''});
  final bool ok;
  final String error;
}

class McpStdioPolicy {
  static const Map<String, List<String>> allowedCommands =
      <String, List<String>>{
        'npx': <String>['-y', '--yes', '@'],
        'node': <String>['/', './', '../'],
        'uvx': <String>[''],
        'uv': <String>['run', 'tool', 'x'],
        'python3': <String>['-m'],
        'python': <String>['-m'],
        'deno': <String>['run'],
      };

  static const String _metaChars = ';|&`\$><\n\r';

  static bool _hasMetaChars(String s) {
    for (int i = 0; i < s.length; i++) {
      if (_metaChars.contains(s[i])) return true;
    }
    return false;
  }

  static StdioValidation validate({
    required String command,
    required List<String> args,
    required bool stdioEnabled,
    required bool adminConfirmed,
  }) {
    if (!stdioEnabled) {
      return StdioValidation(
        ok: false,
        error: 'stdio MCP 默认关闭：需显式开启 stdio_enabled',
      );
    }
    if (!adminConfirmed) {
      return StdioValidation(
        ok: false,
        error: '添加 stdio MCP 服务器仅管理员可操作，需 admin_confirmed 确认',
      );
    }
    final String cmd = command.trim();
    if (cmd.isEmpty) {
      return StdioValidation(ok: false, error: 'stdio 命令不能为空');
    }
    if (cmd.contains('/') || cmd.contains('\\')) {
      return StdioValidation(
        ok: false,
        error: 'stdio 命令只允许白名单里的裸可执行名，不含路径：$cmd',
      );
    }
    final List<String>? prefixes = allowedCommands[cmd];
    if (prefixes == null) {
      return StdioValidation(
        ok: false,
        error: 'stdio 命令不在白名单内：$cmd（可用：${allowedCommands.keys.join('、')}）',
      );
    }
    if (args.isEmpty) {
      return StdioValidation(ok: false, error: 'stdio 参数不能为空');
    }
    if (_hasMetaChars(cmd)) {
      return StdioValidation(ok: false, error: 'stdio 命令含非法字符');
    }
    for (final String a in args) {
      if (_hasMetaChars(a)) {
        return StdioValidation(ok: false, error: 'stdio 参数含 shell 元字符，已拒绝：$a');
      }
    }
    final String first = args.first;
    final bool prefixOk = prefixes.any(
      (String p) => p.isEmpty || first.startsWith(p),
    );
    if (!prefixOk) {
      return StdioValidation(
        ok: false,
        error: 'stdio 首参数不在 $cmd 的白名单前缀内：$first',
      );
    }
    return StdioValidation(ok: true);
  }
}

class ToolTruncation {
  const ToolTruncation({
    required this.tools,
    required this.truncated,
    required this.reason,
  });
  final List<Map<String, dynamic>> tools;
  final bool truncated;
  final String reason;
}

ToolTruncation truncateTools(
  List<Map<String, dynamic>> tools, {
  required int pagesFetched,
  bool morePages = false,
}) {
  if (tools.length > McpHardening.maxTools) {
    return ToolTruncation(
      tools: tools.sublist(0, McpHardening.maxTools),
      truncated: true,
      reason: '工具数 ${tools.length} 超过上限 ${McpHardening.maxTools}，已截断',
    );
  }
  if (pagesFetched >= McpHardening.maxPages && morePages) {
    return ToolTruncation(
      tools: tools,
      truncated: true,
      reason: '工具分页超过上限 ${McpHardening.maxPages} 页，已截断',
    );
  }
  return ToolTruncation(tools: tools, truncated: false, reason: '');
}

class OAuthTokenBundle {
  const OAuthTokenBundle({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;

  final DateTime? expiresAt;

  bool needsRefresh({DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    if (expiresAt == null) return true;
    return !expiresAt!.isAfter(at.add(McpHardening.refreshAhead));
  }

  bool get isExpired {
    if (expiresAt == null) return true;
    return !expiresAt!.isAfter(DateTime.now());
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at_ms': expiresAt?.millisecondsSinceEpoch,
  };

  factory OAuthTokenBundle.fromJson(Map<String, dynamic> json) {
    final Object? ms = json['expires_at_ms'];
    DateTime? exp;
    if (ms is num) {
      exp = DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true);
    } else if (json['expires_at'] is String) {
      exp = DateTime.tryParse(json['expires_at'] as String);
    }
    return OAuthTokenBundle(
      accessToken: '${json['access_token'] ?? ''}',
      refreshToken: '${json['refresh_token'] ?? ''}',
      expiresAt: exp,
    );
  }

  factory OAuthTokenBundle.fromVaultString(String raw) {
    return OAuthTokenBundle(
      accessToken: raw,
      refreshToken: '',
      expiresAt: null,
    );
  }
}

class TokenRefreshResult {
  const TokenRefreshResult({required this.ok, this.bundle, this.error = ''});
  final bool ok;
  final OAuthTokenBundle? bundle;
  final String error;
}
