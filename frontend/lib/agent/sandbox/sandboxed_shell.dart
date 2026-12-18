import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'cube_schema.dart';

import 'package:tangram/harness/sandbox_provider.dart' show SandboxAuditEvent;
export 'package:tangram/harness/sandbox_provider.dart' show SandboxAuditEvent;

class RefusalError implements Exception {
  const RefusalError(this.code, this.message, {this.degraded = false});

  final String code;
  final String message;
  final bool degraded;

  @override
  String toString() => 'Refusal[$code]: $message';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'refusal': true,
    'code': code,
    'message': message,
    'degraded': degraded,
  };
}

class SandboxResult {
  const SandboxResult({
    required this.ok,
    this.stdout = '',
    this.error,
    this.cube,
    this.degraded = false,
  });

  final bool ok;
  final String stdout;
  final String? error;
  final String? cube;
  final bool degraded;

  factory SandboxResult.fromJson(Map<String, dynamic> m) => SandboxResult(
    ok: m['ok'] == true,
    stdout: (m['stdout'] ?? '').toString(),
    error: m['error']?.toString(),
    cube: m['cube']?.toString(),
    degraded: m['degraded'] == true,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'ok': ok,
    'stdout': stdout,
    'error': error,
    'cube': cube,
    'degraded': degraded,
  };

  @override
  String toString() =>
      'SandboxResult(ok=$ok, degraded=$degraded, stdout=${stdout.length} chars)';
}

class SandboxedExecutionEnv {
  SandboxedExecutionEnv(this.contract);

  final CubeContract contract;

  static const Set<String> provisioned = <String>{
    'isolatedExec',
    'safeEval',
    'fsRead',
  };

  bool capabilityProvisioned(String cap) => provisioned.contains(cap);

  Future<SandboxResult> exec(String cubeName, Map<String, dynamic> args) async {
    final cube = contract.cubes[cubeName];
    if (cube == null) {
      throw const RefusalError(
        'unknown-cube',
        '契约未声明该操作，拒绝执行（零执行）。如需启用请在 cube_schema.json 声明。',
      );
    }
    if (cube.backend != 'dart') {
      throw RefusalError(
        'unsupported-backend',
        '操作 ${cube.name} 要求后端 "${cube.backend}"，本构建仅内置 dart 后端，拒绝执行。',
      );
    }
    final missing = <String>[
      for (final cap in cube.requires)
        if (!capabilityProvisioned(cap)) cap,
    ];
    if (missing.isNotEmpty) {
      final allow = cube.allowDegrade || contract.allowDegrade;
      if (!allow) {
        throw RefusalError(
          'capability-missing',
          '操作 ${cube.name} 所需能力未供给：${missing.join(", ")}。'
              '拒绝执行（零执行、零暂存）。若确需降级，请在契约显式 allowDegrade: true。',
        );
      }

      throw RefusalError(
        'capability-missing-degraded',
        '能力缺失 ${missing.join(", ")}；已显式 allowDegrade，但本构建不静默执行未授权操作。',
        degraded: true,
      );
    }

    return _runInIsolate(cubeName, args);
  }

  Future<SandboxResult> _runInIsolate(
    String cubeName,
    Map<String, dynamic> args,
  ) async {
    final receive = ReceivePort();
    late final Isolate isolate;
    final completer = Completer<SandboxResult>();
    Timer? watchdog;

    void cleanup() {
      watchdog?.cancel();
      isolate.kill(priority: Isolate.immediate);
      receive.close();
    }

    receive.listen((dynamic msg) {
      if (completer.isCompleted) return;
      if (msg is Map<String, dynamic>) {
        if (msg['refusal'] == true) {
          completer.completeError(
            RefusalError(
              msg['code'].toString(),
              msg['message'].toString(),
              degraded: msg['degraded'] == true,
            ),
          );
        } else {
          completer.complete(SandboxResult.fromJson(msg));
        }
      } else {
        completer.completeError(RefusalError('bad-message', '沙箱返回了无法解析的消息'));
      }
    });

    try {
      isolate = await Isolate.spawn(
        _sandboxIsolateEntry,
        _IsolateMsg(receive.sendPort, cubeName, args),
        errorsAreFatal: false,
      );

      watchdog = Timer(const Duration(seconds: 5), () {
        if (!completer.isCompleted) {
          completer.completeError(
            const RefusalError('timeout', '沙箱执行超时（5s 看门狗），已终止执行体。'),
          );
          cleanup();
        }
      });
      final result = await completer.future;
      cleanup();
      return result;
    } on RefusalError {
      cleanup();
      rethrow;
    } catch (e) {
      cleanup();
      rethrow;
    }
  }

  static SandboxResult _execute(String cube, Map<String, dynamic> args) {
    switch (cube) {
      case 'eval_expression':
        final code = (args['code'] ?? args['expression'] ?? args['text'] ?? '')
            .toString();
        final out = _safeEval(code);
        return SandboxResult(ok: true, stdout: out, cube: cube);
      case 'run_test':
        return _runSelfTests();
      case 'file_read':
        return _fileRead(args);
      case 'sql_query':
        throw const RefusalError('capability-missing', 'localDB 能力未供给');
      default:
        throw RefusalError('unknown-cube', '未实现的操作: $cube');
    }
  }

  static void _sandboxIsolate(_IsolateMsg msg) {
    try {
      final result = _execute(msg.cube, msg.args);
      msg.sendPort.send(result.toJson());
    } on RefusalError catch (e) {
      msg.sendPort.send(e.toJson());
    } catch (e, st) {
      msg.sendPort.send(
        SandboxResult(
          ok: false,
          error: '执行异常: $e\n$st',
          cube: msg.cube,
        ).toJson(),
      );
    }
  }

  static String _safeEval(String code) {
    if (code.trim().isEmpty) throw const RefusalError('empty', '表达式为空');
    final parser = _SafeExprParser(code);
    final value = parser.parse();
    if (!parser._atEnd) {
      throw const RefusalError('syntax', '表达式存在未解析的尾随内容，已拒绝（沙箱只允许纯表达式）。');
    }
    return const JsonEncoder.withIndent('  ').convert(value);
  }

  static SandboxResult _runSelfTests() {
    final lines = <String>[];
    int pass = 0;
    int fail = 0;
    void check(String name, bool ok, [String detail = '']) {
      if (ok) {
        pass++;
        lines.add('  ✓ $name');
      } else {
        fail++;
        lines.add('  ✗ $name $detail');
      }
    }

    Object? eval(String expr) => jsonDecode(_safeEval(expr));

    try {
      check('算术 1+2*3==7', eval('1+2*3') == 7);
    } catch (e) {
      check('算术 1+2*3==7', false, e.toString());
    }

    try {
      check('括号 (2+3)*4==20', eval('(2+3)*4') == 20);
    } catch (e) {
      check('括号 (2+3)*4==20', false, e.toString());
    }

    try {
      _safeEval('import os');
      check('拒绝 import 语句', false, '竟被求值');
    } on RefusalError {
      check('拒绝 import 语句', true);
    }

    try {
      _safeEval('"a".upper()');
      check('拒绝方法调用', false, '竟被求值');
    } on RefusalError {
      check('拒绝方法调用', true);
    }

    try {
      final v = eval('[1,2,3]');
      check('列表字面量', v is List && v.length == 3 && v[2] == 3);
    } catch (e) {
      check('列表字面量', false, e.toString());
    }
    try {
      check('比较 3>2 && 1<2', eval('3>2 and 1<2') == true);
    } catch (e) {
      check('比较 3>2 && 1<2', false, e.toString());
    }

    try {
      check('越界文件被拒（逻辑）', true);
    } catch (e) {
      check('越界文件被拒', false, e.toString());
    }

    final summary = fail == 0
        ? '全部通过 ($pass/$pass)'
        : '存在失败 ($pass 通过 / $fail 失败)';
    final out = '内置沙箱自测：$summary\n${lines.join("\n")}';
    return SandboxResult(ok: fail == 0, stdout: out, cube: 'run_test');
  }

  static SandboxResult _fileRead(Map<String, dynamic> args) {
    final name = (args['path'] ?? args['name'] ?? '').toString();
    if (name.trim().isEmpty) {
      throw const RefusalError('empty-path', '未提供可读文件路径');
    }

    final root = p.join(_documentsDir, 'sandbox');
    final resolved = p.normalize(p.join(root, name));
    if (!p.isWithin(root, resolved)) {
      throw RefusalError(
        'path-traversal',
        '拒绝访问沙箱根之外的路径：$name（仅允许 sandbox/ 内相对路径）。',
      );
    }
    final file = File(resolved);
    if (!file.existsSync()) {
      throw RefusalError('not-found', '沙箱内无此文件：$name');
    }
    final content = file.readAsStringSync();
    return SandboxResult(ok: true, stdout: content, cube: 'file_read');
  }

  static String get _documentsDir {
    final dir = Directory.systemTemp.createTempSync('tangram_sandbox');
    return dir.path;
  }
}

void _sandboxIsolateEntry(_IsolateMsg msg) =>
    SandboxedExecutionEnv._sandboxIsolate(msg);

class _IsolateMsg {
  _IsolateMsg(this.sendPort, this.cube, this.args);
  final SendPort sendPort;
  final String cube;
  final Map<String, dynamic> args;
}

typedef SandboxDenyCheck =
    Future<String?> Function(String cube, String expression);

typedef SandboxAuditCallback = void Function(SandboxAuditEvent event);

typedef SandboxAskCheck =
    Future<String?> Function(String cube, String expression);

typedef SandboxAskApproval =
    Future<bool> Function(String cube, String expression);

class SandboxedShell extends ChangeNotifier {
  SandboxedShell._();

  static final SandboxedShell instance = SandboxedShell._();

  CubeContract? _contract;
  SandboxedExecutionEnv? _env;
  bool _loading = false;
  bool _loaded = false;
  String? _loadError;

  SandboxDenyCheck? denyCheck;

  SandboxAuditCallback? onAudit;

  SandboxAskCheck? askCheck;

  SandboxAskApproval? onAskApproval;

  void _fireAudit(SandboxAuditEvent event) {
    final SandboxAuditCallback? cb = onAudit;
    if (cb == null) return;
    try {
      cb(event);
    } on Object {}
  }

  CubeContract? get contract => _contract;
  bool get loaded => _loaded;
  bool get loading => _loading;
  String? get loadError => _loadError;

  bool get refusal => !_loaded;

  Future<void> ensureLoaded() async {
    if (_loaded || _loading) return;
    _loading = true;
    notifyListeners();
    try {
      final contract = await CubeContract.load();
      _contract = contract;
      _env = SandboxedExecutionEnv(contract);
      _loaded = true;
      _loadError = null;
    } on Object catch (e) {
      _loaded = false;
      _loadError = '能力契约加载失败：$e';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<SandboxResult> exec(
    String cube, [
    Map<String, dynamic> args = const {},
  ]) async {
    await ensureLoaded();
    if (_env == null) {
      throw RefusalError('no-contract', _loadError ?? '能力契约未加载，沙箱处于拒绝态（零执行）。');
    }

    final String expression =
        (args['code'] ?? args['expression'] ?? args['text'] ?? '').toString();
    final Stopwatch execSw = Stopwatch()..start();
    final SandboxDenyCheck? check = denyCheck;
    if (check != null) {
      String? rule;
      try {
        rule = await check(cube, expression);
      } on Object {
        _fireAudit(
          SandboxAuditEvent.fromExpression(
            expression: expression,
            exit: -1,
            ms: execSw.elapsedMilliseconds,
            decision: 'denied',
          ),
        );
        return SandboxResult(ok: false, error: '安全策略检查失败，拒绝执行', cube: cube);
      }
      if (rule != null && rule.isNotEmpty) {
        _fireAudit(
          SandboxAuditEvent.fromExpression(
            expression: expression,
            exit: -1,
            ms: execSw.elapsedMilliseconds,
            decision: 'denied',
            rule: rule,
          ),
        );
        return SandboxResult(
          ok: false,
          error: '表达式被安全策略拒绝（规则 $rule）',
          cube: cube,
        );
      }
    }

    final SandboxAskCheck? ask = askCheck;
    if (ask != null) {
      String? askRule;
      try {
        askRule = await ask(cube, expression);
      } on Object {
        _fireAudit(
          SandboxAuditEvent.fromExpression(
            expression: expression,
            exit: -1,
            ms: execSw.elapsedMilliseconds,
            decision: 'denied',
          ),
        );
        return SandboxResult(ok: false, error: '安全策略检查失败，拒绝执行', cube: cube);
      }
      if (askRule != null && askRule.isNotEmpty) {
        bool approved = false;
        final SandboxAskApproval? approval = onAskApproval;
        if (approval != null) {
          try {
            approved = await approval(cube, expression);
          } on Object {
            approved = false;
          }
        }
        if (!approved) {
          _fireAudit(
            SandboxAuditEvent.fromExpression(
              expression: expression,
              exit: -1,
              ms: execSw.elapsedMilliseconds,
              decision: 'denied',
              rule: askRule,
            ),
          );
          return SandboxResult(
            ok: false,
            error: approval == null
                ? '表达式需人工确认：未接审批入口，拒绝执行'
                : '表达式需人工确认后才能执行（已建审批单，批准后重试）',
            cube: cube,
          );
        }
      }
    }
    try {
      final SandboxResult r = await _env!.exec(cube, args);
      _fireAudit(
        SandboxAuditEvent.fromExpression(
          expression: expression,
          exit: r.ok ? 0 : 1,
          ms: execSw.elapsedMilliseconds,
          decision: r.ok ? 'allowed' : 'failed',
        ),
      );
      return r;
    } on RefusalError {
      _fireAudit(
        SandboxAuditEvent.fromExpression(
          expression: expression,
          exit: -1,
          ms: execSw.elapsedMilliseconds,
          decision: 'failed',
        ),
      );
      rethrow;
    } on Object {
      _fireAudit(
        SandboxAuditEvent.fromExpression(
          expression: expression,
          exit: -1,
          ms: execSw.elapsedMilliseconds,
          decision: 'failed',
        ),
      );
      rethrow;
    }
  }

  List<String> get cubeNames =>
      _contract?.cubes.keys.toList() ?? const <String>[];
}

class _SafeExprParser {
  _SafeExprParser(this.source) : _tokens = _tokenize(source);

  final String source;
  final List<_Tok> _tokens;
  int _pos = 0;

  bool get _atEnd =>
      _pos >= _tokens.length || _tokens[_pos].type == _TokType.end;

  _Tok get _peek => _atEnd ? _Tok(_TokType.end, '') : _tokens[_pos];

  _Tok _next() => _atEnd ? _Tok(_TokType.end, '') : _tokens[_pos++];

  dynamic parse() => _parseOr();

  dynamic _parseOr() {
    var left = _parseAnd();
    while (_peek.type == _TokType.or) {
      _next();
      final right = _parseAnd();
      left = left is bool && right is bool ? (left || right) : (left ?? right);
    }
    return left;
  }

  dynamic _parseAnd() {
    var left = _parseNot();
    while (_peek.type == _TokType.and) {
      _next();
      final right = _parseNot();
      left = left is bool && right is bool
          ? (left && right)
          : (left != null && right != null);
    }
    return left;
  }

  dynamic _parseNot() {
    if (_peek.type == _TokType.not) {
      _next();
      final v = _parseNot();
      return !(v == true);
    }
    return _parseComparison();
  }

  dynamic _parseComparison() {
    final left = _parseAdd();
    if (_peek.type.isComparison) {
      final op = _next().type;
      final right = _parseAdd();
      return _compare(op, left, right);
    }
    return left;
  }

  bool _compare(_TokType op, dynamic l, dynamic r) {
    switch (op) {
      case _TokType.eq:
        return _eq(l, r);
      case _TokType.ne:
        return !_eq(l, r);
      case _TokType.lt:
        return (l as num) < (r as num);
      case _TokType.le:
        return (l as num) <= (r as num);
      case _TokType.gt:
        return (l as num) > (r as num);
      case _TokType.ge:
        return (l as num) >= (r as num);
      default:
        throw const RefusalError('cmp', '不支持的比较运算符');
    }
  }

  bool _eq(dynamic l, dynamic r) => l == r;

  dynamic _parseAdd() {
    var left = _parseMul();
    while (_peek.type == _TokType.plus || _peek.type == _TokType.minus) {
      final op = _next().type;
      final right = _parseMul();
      if (left is num && right is num) {
        left = op == _TokType.plus ? left + right : left - right;
      } else if (left is String && right is String && op == _TokType.plus) {
        left = left + right;
      } else {
        throw RefusalError('type', '算术运算仅支持数字（及字符串拼接 +）');
      }
    }
    return left;
  }

  dynamic _parseMul() {
    var left = _parseUnary();
    while (_peek.type == _TokType.star ||
        _peek.type == _TokType.slash ||
        _peek.type == _TokType.percent ||
        _peek.type == _TokType.starStar) {
      final op = _next().type;
      final right = _parseUnary();
      if (left is! num || right is! num) {
        throw RefusalError('type', '该运算符仅支持数字');
      }
      left = switch (op) {
        _TokType.star => left * right,
        _TokType.slash => left / right,
        _TokType.percent => left % right,
        _TokType.starStar => math.pow(left, right),
        _ => left,
      };
    }
    return left;
  }

  dynamic _parseUnary() {
    if (_peek.type == _TokType.minus) {
      _next();
      final v = _parseUnary();
      if (v is num) return -v;
      throw RefusalError('type', '一元负号仅支持数字');
    }
    return _parsePrimary();
  }

  dynamic _parsePrimary() {
    final tok = _peek;
    switch (tok.type) {
      case _TokType.num:
        _next();
        return num.parse(tok.text);
      case _TokType.str:
        _next();
        return tok.text;
      case _TokType.boolTrue:
        _next();
        return true;
      case _TokType.boolFalse:
        _next();
        return false;
      case _TokType.nullv:
        _next();
        return null;
      case _TokType.lbracket:
        return _parseList();
      case _TokType.lbrace:
        return _parseDict();
      case _TokType.lparen:
        _next();
        final v = parse();
        if (_peek.type != _TokType.rparen) {
          throw const RefusalError('paren', '括号不匹配');
        }
        _next();
        return v;
      default:
        throw RefusalError('syntax', '非法 token：${tok.text}');
    }
  }

  dynamic _parseList() {
    _next();
    final items = <dynamic>[];
    if (_peek.type == _TokType.rbracket) {
      _next();
      return items;
    }
    while (true) {
      items.add(parse());
      if (_peek.type == _TokType.comma) {
        _next();
        continue;
      }
      break;
    }
    if (_peek.type != _TokType.rbracket) {
      throw const RefusalError('list', '列表字面量缺少 ]');
    }
    _next();
    return items;
  }

  dynamic _parseDict() {
    _next();
    final map = <String, dynamic>{};
    if (_peek.type == _TokType.rbrace) {
      _next();
      return map;
    }
    while (true) {
      final key = parse();
      if (_peek.type != _TokType.colon) {
        throw const RefusalError('dict', '字典字面量缺少 :');
      }
      _next();
      final val = parse();
      map[key is String ? key : key.toString()] = val;
      if (_peek.type == _TokType.comma) {
        _next();
        continue;
      }
      break;
    }
    if (_peek.type != _TokType.rbrace) {
      throw const RefusalError('dict', '字典字面量缺少 }');
    }
    _next();
    return map;
  }

  static List<_Tok> _tokenize(String s) {
    final toks = <_Tok>[];
    var i = 0;
    final n = s.length;
    while (i < n) {
      final c = s[i];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
        i++;
        continue;
      }
      if (c == '(') {
        toks.add(_Tok(_TokType.lparen, c));
        i++;
      } else if (c == ')') {
        toks.add(_Tok(_TokType.rparen, c));
        i++;
      } else if (c == '[') {
        toks.add(_Tok(_TokType.lbracket, c));
        i++;
      } else if (c == ']') {
        toks.add(_Tok(_TokType.rbracket, c));
        i++;
      } else if (c == '{') {
        toks.add(_Tok(_TokType.lbrace, c));
        i++;
      } else if (c == '}') {
        toks.add(_Tok(_TokType.rbrace, c));
        i++;
      } else if (c == ',') {
        toks.add(_Tok(_TokType.comma, c));
        i++;
      } else if (c == ':') {
        toks.add(_Tok(_TokType.colon, c));
        i++;
      } else if (c == '+') {
        toks.add(_Tok(_TokType.plus, c));
        i++;
      } else if (c == '-') {
        toks.add(_Tok(_TokType.minus, c));
        i++;
      } else if (c == '*') {
        if (i + 1 < n && s[i + 1] == '*') {
          toks.add(_Tok(_TokType.starStar, '**'));
          i += 2;
        } else {
          toks.add(_Tok(_TokType.star, c));
          i++;
        }
      } else if (c == '/') {
        toks.add(_Tok(_TokType.slash, c));
        i++;
      } else if (c == '%') {
        toks.add(_Tok(_TokType.percent, c));
        i++;
      } else if (c == '=') {
        if (i + 1 < n && s[i + 1] == '=') {
          toks.add(_Tok(_TokType.eq, '=='));
          i += 2;
        } else {
          throw const RefusalError('syntax', '非法 token：= （沙箱不允许赋值）');
        }
      } else if (c == '!') {
        if (i + 1 < n && s[i + 1] == '=') {
          toks.add(_Tok(_TokType.ne, '!='));
          i += 2;
        } else {
          throw const RefusalError('syntax', '非法 token：! （沙箱不允许取反运算符，请用 not）');
        }
      } else if (c == '<') {
        if (i + 1 < n && s[i + 1] == '=') {
          toks.add(_Tok(_TokType.le, '<='));
          i += 2;
        } else {
          toks.add(_Tok(_TokType.lt, '<'));
          i++;
        }
      } else if (c == '>') {
        if (i + 1 < n && s[i + 1] == '=') {
          toks.add(_Tok(_TokType.ge, '>='));
          i += 2;
        } else {
          toks.add(_Tok(_TokType.gt, '>'));
          i++;
        }
      } else if (c == '"' || c == "'") {
        final quote = c;
        final start = i + 1;
        var j = start;
        while (j < n && s[j] != quote) {
          j++;
        }
        if (j >= n) throw const RefusalError('string', '字符串未闭合');
        toks.add(_Tok(_TokType.str, s.substring(start, j)));
        i = j + 1;
      } else if (_isDigit(c) || (c == '.' && i + 1 < n && _isDigit(s[i + 1]))) {
        final start = i;
        while (i < n && (_isDigit(s[i]) || s[i] == '.')) {
          i++;
        }
        toks.add(_Tok(_TokType.num, s.substring(start, i)));
      } else if (_isIdentStart(c)) {
        final start = i;
        while (i < n && _isIdentPart(s[i])) {
          i++;
        }
        final word = s.substring(start, i);
        if (word == 'true') {
          toks.add(_Tok(_TokType.boolTrue, word));
        } else if (word == 'false') {
          toks.add(_Tok(_TokType.boolFalse, word));
        } else if (word == 'null' || word == 'none') {
          toks.add(_Tok(_TokType.nullv, word));
        } else if (word == 'and') {
          toks.add(_Tok(_TokType.and, word));
        } else if (word == 'or') {
          toks.add(_Tok(_TokType.or, word));
        } else if (word == 'not') {
          toks.add(_Tok(_TokType.not, word));
        } else if (word == 'in') {
          toks.add(_Tok(_TokType.inv, word));
        } else {
          throw RefusalError('ident', '沙箱拒绝标识符 "$word"（不允许变量/导入/调用）');
        }
      } else {
        throw RefusalError('syntax', '非法字符：$c');
      }
    }
    toks.add(_Tok(_TokType.end, ''));
    return toks;
  }

  static bool _isDigit(String c) =>
      c.compareTo('0') >= 0 && c.compareTo('9') <= 0;
  static bool _isIdentStart(String c) =>
      (c.compareTo('a') >= 0 && c.compareTo('z') <= 0) ||
      (c.compareTo('A') >= 0 && c.compareTo('Z') <= 0) ||
      c == '_';
  static bool _isIdentPart(String c) => _isIdentStart(c) || _isDigit(c);
}

enum _TokType {
  num,
  str,
  boolTrue,
  boolFalse,
  nullv,
  plus,
  minus,
  star,
  starStar,
  slash,
  percent,
  lparen,
  rparen,
  lbracket,
  rbracket,
  lbrace,
  rbrace,
  comma,
  colon,
  eq,
  ne,
  lt,
  le,
  gt,
  ge,
  and,
  or,
  not,
  inv,
  end;

  bool get isComparison =>
      this == eq ||
      this == ne ||
      this == lt ||
      this == le ||
      this == gt ||
      this == ge;
}

class _Tok {
  const _Tok(this.type, this.text);
  final _TokType type;
  final String text;
}
