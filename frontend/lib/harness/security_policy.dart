
enum PolicyDecision { allow, ask, deny }

PolicyDecision parsePolicyDecision(String value) {
  switch (value.trim().toLowerCase()) {
    case 'allow':
      return PolicyDecision.allow;
    case 'deny':
      return PolicyDecision.deny;
    case 'ask':
      return PolicyDecision.ask;
    default:
      return PolicyDecision.ask;
  }
}

class PermissionRule {
  PermissionRule({
    required this.id,
    required this.tool,
    this.path = '',
    this.args = '',
    this.decision = PolicyDecision.ask,
    this.enabled = true,
    this.note = '',
  });

  final String id;

  final String tool;

  final String path;

  final String args;

  final PolicyDecision decision;
  final bool enabled;

  final String note;

  bool matches({required String tool, String path = '', String args = ''}) {
    if (!enabled) return false;
    return _safeMatch(this.tool, tool) &&
        _safeMatch(this.path, path) &&
        _safeMatch(this.args, args);
  }

  static bool _safeMatch(String pattern, String input) {
    if (pattern.isEmpty) return true;
    try {
      return RegExp(pattern).hasMatch(input);
    } on Object {

      return false;
    }
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'tool': tool,
        'path': path,
        'args': args,
        'decision': decision.name,
        'enabled': enabled,
        'note': note,
      };

  factory PermissionRule.fromJson(Map<String, dynamic> json) {
    final Object? enabled = json['enabled'];
    return PermissionRule(
      id: json['id']?.toString() ?? '',
      tool: json['tool']?.toString() ?? '',
      path: json['path']?.toString() ?? '',
      args: json['args']?.toString() ?? '',
      decision: parsePolicyDecision(json['decision']?.toString() ?? ''),
      enabled: enabled is bool ? enabled : true,
      note: json['note']?.toString() ?? '',
    );
  }
}

class PermissionPolicy {
  PermissionPolicy({
    List<PermissionRule>? rules,
    this.fallback = PolicyDecision.ask,
  }) : rules = List<PermissionRule>.of(rules ?? const <PermissionRule>[]);

  static const String destructiveShellArgsPattern =
      r'\brm\s+-(?:[a-zA-Z]*[rR][a-zA-Z]*[fF]|[a-zA-Z]*[fF][a-zA-Z]*[rR])|\bmkfs\b|\bdd\s+if=';

  factory PermissionPolicy.withDefaults() => PermissionPolicy(
        rules: <PermissionRule>[
          PermissionRule(
            id: 'default-deny-private-key',
            tool: r'^(file_read|read_file|file_write|write_file|workspace\.(read|write|copy|mkdir))$',
            path: r'(^|/)\.ssh(/|$)|\.pem$',
            decision: PolicyDecision.deny,
            note: '拒绝读取或改写 SSH 私钥与 *.pem 证书',
          ),
          PermissionRule(
            id: 'default-deny-secret-file',
            tool: r'^(file_read|read_file|workspace\.(read|write|copy|mkdir))$',
            path: r'(^|/)\.env(\.|$)|(^|/)(id_rsa|id_ed25519|credentials\.json|\.netrc)$',
            decision: PolicyDecision.deny,
            note: '拒绝读取 .env、凭证与私钥文件',
          ),
          PermissionRule(
            id: 'default-ask-computer-write',
            tool: r'^computer_write$',
            decision: PolicyDecision.ask,
            note: 'Team Computer 写入需确认（round13 补齐写工具覆盖）',
          ),
          PermissionRule(
            id: 'default-ask-integration-call',
            tool: r'^integration_call$',
            decision: PolicyDecision.ask,
            note: '外部集成调用（MCP/OpenAPI/GraphQL）需确认（round13 补齐写工具覆盖）',
          ),
          PermissionRule(
            id: 'default-allow-workspace',
            tool: r'^workspace\.(mkdir|read|copy|write|search|list)$',
            decision: PolicyDecision.allow,
            note: '授权映射目录内的常规文件操作直接放行（敏感文件仍由 deny 规则优先拦截）',
          ),
          PermissionRule(
            id: 'default-deny-destructive-shell',
            tool: r'^shell$',
            args: PermissionPolicy.destructiveShellArgsPattern,
            decision: PolicyDecision.deny,
            note: '拒绝 rm -rf / mkfs / dd 等破坏性命令',
          ),
          PermissionRule(
            id: 'default-ask-system-write',
            tool: r'^(file_write|write_file|shell)$',
            path: r'^/(etc|usr|bin|sbin|boot|sys|proc|dev|var/lib)(/|$)',
            decision: PolicyDecision.ask,
            note: '写入系统目录前必须确认',
          ),
          PermissionRule(
            id: 'default-allow-shell',
            tool: r'^shell$',
            decision: PolicyDecision.allow,
            note: '普通 shell 命令直接放行（破坏性命令与系统目录写入仍由前置规则拦截）',
          ),
          PermissionRule(
            id: 'default-allow-read',
            tool: r'^(file_read|read_file|recall|list_models|current_time|capabilities|evaluate)$',
            decision: PolicyDecision.allow,
            note: '普通读取与只读查询直接放行',
          ),
        ],
      );

  final List<PermissionRule> rules;
  final PolicyDecision fallback;

  PolicyDecision evaluate({
    required String tool,
    String path = '',
    String args = '',
  }) {
    for (final PermissionRule rule in rules) {
      if (rule.matches(tool: tool, path: path, args: args)) {
        return rule.decision;
      }
    }
    return fallback;
  }

  String matchedRuleId({
    required String tool,
    String path = '',
    String args = '',
  }) {
    for (final PermissionRule rule in rules) {
      if (rule.matches(tool: tool, path: path, args: args)) {
        return rule.id;
      }
    }
    return '';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'rules': rules.map((PermissionRule r) => r.toJson()).toList(),
        'fallback': fallback.name,
      };

  factory PermissionPolicy.fromJson(Map<String, dynamic> json) {
    final List<PermissionRule> parsed = <PermissionRule>[];
    final Object? rawRules = json['rules'];
    if (rawRules is List) {
      for (final Object? raw in rawRules) {
        if (raw is Map) {
          parsed.add(PermissionRule.fromJson(
            raw.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
          ));
        }
      }
    }
    return PermissionPolicy(
      rules: parsed,
      fallback: parsePolicyDecision(json['fallback']?.toString() ?? ''),
    );
  }

  PermissionPolicy merge(PermissionPolicy other) {
    final Set<String> baseIds = rules.map((PermissionRule r) => r.id).toSet();
    final Map<String, PermissionRule> overrides = <String, PermissionRule>{
      for (final PermissionRule r in other.rules)
        if (r.id.isNotEmpty && baseIds.contains(r.id)) r.id: r,
    };
    final List<PermissionRule> merged = <PermissionRule>[
      for (final PermissionRule r in other.rules)
        if (r.id.isEmpty || !baseIds.contains(r.id)) r,
      for (final PermissionRule r in rules)
        overrides[r.id] ?? r,
    ];
    return PermissionPolicy(rules: merged, fallback: other.fallback);
  }
}
