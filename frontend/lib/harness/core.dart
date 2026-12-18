import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:tangram/harness/security_policy.dart';

class CancelledException implements Exception {
  CancelledException(this.reason);
  final Object? reason;
  @override
  String toString() => 'CancelledException${reason == null ? '' : ': $reason'}';
}

class CancelToken {
  CancelToken._();

  final List<void Function()> _listeners = <void Function()>[];
  bool _cancelled = false;
  Object? _reason;

  bool get isCancelled => _cancelled;
  Object? get cancelReason => _reason;

  Future<void> get onCancel {
    final completer = Completer<void>.sync();
    if (_cancelled) {
      completer.complete();
    } else {
      _listeners.add(completer.complete);
    }
    return completer.future;
  }

  void throwIfCancelled() {
    if (_cancelled) throw CancelledException(_reason);
  }

  void _cancel(Object? reason) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      scheduleMicrotask(listener);
    }
  }
}

class CancelTokenSource {
  CancelTokenSource() : token = CancelToken._();
  final CancelToken token;
  void cancel([Object? reason]) => token._cancel(reason);
}

Future<T> cancellable<T>(CancelToken? token, Future<T> Function() work) {
  if (token == null) return work();
  return Future.any<T>(<Future<T>>[
    work(),
    token.onCancel.then<T>((_) => throw CancelledException(token.cancelReason)),
  ]);
}

enum ApprovalTier { read, write, exec }

class ToolResult {
  const ToolResult.ok(this.content, {this.data}) : ok = true, error = '';
  const ToolResult.error(this.error) : ok = false, content = '', data = null;

  final bool ok;
  final String content;
  final String error;
  final Object? data;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'ok': ok,
    'content': content,
    if (error.isNotEmpty) 'error': error,
    if (data != null) 'data': data,
  };
}

typedef ToolExecute =
    Future<ToolResult> Function(
      Map<String, dynamic> arguments,
      CancelToken? cancelToken,
    );

class AgentTool {
  const AgentTool({
    required this.name,
    required this.description,
    required this.execute,
    this.parameters = const <String, dynamic>{},
    this.tier = ApprovalTier.read,
    this.label,
  });

  final String name;
  final String description;
  final ToolExecute execute;
  final Map<String, dynamic> parameters;
  final ApprovalTier tier;
  final String? label;

  Map<String, dynamic> describe() => <String, dynamic>{
    'name': name,
    'description': description,
    'parameters': parameters,
    'tier': tier.name,
  };
}

class ToolNotFoundException implements Exception {
  ToolNotFoundException(this.name);
  final String name;
  @override
  String toString() => 'ToolNotFoundException: $name';
}

class ToolValidationException implements Exception {
  ToolValidationException(this.message);
  final String message;
  @override
  String toString() => 'ToolValidationException: $message';
}

Map<String, dynamic> validateToolArguments({
  required Map<String, dynamic> arguments,
  required Map<String, dynamic> schema,
  required String toolName,
}) {
  final props = schema['properties'];
  final required = schema['required'];
  if (required is List) {
    for (final key in required) {
      if (!arguments.containsKey(key) || arguments[key] == null) {
        throw ToolValidationException('$toolName 缺少必填参数 "$key"');
      }
    }
  }
  if (props is Map) {
    props.forEach((dynamic key, dynamic spec) {
      final String k = key.toString();
      if (!arguments.containsKey(k) || arguments[k] == null) return;
      if (spec is! Map) return;
      final value = arguments[k];
      final String type = (spec['type'] ?? '').toString();
      bool mismatch = false;
      switch (type) {
        case 'string':
          mismatch = value is! String;
        case 'integer':
          mismatch = value is! int;
        case 'number':
          mismatch = value is! num;
        case 'boolean':
          mismatch = value is! bool;
        case 'array':
          mismatch = value is! List;
        case 'object':
          mismatch = value is! Map;
      }
      if (mismatch) {
        throw ToolValidationException(
          '$toolName 参数 "$k" 类型应为 $type，实际为 ${value.runtimeType}',
        );
      }
      final en = spec['enum'];
      if (en is List && !en.contains(value)) {
        throw ToolValidationException('$toolName 参数 "$k" 取值不在允许集合内');
      }
      if (value is num) {
        final lo = spec['minimum'];
        final hi = spec['maximum'];
        if (lo is num && value < lo) {
          throw ToolValidationException('$toolName 参数 "$k" 小于最小值 $lo');
        }
        if (hi is num && value > hi) {
          throw ToolValidationException('$toolName 参数 "$k" 大于最大值 $hi');
        }
      }
    });
  }
  return Map<String, dynamic>.unmodifiable(arguments);
}

class ToolPolicyAuditEvent {
  const ToolPolicyAuditEvent({
    required this.tool,
    required this.decision,
    required this.rule,
    required this.detail,
  });

  final String tool;
  final String decision;
  final String rule;

  final String detail;
}

typedef ToolPolicyAuditCallback = void Function(ToolPolicyAuditEvent event);

class ToolRegistry {
  ToolRegistry([Iterable<AgentTool> tools = const <AgentTool>[]]) {
    registerAll(tools);
  }

  final Map<String, AgentTool> _tools = <String, AgentTool>{};
  final List<String> duplicateNotes = <String>[];

  Future<PermissionPolicy?> Function()? policyProvider;

  Future<bool> Function(String tool, Map<String, dynamic> args)?
  onApprovalRequired;

  ToolPolicyAuditCallback? onPolicyDecision;

  int allowSampleEvery = 100;

  int _allowSampleCount = 0;

  static const Set<String> _selfGuardedTools = <String>{'shell'};

  int get length => _tools.length;
  List<String> get names => List<String>.unmodifiable(_tools.keys);
  List<AgentTool> get tools => List<AgentTool>.unmodifiable(_tools.values);

  void register(AgentTool tool) {
    if (tool.name.isEmpty) {
      throw ArgumentError('工具名不能为空');
    }
    if (_tools.containsKey(tool.name)) {
      duplicateNotes.add('重复工具名 ${tool.name}：后者覆盖前者');
    }
    _tools[tool.name] = tool;
  }

  void registerAll(Iterable<AgentTool> tools) {
    for (final t in tools) {
      register(t);
    }
  }

  bool unregister(String name) => _tools.remove(name) != null;
  AgentTool? lookup(String name) => _tools[name];
  bool contains(String name) => _tools.containsKey(name);

  Future<ToolResult> run(
    String name,
    Map<String, dynamic> arguments, {
    CancelToken? cancelToken,
  }) async {
    try {
      final tool = lookup(name);
      if (tool == null) throw ToolNotFoundException(name);
      final validated = validateToolArguments(
        arguments: arguments,
        schema: tool.parameters,
        toolName: name,
      );
      tool.throwIfCancelled(cancelToken);
      final Map<String, dynamic>? denied = await _policyCheck(
        name,
        tool,
        validated,
      );
      if (denied != null) return ToolResult.error(denied['error'] as String);

      try {
        return await tool.execute(validated, cancelToken);
      } on Object catch (e) {
        _emitPolicyError(name, e);
        rethrow;
      }
    } on Object catch (e) {
      return ToolResult.error('$e');
    }
  }

  Future<Map<String, dynamic>?> _policyCheck(
    String name,
    AgentTool tool,
    Map<String, dynamic> validated,
  ) async {
    if (tool.tier == ApprovalTier.read) return null;
    if (_selfGuardedTools.contains(name) || name.startsWith('workspace.')) {
      return null;
    }
    final Future<PermissionPolicy?> Function()? provider = policyProvider;
    if (provider == null) return null;
    final PermissionPolicy? policy = await provider();
    if (policy == null) return null;
    String argsText;
    try {
      argsText = jsonEncode(validated);
    } on Object {
      argsText = validated.toString();
    }
    if (argsText.length > 500) argsText = argsText.substring(0, 500);
    String path = '';
    for (final String k in <String>['path', 'file', 'cwd', 'command']) {
      final Object? v = validated[k];
      if (v is String && v.isNotEmpty) {
        path = v;
        break;
      }
    }
    final PolicyDecision decision = policy.evaluate(
      tool: name,
      path: path,
      args: argsText,
    );
    if (decision == PolicyDecision.deny) {
      _emitPolicyDecision(
        'deny',
        policy.matchedRuleId(tool: name, path: path, args: argsText),
        name,
        argsText,
      );
      return <String, dynamic>{'ok': false, 'error': '工具 $name 被安全策略拒绝执行'};
    }
    if (decision == PolicyDecision.ask) {
      final Future<bool> Function(String, Map<String, dynamic>)? hook =
          onApprovalRequired;
      if (hook == null) {
        _emitPolicyDecision(
          'ask_denied',
          policy.matchedRuleId(tool: name, path: path, args: argsText),
          name,
          argsText,
          note: '无审批入口',
        );
        return <String, dynamic>{
          'ok': false,
          'error': '工具 $name 需人工确认后才能执行（已建审批单，批准后重试）',
        };
      }
      final bool approved = await hook(name, validated);
      if (approved) {
        _emitPolicyDecision(
          'ask_approved',
          policy.matchedRuleId(tool: name, path: path, args: argsText),
          name,
          argsText,
        );
      } else {
        _emitPolicyDecision(
          'ask_denied',
          policy.matchedRuleId(tool: name, path: path, args: argsText),
          name,
          argsText,
        );
        return <String, dynamic>{
          'ok': false,
          'error': '工具 $name 需人工确认后才能执行（已建审批单，批准后重试）',
        };
      }
    }

    if (decision == PolicyDecision.allow && allowSampleEvery > 0) {
      _allowSampleCount++;
      if (_allowSampleCount % allowSampleEvery == 0) {
        _emitPolicyDecision(
          'allow',
          policy.matchedRuleId(tool: name, path: path, args: argsText),
          name,
          argsText,
          note: 'sample=1/$allowSampleEvery #$_allowSampleCount',
        );
      }
    }
    return null;
  }

  void _emitPolicyError(String tool, Object e) {
    final ToolPolicyAuditCallback? cb = onPolicyDecision;
    if (cb == null) return;
    final String text = '$e';
    final String clipped = text.length > 120 ? text.substring(0, 120) : text;
    try {
      cb(
        ToolPolicyAuditEvent(
          tool: tool,
          decision: 'error',
          rule: '',
          detail: 'tool=$tool error=${e.runtimeType}: $clipped',
        ),
      );
    } on Object {}
  }

  void _emitPolicyDecision(
    String decision,
    String ruleId,
    String tool,
    String argsText, {
    String note = '',
  }) {
    final ToolPolicyAuditCallback? cb = onPolicyDecision;
    if (cb == null) return;
    final String args = argsText.length > 160
        ? argsText.substring(0, 160)
        : argsText;
    final String detail =
        'tool=$tool rule=$ruleId args=$args${note.isEmpty ? '' : ' $note'}';
    try {
      cb(
        ToolPolicyAuditEvent(
          tool: tool,
          decision: decision,
          rule: ruleId,
          detail: detail,
        ),
      );
    } on Object {}
  }

  List<Map<String, dynamic>> describe() =>
      tools.map((AgentTool t) => t.describe()).toList(growable: false);
}

extension _ToolCancel on AgentTool {
  void throwIfCancelled(CancelToken? token) => token?.throwIfCancelled();
}

enum TrajectoryCellKind {
  system,
  user,
  context,
  message,
  tool,
  result,
  compacted,
}

class TrajectoryCell {
  const TrajectoryCell(
    this.kind,
    this.text, {
    this.meta = const <String, dynamic>{},
  });
  final TrajectoryCellKind kind;
  final String text;
  final Map<String, dynamic> meta;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'kind': kind.name,
    'text': text,
    if (meta.isNotEmpty) 'meta': meta,
  };
}

class TrajectorySnapshot {
  TrajectorySnapshot(this.goal, [List<TrajectoryCell>? cells])
    : _cells = List<TrajectoryCell>.unmodifiable(cells ?? <TrajectoryCell>[]);

  final String goal;
  final List<TrajectoryCell> _cells;

  List<TrajectoryCell> get cells => _cells;
  int get length => _cells.length;

  TrajectorySnapshot append(
    TrajectoryCellKind kind,
    String text, {
    Map<String, dynamic> meta = const <String, dynamic>{},
  }) => TrajectorySnapshot(goal, <TrajectoryCell>[
    ..._cells,
    TrajectoryCell(kind, text, meta: meta),
  ]);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'goal': goal,
    'cells': _cells.map((TrajectoryCell c) => c.toJson()).toList(),
  };

  String exportMarkdown() {
    final buf = StringBuffer('# Trajectory: $goal\n\n');
    for (final c in _cells) {
      buf.writeln('- **${c.kind.name}**: ${c.text}');
    }
    return buf.toString();
  }
}

class ExpressionException implements Exception {
  ExpressionException(this.message);
  final String message;
  @override
  String toString() => 'ExpressionException: $message';
}

enum _T {
  num,
  str,
  ident,
  plus,
  minus,
  star,
  slash,
  percent,
  eq,
  neq,
  lt,
  lte,
  gt,
  gte,
  and,
  or,
  not,
  question,
  colon,
  lparen,
  rparen,
  comma,
  eof,
}

class _Tok {
  const _Tok(this.type, this.text, this.value);
  final _T type;
  final String text;
  final Object? value;
}

class SafeExpression {
  SafeExpression._(this._tokens, this._vars);

  final List<_Tok> _tokens;
  final Map<String, Object?> _vars;
  int _pos = 0;

  static Object? eval(String source, {Map<String, Object?> vars = const {}}) {
    if (source.trim().isEmpty) {
      throw ExpressionException('表达式为空');
    }
    if (source.length > 2048) {
      throw ExpressionException('表达式过长（上限 2048 字符）');
    }
    final parser = SafeExpression._(_tokenize(source), vars).._guardTokens();
    final result = parser._ternary();
    if (parser._peek().type != _T.eof) {
      throw ExpressionException('表达式尾部存在多余内容：${parser._peek().text}');
    }
    return result;
  }

  void _guardTokens() {
    for (final t in _tokens) {
      if (t.type == _T.ident && !_isAllowedIdent(t.text)) {
        throw ExpressionException('不允许的标识符：${t.text}');
      }
    }
  }

  static bool _isAllowedIdent(String s) =>
      s == 'true' ||
      s == 'false' ||
      s == 'null' ||
      s == 'pi' ||
      s == 'e' ||
      _functions.containsKey(s) ||
      _varsAllowed.contains(s);

  static const Set<String> _varsAllowed = <String>{
    'x',
    'y',
    'z',
    'a',
    'b',
    'c',
    'n',
    'value',
    'answer',
  };

  static const Map<String, int> _functions = <String, int>{
    'abs': 1,
    'min': 2,
    'max': 2,
    'sqrt': 1,
    'round': 1,
    'floor': 1,
    'ceil': 1,
    'pow': 2,
    'len': 1,
    'lower': 1,
    'upper': 1,
    'str': 1,
    'int': 1,
    'log': 1,
    'sin': 1,
    'cos': 1,
  };

  _Tok _peek() => _tokens[_pos];
  _Tok _next() => _tokens[_pos++];

  bool _match(_T t) {
    if (_peek().type == t) {
      _pos++;
      return true;
    }
    return false;
  }

  Object? _ternary() {
    final cond = _or();
    if (_match(_T.question)) {
      final a = _ternary();
      if (!_match(_T.colon)) {
        throw ExpressionException('三元表达式缺少 ":"');
      }
      final b = _ternary();
      return _truthy(cond) ? a : b;
    }
    return cond;
  }

  Object? _or() {
    var v = _and();
    while (_match(_T.or)) {
      final r = _and();
      v = _truthy(v) || _truthy(r);
    }
    return v;
  }

  Object? _and() {
    var v = _equality();
    while (_match(_T.and)) {
      final r = _equality();
      v = _truthy(v) && _truthy(r);
    }
    return v;
  }

  Object? _equality() {
    var v = _comparison();
    while (true) {
      if (_match(_T.eq)) {
        v = _looseEq(v, _comparison());
      } else if (_match(_T.neq)) {
        v = !_looseEq(v, _comparison());
      } else {
        return v;
      }
    }
  }

  Object? _comparison() {
    var v = _additive();
    while (true) {
      final t = _peek().type;
      if (t == _T.lt || t == _T.lte || t == _T.gt || t == _T.gte) {
        _pos++;
        final r = _additive();
        final num l = _asNum(v);
        final num rr = _asNum(r);
        v = t == _T.lt
            ? l < rr
            : t == _T.lte
            ? l <= rr
            : t == _T.gt
            ? l > rr
            : l >= rr;
      } else {
        return v;
      }
    }
  }

  Object? _additive() {
    var v = _multiplicative();
    while (true) {
      if (_match(_T.plus)) {
        final r = _multiplicative();
        v = (v is String || r is String) ? '$v$r' : _asNum(v) + _asNum(r);
      } else if (_match(_T.minus)) {
        v = _asNum(v) - _asNum(_multiplicative());
      } else {
        return v;
      }
    }
  }

  Object? _multiplicative() {
    var v = _unary();
    while (true) {
      if (_match(_T.star)) {
        v = _asNum(v) * _asNum(_unary());
      } else if (_match(_T.slash)) {
        final d = _asNum(_unary());
        if (d == 0) throw ExpressionException('除以零');
        v = _asNum(v) / d;
      } else if (_match(_T.percent)) {
        final d = _asNum(_unary());
        if (d == 0) throw ExpressionException('对零取模');
        v = _asNum(v) % d;
      } else {
        return v;
      }
    }
  }

  Object? _unary() {
    if (_match(_T.minus)) return -_asNum(_unary());
    if (_match(_T.plus)) return _asNum(_unary());
    if (_match(_T.not)) return !_truthy(_unary());
    return _primary();
  }

  Object? _primary() {
    final t = _next();
    switch (t.type) {
      case _T.num:
      case _T.str:
        return t.value;
      case _T.ident:
        if (t.text == 'true') return true;
        if (t.text == 'false') return false;
        if (t.text == 'null') return null;
        if (t.text == 'pi') return math.pi;
        if (t.text == 'e') return math.e;
        if (_match(_T.lparen)) {
          final args = <Object?>[];
          if (_peek().type != _T.rparen) {
            args.add(_ternary());
            while (_match(_T.comma)) {
              args.add(_ternary());
            }
          }
          if (!_match(_T.rparen)) {
            throw ExpressionException('函数 ${t.text} 缺少右括号');
          }
          final arity = _functions[t.text];
          if (arity == null) {
            throw ExpressionException('未知函数：${t.text}');
          }
          if (args.length != arity) {
            throw ExpressionException('函数 ${t.text} 需要 $arity 个参数');
          }
          return _call(t.text, args);
        }
        if (_vars.containsKey(t.text)) return _vars[t.text];

        return 0;
      case _T.lparen:
        final v = _ternary();
        if (!_match(_T.rparen)) {
          throw ExpressionException('缺少右括号');
        }
        return v;
      case _T.eof:
        throw ExpressionException('表达式意外结束');
      default:
        throw ExpressionException('位置 $_pos 出现非预期符号：${t.text}');
    }
  }

  Object? _call(String name, List<Object?> a) {
    switch (name) {
      case 'abs':
        return _asNum(a[0]).abs();
      case 'min':
        return math.min(_asNum(a[0]), _asNum(a[1]));
      case 'max':
        return math.max(_asNum(a[0]), _asNum(a[1]));
      case 'sqrt':
        final v = _asNum(a[0]);
        if (v < 0) throw ExpressionException('sqrt 不接受负数');
        return math.sqrt(v);
      case 'round':
        return _asNum(a[0]).round();
      case 'floor':
        return _asNum(a[0]).floor();
      case 'ceil':
        return _asNum(a[0]).ceil();
      case 'pow':
        return math.pow(_asNum(a[0]), _asNum(a[1]));
      case 'log':
        return math.log(_asNum(a[0]));
      case 'sin':
        return math.sin(_asNum(a[0]));
      case 'cos':
        return math.cos(_asNum(a[0]));
      case 'len':
        return a[0].toString().length;
      case 'lower':
        return a[0].toString().toLowerCase();
      case 'upper':
        return a[0].toString().toUpperCase();
      case 'str':
        return a[0].toString();
      case 'int':
        return _asNum(a[0]).toInt();
    }
    throw ExpressionException('未知函数：$name');
  }

  static num _asNum(Object? v) {
    if (v is num) return v;
    if (v is bool) return v ? 1 : 0;
    if (v == null) return 0;
    final n = num.tryParse(v.toString());
    if (n == null) throw ExpressionException('"$v" 不能作为数字参与运算');
    return n;
  }

  static bool _truthy(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v == null) return false;
    if (v is String) return v.isNotEmpty;
    return true;
  }

  static bool _looseEq(Object? a, Object? b) {
    if (a is num && b is num) return a == b;
    return a.toString() == b.toString();
  }

  static List<_Tok> _tokenize(String s) {
    final out = <_Tok>[];
    var i = 0;
    while (i < s.length) {
      final c = s[i];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
        i++;
        continue;
      }
      if (_isDigit(c) || (c == '.' && i + 1 < s.length && _isDigit(s[i + 1]))) {
        final start = i;
        var dot = false;
        while (i < s.length && (_isDigit(s[i]) || (!dot && s[i] == '.'))) {
          if (s[i] == '.') dot = true;
          i++;
        }
        final text = s.substring(start, i);
        final n = num.tryParse(text);
        if (n == null) throw ExpressionException('非法数字：$text');
        out.add(_Tok(_T.num, text, n));
        continue;
      }
      if (c == '"' || c == "'") {
        final quote = c;
        i++;
        final buf = StringBuffer();
        var closed = false;
        while (i < s.length) {
          if (s[i] == quote) {
            closed = true;
            i++;
            break;
          }
          if (s[i] == '\\' && i + 1 < s.length) {
            i++;
            final e = s[i];
            buf.write(
              e == 'n'
                  ? '\n'
                  : e == 't'
                  ? '\t'
                  : e,
            );
          } else {
            buf.write(s[i]);
          }
          i++;
        }
        if (!closed) throw ExpressionException('字符串未闭合');
        out.add(_Tok(_T.str, buf.toString(), buf.toString()));
        continue;
      }
      if (_isIdentStart(c)) {
        final start = i;
        while (i < s.length && _isIdentPart(s[i])) {
          i++;
        }
        out.add(_Tok(_T.ident, s.substring(start, i), null));
        continue;
      }
      String two = i + 1 < s.length ? s.substring(i, i + 2) : '';
      final twoMap = <String, _T>{
        '==': _T.eq,
        '!=': _T.neq,
        '<=': _T.lte,
        '>=': _T.gte,
        '&&': _T.and,
        '||': _T.or,
      };
      if (twoMap.containsKey(two)) {
        out.add(_Tok(twoMap[two]!, two, null));
        i += 2;
        continue;
      }
      final oneMap = <String, _T>{
        '+': _T.plus,
        '-': _T.minus,
        '*': _T.star,
        '/': _T.slash,
        '%': _T.percent,
        '<': _T.lt,
        '>': _T.gt,
        '!': _T.not,
        '?': _T.question,
        ':': _T.colon,
        '(': _T.lparen,
        ')': _T.rparen,
        ',': _T.comma,
      };
      final t = oneMap[c];
      if (t == null) throw ExpressionException('非法字符：$c');
      out.add(_Tok(t, c, null));
      i++;
    }
    out.add(const _Tok(_T.eof, '<eof>', null));
    return out;
  }

  static bool _isDigit(String c) =>
      c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;
  static bool _isIdentStart(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || c == '_';
  }

  static bool _isIdentPart(String c) => _isIdentStart(c) || _isDigit(c);
}
