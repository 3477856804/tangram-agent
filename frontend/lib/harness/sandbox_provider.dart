/// 沙箱抽象（SandboxProvider）—— 把「内置沙箱」收到统一 provider 接口。
///
/// 设计来源：Rakazo 的沙箱抽象机制（clean-room：只参考设计思路，
/// 本文件为自行实现，未复制任何第三方源码）。
///
/// 一个 provider 覆盖四组能力：生命周期（start/stop/status）、执行
/// （exec，带超时与输出上限）、文件（read/write/list）、屏幕/会话状态
/// 查询（sessionState）。具体后端（proot 用户态 / 本机宿主 shell /
/// 以后接的远端 SSH）只实现这个接口，上层调用方不再关心是哪套沙箱。
///
/// 本文件刻意只依赖 dart:async / dart:convert / dart:io，不引
/// `proot_sandbox.dart`（后者经 `store.dart` → `path_provider` →
/// Flutter `dart:ui`，纯 Dart VM 里加载不起来）。proot 适配器在
/// `sandbox_proot_provider.dart`；本文件只含接口、注册表与本机后端，
/// 因此 Dart VM 断言脚本可以直接 import 本文件验证核心语义。
///
/// 接管门禁：每个 provider 可挂一个 [SandboxTakeover]；接管生效期间
/// [exec] 直接拒绝并返回 `takeover-active` 状态，不执行命令。
/// 文件读写不受接管影响（人接管时仍需看/改文件）；自动 exec 才被拦。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'sandbox_takeover.dart';

/// 沙箱后端种类。
enum SandboxProviderKind {
  /// Android 本地 Linux 用户态（proot + Ubuntu/Alpine rootfs）。
  proot,

  /// 本机宿主 shell（桌面 bash / 安卓 toybox 回落），无用户态隔离。
  local,
}

/// 一次沙箱执行的结果。`status` 取值：
/// `ok` / `error` / `timeout` / `takeover-active` / `not-installed` / `denied`
///（`denied` = 安全策略 deny 预检拒绝，未执行命令）/
/// `unavailable`（round20：后端在当前环境下无法执行，不是命令失败——无可用
/// shell、工作区不可用、cwd 解析失败或目录不存在、启动失败；调用方应回退
/// 内置解释器，与 `_realShellExec` 返回 null 同款）。
class SandboxExecResult {
  const SandboxExecResult({
    required this.ok,
    required this.kind,
    this.stdout = '',
    this.stderr = '',
    this.exitCode = -1,
    this.timedOut = false,
    this.truncated = false,
    this.status = 'ok',
    this.error = '',
    this.cwd = '.',
  });

  /// 接管期间拒绝自动执行的结果（不执行命令）。
  factory SandboxExecResult.takeoverRefused({
    required SandboxProviderKind kind,
    required String detail,
  }) =>
      SandboxExecResult(
        ok: false,
        kind: kind,
        status: 'takeover-active',
        error: '沙箱正被人工接管，自动执行已暂停：$detail',
      );

  /// 后端未安装/未就绪的结果（不执行命令）。
  factory SandboxExecResult.notInstalled({
    required SandboxProviderKind kind,
    required String detail,
  }) =>
      SandboxExecResult(
        ok: false,
        kind: kind,
        status: 'not-installed',
        error: detail,
      );

  /// 安全策略 deny 预检拒绝的结果（不执行命令；`rule` 为空表示
  /// 预检本身失败而 fail-closed，同样未执行）。
  factory SandboxExecResult.denied({
    required SandboxProviderKind kind,
    required String rule,
    String cwd = '.',
  }) =>
      SandboxExecResult(
        ok: false,
        kind: kind,
        status: 'denied',
        error: rule.isEmpty
            ? '安全策略检查失败，拒绝执行'
            : '命令被安全策略拒绝（规则 $rule）',
        cwd: cwd,
      );

  /// 策略 ask 预检拒绝的结果（round18）：ask 命中且未获批（或未接审批
  /// 入口），未执行命令。status 仍为 `'denied'`（调用方按拒绝处理不
  /// 变），error 文案区分于 deny：说明是需人工确认而非规则直接拒绝；
  /// `rule` 为空表示 ask 预检本身失败而 fail-closed。
  factory SandboxExecResult.askDenied({
    required SandboxProviderKind kind,
    required String rule,
    required bool hasApproval,
    String cwd = '.',
  }) =>
      SandboxExecResult(
        ok: false,
        kind: kind,
        status: 'denied',
        error: rule.isEmpty
            ? '安全策略检查失败，拒绝执行'
            : (hasApproval
                ? '命令需人工确认后才能执行（规则 $rule，已建审批单，批准后重试）'
                : '命令需人工确认：未接审批入口，拒绝执行（规则 $rule）'),
        cwd: cwd,
      );

  final bool ok;
  final SandboxProviderKind kind;
  final String stdout;
  final String stderr;
  final int exitCode;
  final bool timedOut;

  /// 输出是否因超过上限被截断。
  final bool truncated;
  final String status;
  final String error;
  final String cwd;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        'kind': kind.name,
        'status': status,
        'stdout': stdout,
        'stderr': stderr,
        'exit_code': exitCode,
        'timed_out': timedOut,
        'truncated': truncated,
        if (error.isNotEmpty) 'error': error,
        'cwd': cwd,
      };
}

/// deny 预检回调（round14 第一阶段）：只查 deny，返回命中规则的 id，
/// 未命中返回 null。不建审批单、不消费一次性凭据；回调本身抛错时调用方
/// 按 fail-closed 处理（拒绝执行），绝不静默放行。
typedef SandboxProviderDenyCheck = Future<String?> Function(
  String command,
  String cwd,
);

/// ask 预检回调（round18）：只查 ask，返回命中 ask 的规则 id，未命中
/// 返回 null。语义与 cube 侧 `SandboxAskCheck` 同款（见
/// `sandboxed_shell.dart`）；回调本身抛错时调用方按 fail-closed 处理。
typedef SandboxProviderAskCheck = Future<String?> Function(
  String command,
  String cwd,
);

/// ask 审批入口（round18）：ask 命中时调用，返回 true＝已获批继续执行，
/// false＝已建审批单待人工确认。语义与 cube 侧 `SandboxAskApproval` 同款。
typedef SandboxProviderAskApproval = Future<bool> Function(
  String command,
  String cwd,
);

/// 写 deny 预检回调（round18）：只查 deny，按 guest 路径求值，返回命中
/// 规则的 id，未命中返回 null。生产接线：
/// `policy.evaluate(tool: 'workspace.write', path: guestPath)`。
/// 回调本身抛错时调用方按 fail-closed 处理（拒绝写入）。
typedef SandboxProviderWriteDenyCheck = Future<String?> Function(
  String guestPath,
);

/// 写 ask 预检回调（round18）：只查 ask，按 guest 路径求值，返回命中
/// ask 的规则 id，未命中返回 null。回调本身抛错时调用方按 fail-closed 处理。
typedef SandboxProviderWriteAskCheck = Future<String?> Function(
  String guestPath,
);

/// 写 ask 审批入口（round18）：ask 命中时调用，返回 true＝已获批继续写，
/// false＝已建审批单待人工确认。
typedef SandboxProviderWriteAskApproval = Future<bool> Function(
  String guestPath,
);

/// 执行审计回调：只收元数据事件，绝不收命令原文与输出。
/// 回调抛错时调用方一律吞掉，绝不阻断执行。
typedef SandboxProviderAuditCallback = void Function(
  SandboxAuditEvent event,
);

/// 沙箱执行审计事件（round14 第一阶段）：只记元数据，绝不记命令原文与输出。
///
/// 字段约定照抄 Python 侧 `im/serve.py` 的审计 detail 写法
/// （`tool=… first=… chars=…`），再补执行结果所需的字段：
///  * `tool` 工具名（`shell` / `cube`）；
///  * `first` 命令/表达式首词（≤40 字符；命令为空或只有环境变量导出时
///    回落为工具名本身）；
///  * `chars` 原始命令长度（`shellEnvPrefix` 拼进的 `export …` 前缀先剥离，
///    只计剥离后的长度，避免用长度泄露密钥）；
///  * `cwd` 相对路径（已是相对路径时原样记录）；
///  * `exit` 退出码（`-1` = 未执行：deny 拒绝 / 预检失败 / 执行体未启动）；
///  * `ms` 执行耗时毫秒；`provider` 执行后端（`local` / `proot` …）；
///  * `rule` 命中的 deny 规则 id（未命中为空）。
///
/// `decision`（`allowed` / `denied` / `failed`）不进 [detail]——它走
/// 审计写入的 decision 参数，与 Python 侧的 decision 字段同义。
/// 本类是 `SandboxAuditEvent` 的唯一真源：`SandboxedShell` 侧的重复实现
/// 已在 round15 删除，改为 export 本类（见
/// `agent/sandbox/sandboxed_shell.dart`）；`detail` 格式即 canonical 格式
/// （见 check_sandbox_audit_round14.dart §2/§4 与
/// check_audit_rotation_round15.dart）。
class SandboxAuditEvent {
  const SandboxAuditEvent({
    required this.tool,
    required this.first,
    required this.chars,
    required this.cwd,
    required this.exit,
    required this.ms,
    required this.provider,
    required this.rule,
    required this.decision,
  });

  final String tool;
  final String first;
  final int chars;
  final String cwd;
  final int exit;
  final int ms;
  final String provider;
  final String rule;
  final String decision;

  /// 审计 detail 字符串：`k=v` 空格分隔，与 Python 侧同形。
  String get detail =>
      'tool=$tool first=$first chars=$chars cwd=$cwd '
      'exit=$exit ms=$ms provider=$provider rule=$rule';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'tool': tool,
        'first': first,
        'chars': chars,
        'cwd': cwd,
        'exit': exit,
        'ms': ms,
        'provider': provider,
        'rule': rule,
        'decision': decision,
        'detail': detail,
      };

  /// 从原始命令构造事件：先剥离 `shellEnvPrefix` 拼进的
  /// `export K='v'; ` 前缀，再取首词与长度。
  factory SandboxAuditEvent.fromCommand({
    required String tool,
    required String command,
    String cwd = '.',
    required int exit,
    required int ms,
    required String provider,
    String rule = '',
    required String decision,
    String? root,
  }) {
    final String stripped = stripEnvPrefix(command);
    final String first = firstWord(command);
    return SandboxAuditEvent(
      tool: tool,
      first: first.isEmpty ? tool : first,
      chars: stripped.length,
      cwd: root == null ? cwd : relativeCwd(cwd, root),
      exit: exit,
      ms: ms,
      provider: provider,
      rule: rule,
      decision: decision,
    );
  }

  /// 从 cube 表达式构造事件：cube 执行无 cwd（记 '.'），首词取表达式
  /// 首个空白分隔 token（≤40 字符），空表达式回落为工具名。
  /// （round15：原 `sandboxed_shell.dart` 的同形实现已并入本类，此处为
  /// 唯一真源；shell 侧改为 export 本类。语义与原实现逐字一致。）
  factory SandboxAuditEvent.fromExpression({
    required String expression,
    required int exit,
    required int ms,
    required String decision,
    String rule = '',
  }) {
    final String text = expression.trim();
    String first = 'cube';
    if (text.isNotEmpty) {
      final String token = text.split(RegExp(r'\s+')).first;
      first = token.length > 40 ? token.substring(0, 40) : token;
    }
    return SandboxAuditEvent(
      tool: 'cube',
      first: first,
      chars: text.length,
      cwd: '.',
      exit: exit,
      ms: ms,
      provider: 'isolate-cube',
      rule: rule,
      decision: decision,
    );
  }

  /// 从写文件动作构造事件（round18）：tool 为 `'workspace.write'`，
  /// first 取 guest 路径的文件名（≤40 字符；路径为空或只含分隔符时回落为
  /// 工具名），chars 取待写内容长度，cwd 取 guest 路径的父目录（无父目录
  /// 时 `'.'`；`..` 穿越段只作元数据噪音略去，不参与 first/cwd 计算），
  /// exit 0=已写、-1=未写（拒绝 / 路径越界 / 写失败）。decision 与 exec
  /// 事件同值域（allowed/denied/failed），detail 格式与 fromCommand
  /// 完全同形（`k=v` 空格分隔），便于同一审计链复核。内容本身绝不进事件。
  factory SandboxAuditEvent.fromWrite({
    required String guestPath,
    required int chars,
    required int exit,
    required int ms,
    required String provider,
    String rule = '',
    required String decision,
  }) {
    final String g = guestPath.trim();
    final List<String> segs = g
        .split('/')
        .where((String s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    String first = segs.isEmpty ? 'workspace.write' : segs.last;
    if (first.length > 40) first = first.substring(0, 40);
    String cwd = segs.length > 1
        ? segs.sublist(0, segs.length - 1).join('/')
        : '.';
    if (g.startsWith('/') && cwd != '.') cwd = '/$cwd';
    return SandboxAuditEvent(
      tool: 'workspace.write',
      first: first,
      chars: chars,
      cwd: cwd,
      exit: exit,
      ms: ms,
      provider: provider,
      rule: rule,
      decision: decision,
    );
  }

  /// 命令首词（≤40 字符）：先剥离环境变量导出前缀再取首个空白分隔 token；
  /// 命令为空或只有导出语句时返回 ''（由 [fromCommand] 回落为工具名）。
  static String firstWord(String command) {
    final String stripped = stripEnvPrefix(command);
    if (stripped.isEmpty) return '';
    final String first = stripped.split(RegExp(r'\s+')).first;
    return first.length > 40 ? first.substring(0, 40) : first;
  }

  /// 剥离命令开头的 `export K='v'; ` 前缀（`shellEnvPrefix` 的拼法，
  /// 值内单引号以 `'\''` 转义）。逐条剥离开头的完整导出语句（以 `;` 结束）；
  /// 剥离后为空（只有前缀、无真实命令，或命令本身只有导出语句）时返回 ''，
  /// 调用方以工具名回落 first、chars 记 0，避免用长度泄露前缀里密钥的
  /// 长度。命令本身是单个无分号导出（`export FOO=bar`）时因语句不完整
  /// 而不剥离，原样保留。
  static String stripEnvPrefix(String command) {
    String s = command;
    while (true) {
      final RegExpMatch? m =
          RegExp(r"^export\s+[A-Za-z_][A-Za-z0-9_]*=").firstMatch(s);
      if (m == null) break;
      int i = m.end;
      if (i < s.length && s[i] == "'") {
        // 单引号值：'\'' 是转义后的单引号，跳过；裸 ' 闭合。
        i++;
        bool closed = false;
        while (i < s.length) {
          if (s.startsWith(r"'\''", i)) {
            i += 4;
            continue;
          }
          if (s[i] == "'") {
            closed = true;
            break;
          }
          i++;
        }
        if (!closed) break;
        i++; // 越过闭合引号。
      } else {
        // 无引号值：扫到分号。
        while (i < s.length && s[i] != ';') {
          i++;
        }
        if (i >= s.length) break; // 无分号：不是完整导出语句，不剥离。
      }
      // 分号前可有空白；分号后只允许空白，否则不是一条完整导出语句。
      while (i < s.length && s[i] == ' ') {
        i++;
      }
      if (i >= s.length || s[i] != ';') break;
      i++; // 越过分号。
      s = s.substring(i).trimLeft();
    }
    return s;
  }

  /// 绝对路径 cwd 相对化到沙箱根（已是相对路径时原样返回）。
  static String relativeCwd(String cwd, String root) {
    final String c = cwd.trim();
    if (c.isEmpty) return '.';
    final String r = root.replaceAll(RegExp(r'/+$'), '');
    if (r.isEmpty) return c;
    if (c == r) return '.';
    if (c.startsWith('$r/')) return c.substring(r.length + 1);
    return c;
  }
}

/// listDir 返回的一条文件记录。
class SandboxFileEntry {
  const SandboxFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.size = 0,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final int size;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'path': path,
        'is_directory': isDirectory,
        'size': size,
      };
}

/// 沙箱后端统一接口。
abstract class SandboxProvider {
  SandboxProviderKind get kind;

  /// 展示名（如 '内置沙箱（proot + Ubuntu 24.04 base）'）。
  String get name;

  /// 人工接管管理器（可为空 = 不设接管门禁；注册表会统一注入）。
  SandboxTakeover? takeover;

  /// deny 预检回调（可选，由注册表注入或调用方直接设置；只查 deny，
  /// 返回命中规则的 id，未命中返回 null）。
  SandboxProviderDenyCheck? denyCheck;

  /// ask 预检回调（round18，可选，由注册表注入或调用方直接设置；只查
  /// ask，返回命中 ask 的规则 id，未命中返回 null）。
  SandboxProviderAskCheck? askCheck;

  /// ask 审批入口（round18，可选；ask 命中时调用，返回 true＝已获批）。
  SandboxProviderAskApproval? onAskApproval;

  /// 写 deny 预检回调（round18，可选；只查 deny，按 guest 路径求值）。
  SandboxProviderWriteDenyCheck? writeDenyCheck;

  /// 写 ask 预检回调（round18，可选；只查 ask，按 guest 路径求值）。
  SandboxProviderWriteAskCheck? writeAskCheck;

  /// 写 ask 审批入口（round18，可选；ask 命中时调用，返回 true＝已获批）。
  SandboxProviderWriteAskApproval? onWriteAskApproval;

  /// 执行审计回调（可选，只收 [SandboxAuditEvent] 元数据事件）。
  SandboxProviderAuditCallback? onAudit;

  /// deny 预检（round14）：命中时返回拒绝结果且不执行命令，同时记一条
  /// decision=`denied`、rule=规则 id 的审计；未命中返回 null（放行）。
  /// 预检回调本身抛错时按 fail-closed 处理：返回 rule 为空的拒绝结果并
  /// 记一条审计，绝不静默放行。未接线（[denyCheck] 为空）时直接放行。
  Future<SandboxExecResult?> checkDeny(
    String command, {
    required String cwd,
    required int ms,
  }) async {
    final SandboxProviderDenyCheck? check = denyCheck;
    if (check == null) return null;
    String? rule;
    try {
      rule = await check(command, cwd);
    } on Object {
      fireAudit(SandboxAuditEvent.fromCommand(
        tool: 'shell',
        command: command,
        cwd: cwd,
        exit: -1,
        ms: ms,
        provider: kind.name,
        decision: 'denied',
      ));
      return SandboxExecResult.denied(kind: kind, rule: '', cwd: cwd);
    }
    if (rule == null || rule.isEmpty) return null;
    fireAudit(SandboxAuditEvent.fromCommand(
      tool: 'shell',
      command: command,
      cwd: cwd,
      exit: -1,
      ms: ms,
      provider: kind.name,
      rule: rule,
      decision: 'denied',
    ));
    return SandboxExecResult.denied(kind: kind, rule: rule, cwd: cwd);
  }

  /// ask 预检（round18）：只查 ask，不碰 deny/allow；未接线（[askCheck]
  /// 为空）时直接放行，行为与之前完全一致。调用位置与 cube 同款：在
  /// [checkDeny] 之后、执行体启动之前。
  /// 命中 ask 时调 [onAskApproval]：入口为空或返回 false → 返回拒绝结果
  /// 并记一条 decision=`denied`、rule=ask 规则 id 的审计（无审批入口与
  /// 已建单两种文案区分，见 [SandboxExecResult.askDenied]）；返回 true
  /// → 放行，尾部执行审计仍按成功/失败记 allowed/failed。
  /// 预检回调本身抛错时按 fail-closed 处理：返回拒绝结果并记一条审计，
  /// 绝不静默放行。
  Future<SandboxExecResult?> checkAsk(
    String command, {
    required String cwd,
    required int ms,
  }) async {
    final SandboxProviderAskCheck? ask = askCheck;
    if (ask == null) return null;
    String? rule;
    try {
      rule = await ask(command, cwd);
    } on Object {
      fireAudit(SandboxAuditEvent.fromCommand(
        tool: 'shell',
        command: command,
        cwd: cwd,
        exit: -1,
        ms: ms,
        provider: kind.name,
        decision: 'denied',
      ));
      return SandboxExecResult.askDenied(
        kind: kind,
        rule: '',
        hasApproval: false,
        cwd: cwd,
      );
    }
    if (rule == null || rule.isEmpty) return null;
    bool approved = false;
    final SandboxProviderAskApproval? approval = onAskApproval;
    if (approval != null) {
      try {
        approved = await approval(command, cwd);
      } on Object {
        approved = false;
      }
    }
    if (!approved) {
      fireAudit(SandboxAuditEvent.fromCommand(
        tool: 'shell',
        command: command,
        cwd: cwd,
        exit: -1,
        ms: ms,
        provider: kind.name,
        rule: rule,
        decision: 'denied',
      ));
      return SandboxExecResult.askDenied(
        kind: kind,
        rule: rule,
        hasApproval: approval != null,
        cwd: cwd,
      );
    }
    return null;
  }

  /// 写策略预检（round18）：deny → ask，先后求值；未接线时直接放行。
  /// 命中 deny：记一条 decision=`denied` 的写审计并返回拒绝 map；
  /// 命中 ask：调 [onWriteAskApproval]，入口为空或返回 false → 记一条
  /// `denied` 写审计并返回拒绝 map；返回 true → 放行，尾部写审计仍按
  /// 成功/失败记 allowed/failed。任一预检回调抛错时 fail-closed：
  /// 记 `denied` 写审计并拒绝。拒绝 map 与写失败同形
  /// `{ok: false, error: ...}`，调用方无需区分。预检在路径解析之前：
  /// 被拒的写入不触碰任何磁盘状态。
  /// （接管门禁不拦写：文件读写不受接管影响，见文件头。）
  Future<Map<String, dynamic>?> checkWritePolicy(
    String guestPath, {
    required int contentChars,
    required int ms,
  }) async {
    SandboxAuditEvent deniedEvent(String rule) =>
        SandboxAuditEvent.fromWrite(
          guestPath: guestPath,
          chars: contentChars,
          exit: -1,
          ms: ms,
          provider: kind.name,
          rule: rule,
          decision: 'denied',
        );
    final SandboxProviderWriteDenyCheck? deny = writeDenyCheck;
    if (deny != null) {
      String? rule;
      try {
        rule = await deny(guestPath);
      } on Object {
        fireAudit(deniedEvent(''));
        return <String, dynamic>{
          'ok': false,
          'error': '安全策略检查失败，拒绝写入',
        };
      }
      if (rule != null && rule.isNotEmpty) {
        fireAudit(deniedEvent(rule));
        return <String, dynamic>{
          'ok': false,
          'error': '写入被安全策略拒绝（规则 $rule）：$guestPath',
        };
      }
    }
    final SandboxProviderWriteAskCheck? ask = writeAskCheck;
    if (ask != null) {
      String? rule;
      try {
        rule = await ask(guestPath);
      } on Object {
        fireAudit(deniedEvent(''));
        return <String, dynamic>{
          'ok': false,
          'error': '安全策略检查失败，拒绝写入',
        };
      }
      if (rule != null && rule.isNotEmpty) {
        bool approved = false;
        final SandboxProviderWriteAskApproval? approval = onWriteAskApproval;
        if (approval != null) {
          try {
            approved = await approval(guestPath);
          } on Object {
            approved = false;
          }
        }
        if (!approved) {
          fireAudit(deniedEvent(rule));
          return <String, dynamic>{
            'ok': false,
            'error': approval == null
                ? '写入需人工确认：未接审批入口，拒绝执行（规则 $rule）：$guestPath'
                : '写入需人工确认后才能执行（规则 $rule，已建审批单，批准后重试）：$guestPath',
          };
        }
      }
    }
    return null;
  }

  /// 审计发送：回调为空或抛错时静默跳过，绝不阻断执行。
  /// 各后端在 `exec` 的 choke 点调用（deny 由 [checkDeny] 代发，
  /// 成功/失败由执行收尾处发），保证每条执行最多记一条审计。
  void fireAudit(SandboxAuditEvent event) {
    final SandboxProviderAuditCallback? cb = onAudit;
    if (cb == null) return;
    try {
      cb(event);
    } on Object {
      // 审计失败绝不阻断执行。
    }
  }

  /// 生命周期：确保后端就绪。proot 未安装时返回 ok:false（不自动下载，
  /// 安装由 UI 侧 `proot.install()` 触发）；本机后端恒为就绪。
  Future<Map<String, dynamic>> start();

  /// 生命周期：停止后端。无常驻进程的后端返回 ok:true + 说明即可。
  Future<Map<String, dynamic>> stop();

  /// 状态快照（给 UI / 状态查询用）。
  Future<Map<String, dynamic>> status();

  /// 执行命令。超时强杀、输出超上限截断（`truncated=true`）；接管期间
  /// 拒绝并返回 `takeover-active`，不执行。
  Future<SandboxExecResult> exec(
    String command, {
    String cwd = '.',
    Duration timeout = const Duration(seconds: 60),
    int maxOutputChars = 65536,
  });

  /// 读沙箱内文件。成功返回 {ok:true, content, size}；
  /// 不存在/越界返回 {ok:false, error}。
  Future<Map<String, dynamic>> readFile(
    String guestPath, {
    int maxBytes = 1024 * 1024,
  });

  /// 写沙箱内文件（父目录不存在时自动创建）。返回 {ok, path, size} 或
  /// {ok:false, error}。
  Future<Map<String, dynamic>> writeFile(String guestPath, String content);

  /// 列沙箱内目录。返回 {ok:true, entries:[...]} 或 {ok:false, error}。
  Future<Map<String, dynamic>> listDir(String guestPath);

  /// 屏幕/会话状态查询。proot 用户态无独立图形屏幕，返回终端执行状态
  /// 与安装状态；以后接 Team Computer 式远端桌面时由该后端返回真实
  /// display / 会话信息（接口已预留，不用再改调用方）。
  Future<Map<String, dynamic>> sessionState();

  /// 快速自检（注册表切换前调用）：只做轻量存在性检查，不启动、不下载。
  Future<Map<String, dynamic>> selfCheck();

  /// 接管门禁：接管生效时返回拒绝结果，否则返回 null（放行）。
  SandboxExecResult? takeoverRefusal() {
    final SandboxTakeover? t = takeover;
    if (t == null) return null;
    final SandboxTakeoverLease? lease = t.activeLease;
    if (lease == null) return null;
    return SandboxExecResult.takeoverRefused(
      kind: kind,
      detail: '持有人 ${lease.holder}，原因 ${lease.reason}，'
          '租约 ${lease.id}，剩余 ${lease.remainingSecondsAt(DateTime.now())}s',
    );
  }

  /// 输出上限：超长输出截断并加尾注，调用方凭 `truncated` 判断。
  /// 纯函数，供适配器与检查脚本共用。
  static String capOutput(String text, int maxChars) {
    if (maxChars <= 0) return '';
    if (text.length <= maxChars) return text;
    return '${text.substring(0, maxChars)}\n…[输出已截断，共 ${text.length} 字符，上限 $maxChars]';
  }

  /// 沙箱内 guest 路径 → 宿主真实路径（纯函数，供适配器与检查脚本共用）。
  ///
  /// * `/workspace/...` → 工作区目录（App 沙箱 / agent_ws）；
  /// * 其他绝对路径 `/a/b` → rootfs 下的 `/a/b`；
  /// * 相对路径 `a/b` → rootfs 下的 `/root/a/b`。
  /// 含 `..` 穿越的路径返回 null（调用方按越界拒绝）。
  static String? resolveGuestPath({
    required String rootfsPath,
    required String workspacePath,
    required String guestPath,
  }) {
    final String g = guestPath.trim();
    if (g.isEmpty) return null;
    final List<String> segs = <String>[];
    for (final String s in g.split('/')) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..') return null;
      segs.add(s);
    }
    if (segs.isEmpty) return null;
    final String root = rootfsPath.replaceAll(RegExp(r'/+$'), '');
    final String ws = workspacePath.replaceAll(RegExp(r'/+$'), '');
    if (segs.first == 'workspace') {
      if (segs.length == 1) return ws;
      return '$ws/${segs.sublist(1).join('/')}';
    }
    if (g.startsWith('/')) {
      return '$root/${segs.join('/')}';
    }
    return '$root/root/${segs.join('/')}';
  }

  /// 工作区内宿主路径解析（本机后端用）：相对路径落在工作区内，
  /// 绝对路径必须已在工作区内，`..` 穿越返回 null。
  static String? resolveWorkspacePath({
    required String workspacePath,
    required String path,
  }) {
    final String p = path.trim();
    if (p.isEmpty) return null;
    final String ws = workspacePath.replaceAll(RegExp(r'/+$'), '');
    String joined;
    if (p.startsWith('/')) {
      joined = p;
    } else {
      joined = '$ws/$p';
    }
    final List<String> segs = <String>[];
    for (final String s in joined.split('/')) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..') {
        if (segs.isEmpty) return null;
        segs.removeLast();
        continue;
      }
      segs.add(s);
    }
    final String resolved = '/${segs.join('/')}';
    if (resolved != ws && !resolved.startsWith('$ws/')) return null;
    return resolved;
  }

  /// 宿主 shell 选择（round20，G1/G4/D2）：与 `EmbeddedBackend._pickShell`
  /// 同款逻辑抽出，Local 与 backend 共用，防两处实现再漂移。
  /// Windows → 固定 cmd.exe（不探测）；Android → /system/bin/sh；
  /// POSIX → /bin/bash 优先、/bin/sh 回落；皆无 → null（调用方报
  /// `'unavailable'`，由上层回退内置解释器）。
  static String? pickHostShell({
    required bool isWindows,
    required bool isAndroid,
    required bool bashExists,
    required bool shExists,
    required bool systemShExists,
  }) {
    if (isWindows) return r'C:\Windows\System32\cmd.exe';
    if (isAndroid) return systemShExists ? '/system/bin/sh' : null;
    if (bashExists) return '/bin/bash';
    if (shExists) return '/bin/sh';
    return null;
  }

  /// 宿主 shell 实时探测（round20）：`File.existsSync` 探测后调
  /// [pickHostShell]。每次 exec 都探测，不缓存（与 `_realShellExec`
  /// 每次都 `File().existsSync()` 同款；shell 可能在运行中被安装/删除）。
  static String? hostShell() {
    if (Platform.isWindows) {
      return pickHostShell(
        isWindows: true,
        isAndroid: false,
        bashExists: false,
        shExists: false,
        systemShExists: false,
      );
    }
    if (Platform.isAndroid) {
      return pickHostShell(
        isWindows: false,
        isAndroid: true,
        bashExists: false,
        shExists: false,
        systemShExists: File('/system/bin/sh').existsSync(),
      );
    }
    return pickHostShell(
      isWindows: false,
      isAndroid: false,
      bashExists: File('/bin/bash').existsSync(),
      shExists: File('/bin/sh').existsSync(),
      systemShExists: false,
    );
  }

  /// shell 单引号引用（round20，D3）：与 `EmbeddedBackend._shellQuote`
  /// 逐字一致，Local 的 marker 脚本与 backend 共用。
  static String shellQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

  /// cwd 追踪 marker 生成（round20，G2）：与 `_realShellExec` 同款微秒
  /// 时间戳，调用间唯一；命令输出命中 marker 的概率可忽略（与 proot 同款假设）。
  static String newCwdMarker() =>
      '__TGA_END_${DateTime.now().microsecondsSinceEpoch}__';

  /// POSIX cwd 追踪脚本（round20，G2）：与 `_realShellExec` 同形。
  static String buildCwdTrackingScript({
    required String command,
    required String dir,
    required String marker,
  }) =>
      'cd ${shellQuote(dir)} 2>/dev/null; $command; __rc=\$?; '
      'printf "\\n$marker%s$marker\$__rc\\n" "\$(pwd -P 2>/dev/null)"; '
      'exit \$__rc';

  /// POSIX cwd 追踪解析（round20，G2）：与 `_realShellExec` 同形。
  /// marker 缺失 → 原样返回（`out` = `stdoutAll`，`newCwd` 为 `''`，
  /// 调用方保留原值；`exitCode` 回落 `fallbackExitCode`）。
  /// `newCwd` 的相对化由调用方做（需 workspace root）。
  static ({String out, String newCwd, int exitCode}) parseCwdTracking(
    String stdoutAll,
    String marker, {
    required int fallbackExitCode,
  }) {
    final int first = stdoutAll.indexOf(marker);
    final int last = stdoutAll.lastIndexOf(marker);
    if (first < 0 || last <= first) {
      return (out: stdoutAll, newCwd: '', exitCode: fallbackExitCode);
    }
    // round23：marker 脚本的 printf 在 marker 前固定输出一个 `\n` 分隔符，
    // 它会混进 out 的尾部（此前每条命令输出都多一个尾换行，见 round20 脚本
    // §2 注释）。去掉恰好一个尾换行，out 才等于命令的真实输出；命令本身
    // 无尾换行时同样成立（`printf hi` → `hi`）。marker 碰撞时 out 末尾
    // 未必是 `\n`，endsWith 守卫使改动无额外伤害。
    String out = stdoutAll.substring(0, first);
    if (out.endsWith('\n')) out = out.substring(0, out.length - 1);
    final String tail = stdoutAll.substring(last + marker.length).trim();
    final String mid = stdoutAll.substring(first + marker.length, last);
    return (
      out: out,
      newCwd: mid.trim(),
      exitCode: int.tryParse(tail) ?? fallbackExitCode,
    );
  }

  /// Windows cwd 追踪脚本（round20，§2.5 候选 A）：`call` 的参数在 call
  /// 执行时重解析，取命令执行后的当前目录与退出码。本轮只落实现，阶段 1
  /// 不切换 Windows（须在真实 Windows 宿主或 CI `windows-latest` 上实测
  /// 三条——`cd 子目录` 后 `%CD%` 为新目录、`exit 3` 后 `%ERRORLEVEL%` 为 3、
  /// 命令输出含 `%` 不被破坏——后才切阶段 2）。候选 B（`/V:ON` 延迟展开）
  /// 会改写 raw 里的 `!` 字符，不采用。
  static String buildWindowsTrackingScript({
    required String command,
    required String dir,
    required String marker,
  }) =>
      'cd /d "$dir" && $command & call echo $marker%CD%$marker%ERRORLEVEL%';

  /// Local 后端 guest 路径统一解析（round20，D1/§2.8）。
  ///
  /// 规范形 `'/workspace/<rel>'`（与 proot `resolveGuestPath` 的文档一致）：
  /// `'/workspace/...'` 去前缀 → 工作区内；相对路径 → 工作区内（既有行为
  /// 不变）；绝对路径在工作区内 → 通过。
  /// * `allowOutside: false`（文件操作）：工作区外绝对路径 → null（保持
  ///   文件操作禁闭）；`'..'` 穿越边界 → null。
  /// * `allowOutside: true`（exec cwd）：工作区外绝对路径 → 通过（与
  ///   `_realShellExec` 对齐；cwd 只是进程工作目录，不是持久化写）。
  /// 相对路径的两后端分歧（proot → `/root`，Local → 工作区）保留现状、
  /// 文档明示，调用方不得依赖相对路径。
  static String? resolveLocalPath({
    required String workspacePath,
    required String guestPath,
    required bool allowOutside,
  }) {
    final String ws = workspacePath.replaceAll(RegExp(r'/+$'), '');
    final String g = guestPath.trim();
    if (g.isEmpty) return null;
    final bool absolute = g.startsWith('/');
    final String joined = absolute ? g : '$ws/$g';
    // 先归一化（空段、`'.'` 略去；`'..'` 回退，越过根返回 null），再认
    // 规范形：绝对路径归一化后首段为 `workspace` 即工作区映射（`'/workspace//a.txt'`
    // 这类双斜杠同样归一化）。相对路径不认前缀（`workspace/a.txt` 是工作区
    // 内的子目录，与既有行为一致）。
    final List<String> segs = <String>[];
    for (final String s in joined.split('/')) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..') {
        if (segs.isEmpty) return null;
        segs.removeLast();
        continue;
      }
      segs.add(s);
    }
    if (absolute && segs.isNotEmpty && segs.first == 'workspace') {
      if (segs.length == 1) return ws;
      return '$ws/${segs.sublist(1).join('/')}';
    }
    final String resolved = '/${segs.join('/')}';
    if (!allowOutside) {
      if (resolved != ws && !resolved.startsWith('$ws/')) return null;
    }
    return resolved;
  }

  /// host 路径 → canonical guest 形（round25，⑦a grantKey 互认）。
  ///
  /// 规则（按顺序，首条命中即返回）：
  /// 1. 落在某映射 `host_path` 之下（段边界最长匹配）：
  ///    - Android link 模式 → 返回原 host 形（无共享 guest 形：proot
  ///      `_hostPath` 会把 `/mnt/tga/<id>` 映到 rootfs 树下、写不到宿主
  ///      目录，强行合一会造成两个不同文件共用凭据）；
  ///    - 其余 → `/workspace/mounts/<id>/<rel>`（rel 为空时即挂载根）。
  /// 2. 落在 `workspacePath`（即 `<store.root>/sandbox`）之下 →
  ///    `/workspace/<rel>`（覆盖 copy 模式 `_preview` 传的沙箱目录路径）。
  /// 3. 其余 → 原 host 形（`_add` 的 mkdir 守卫等映射前路径、映射外路径）。
  /// Windows 路径先把 `\` 换成 `/` 再比前缀（`_sensitive` 同款做法）；
  /// 前缀比较须是段边界（`/home/u/proj` 不得匹配 `/home/u/proj2`）。
  /// 含 `..` 段的路径按规则 3 原样透传，不猜。
  /// 纯函数：不依赖 `Platform`（`isAndroid` 由调用方传入），可进 Dart VM 断言。
  static String guestFormOfHostPath({
    required String hostPath,
    required List<Map<String, dynamic>> mappings,
    required String workspacePath,
    required bool isAndroid,
  }) {
    String clean(String p) {
      String s = p.replaceAll(r'\', '/');
      while (s.length > 1 && s.endsWith('/')) {
        s = s.substring(0, s.length - 1);
      }
      return s;
    }

    final String host = clean(hostPath);
    if (host.split('/').contains('..')) return hostPath;

    // 规则 1：段边界最长匹配。先找最长者、再决定是否合一，避免 Android
    // link 被更短的 copy 映射“抢”去而错合两个不同文件。
    Map<String, dynamic>? best;
    String bestHost = '';
    for (final Map<String, dynamic> m in mappings) {
      final String hp = clean((m['host_path'] ?? '').toString());
      if (hp.isEmpty) continue;
      if (host != hp && !host.startsWith('$hp/')) continue;
      if (hp.length <= bestHost.length) continue;
      best = m;
      bestHost = hp;
    }
    if (best != null) {
      final String kind = (best['bind_mode'] ?? '').toString();
      final String mode = kind == 'link' || kind == 'copy'
          ? kind
          : (best['mode'] == 'link' ? 'link' : 'copy');
      if (isAndroid && mode == 'link') return hostPath;
      final String rel =
          host == bestHost ? '' : host.substring(bestHost.length + 1);
      final String id = (best['id'] ?? '').toString();
      return rel.isEmpty
          ? '/workspace/mounts/$id'
          : '/workspace/mounts/$id/$rel';
    }

    // 规则 2：工作区根下。
    final String ws = clean(workspacePath);
    if (host == ws) return '/workspace';
    if (host.startsWith('$ws/')) {
      return '/workspace/${host.substring(ws.length + 1)}';
    }

    // 规则 3：原样透传。
    return hostPath;
  }
}

/// 本机宿主 shell 后端：桌面 bash / 安卓 toybox 回落。
/// 无用户态隔离（与 proot 不同），只在 proot 不可用时作执行回落；
/// 命令经 picked shell（bash 优先）+ marker 脚本真实执行，cwd 追踪、
/// 环境注入、超时强杀、输出上限截断（round20 与 `_realShellExec` 等价）。
class LocalSandboxProvider extends SandboxProvider {
  LocalSandboxProvider(this.workspace, {SandboxTakeover? takeover}) {
    this.takeover = takeover;
  }

  /// 宿主工作区目录（所有相对路径与文件操作都限定在此目录内）。
  final Directory workspace;

  @override
  SandboxProviderKind get kind => SandboxProviderKind.local;

  @override
  String get name => '本机沙箱（宿主 shell）';

  @override
  Future<Map<String, dynamic>> start() async {
    try {
      if (!await workspace.exists()) {
        await workspace.create(recursive: true);
      }
      return <String, dynamic>{
        'ok': true,
        'kind': kind.name,
        'workspace': workspace.path,
      };
    } on Object catch (e) {
      return <String, dynamic>{
        'ok': false,
        'kind': kind.name,
        'error': '工作区不可用：$e',
      };
    }
  }

  @override
  Future<Map<String, dynamic>> stop() async => <String, dynamic>{
        'ok': true,
        'kind': kind.name,
        'note': '本机 shell 无常驻进程，无需停止。',
      };

  @override
  Future<Map<String, dynamic>> status() async {
    final Map<String, dynamic> check = await selfCheck();
    // round20：报告 picked shell（hostShell() 实时值；无可用 shell 时 'none'）。
    final String? shell = SandboxProvider.hostShell();
    return <String, dynamic>{
      'ok': true,
      'kind': kind.name,
      'running': check['ok'] == true,
      'workspace': workspace.path,
      'shell': shell ?? 'none',
      if (check['ok'] != true) 'error': check['error'],
    };
  }

  @override
  Future<SandboxExecResult> exec(
    String command, {
    String cwd = '.',
    Duration timeout = const Duration(seconds: 60),
    int maxOutputChars = 65536,
  }) async {
    final SandboxExecResult? refused = takeoverRefusal();
    if (refused != null) return refused;
    // round14：deny 预检（只查 deny；接管门禁优先，仍以接管拒绝为准）。
    // 预检在工作区创建 / cwd 校验之前：被拒的命令不触碰任何磁盘状态。
    final Stopwatch execSw = Stopwatch()..start();
    final SandboxExecResult? denied = await checkDeny(
      command,
      cwd: cwd,
      ms: execSw.elapsedMilliseconds,
    );
    if (denied != null) return denied;
    // round18：ask 预检（只查 ask；deny 已在上一步处理；未接线时放行，
    // 行为与之前完全一致；ask 获批后继续执行，尾部审计仍按 ok 记 allowed/failed）。
    final SandboxExecResult? askDenied = await checkAsk(
      command,
      cwd: cwd,
      ms: execSw.elapsedMilliseconds,
    );
    if (askDenied != null) return askDenied;
    // round18：执行错误分支审计（与生产 `_shellExec` 同款：执行体启动
    // 失败 / 环境不可用记 failed、exit -1）。接管拒绝与 deny/ask 拒绝各
    // 有自己的审计语义（接管不记执行审计，deny/ask 记 denied），不走这里。
    // round20：环境不可用一律返回 status `'unavailable'`（不是 `'error'`；
    // `_shellExec` 据此回退内置解释器，与 `_realShellExec` 返回 null 同款）。
    // 命令本身执行失败（exit != 0）仍为 status `'error'`（结果构造处，
    // 不走 `execFailed`）。
    SandboxExecResult execFailed(String error) {
      fireAudit(SandboxAuditEvent.fromCommand(
        tool: 'shell',
        command: command,
        cwd: cwd,
        exit: -1,
        ms: execSw.elapsedMilliseconds,
        provider: kind.name,
        decision: 'failed',
      ));
      return SandboxExecResult(
        ok: false,
        kind: kind,
        status: 'unavailable',
        error: error,
        cwd: cwd,
      );
    }
    // round20（G1）：shell 选择——bash 优先、sh 回落；皆无 → 'unavailable'。
    final String? shell = SandboxProvider.hostShell();
    if (shell == null) {
      return execFailed('宿主 shell 不可用');
    }
    // exec 前确保工作区存在（start 的同款幂等创建；未 start 就 exec
    // 也不应报「目录不存在」，否则切换自检通过后首次执行仍会失败）。
    try {
      if (!await workspace.exists()) {
        await workspace.create(recursive: true);
      }
    } on Object catch (e) {
      return execFailed('工作区不可用：$e');
    }
    // round20（G2/G8）：cwd 解析。exec 的 cwd 允许绝对路径在工作区之外
    // （与 `_realShellExec` 对齐；cwd 只是进程工作目录，不是持久化写；
    // 文件操作仍保持禁闭，见 `resolveLocalPath` 的 `allowOutside: false`）。
    // 解析失败（`..` 穿越工作区边界）或目录不存在 → `'unavailable'`。
    String? dir;
    if (Platform.isWindows) {
      // Windows：平台无关绝对路径判断沿用 `_realShellExec` 同款正则
      //（`^[A-Za-z]:[\\/]` 或 UNC `\\`）；相对拼工作区。阶段 1 只落实现、
      // 不切换（见设计 §2.5）。
      final bool cwdIsAbsolute =
          RegExp(r'^[A-Za-z]:[\\/]').hasMatch(cwd) || cwd.startsWith(r'\\');
      dir = cwdIsAbsolute ? cwd : '${workspace.path}/$cwd';
    } else {
      dir = SandboxProvider.resolveLocalPath(
        workspacePath: workspace.path,
        guestPath: cwd,
        allowOutside: true,
      );
    }
    if (dir == null) {
      return execFailed('工作目录越出沙箱工作区：$cwd');
    }
    if (!await Directory(dir).exists()) {
      return execFailed('工作目录不存在：$cwd');
    }
    // round20（G2/G3）：marker cwd 追踪 + 环境注入（与 `_realShellExec`
    // 同款：HOME=工作区、TERM、LANG、PS1 + 继承父环境）。命令串里的
    // `export K='v'; ` 前缀（`shellEnvPrefix`）照常随命令进入，POSIX 下
    // shell 原生处理，不另做。
    final String marker = SandboxProvider.newCwdMarker();
    final String script = Platform.isWindows
        ? SandboxProvider.buildWindowsTrackingScript(
            command: command,
            dir: dir,
            marker: marker,
          )
        : SandboxProvider.buildCwdTrackingScript(
            command: command,
            dir: dir,
            marker: marker,
          );
    Process proc;
    try {
      proc = await Process.start(
        shell,
        Platform.isWindows
            ? <String>['/c', script]
            : <String>['-c', script],
        workingDirectory: dir,
        runInShell: false,
        includeParentEnvironment: true,
        environment: <String, String>{
          'HOME': workspace.path,
          'TERM': 'xterm-256color',
          'LANG': 'C.UTF-8',
          'PS1': r'tga@sandbox:\w$ ',
        },
      );
    } on Object catch (e) {
      return execFailed('宿主 shell 无法启动：$e');
    }
    final Future<String> outF =
        proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
    final Future<String> errF =
        proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
    bool timedOut = false;
    int exitCode;
    try {
      exitCode = await proc.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      proc.kill(ProcessSignal.sigkill);
      exitCode = 124;
    }
    final String stdoutAll =
        await outF.timeout(const Duration(seconds: 3), onTimeout: () => '');
    final String stderrAll =
        await errF.timeout(const Duration(seconds: 3), onTimeout: () => '');
    // round20（G2）：解析 marker 得真实输出、新 cwd 与真实退出码；marker
    // 缺失（超时强杀等）时原样返回、cwd 不变、退出码回落 proc.exitCode。
    // 新 cwd 相对化到工作区（与 `_realShellExec` 同款；沙箱外保留绝对路径）。
    String out = stdoutAll;
    String newCwd = cwd;
    if (Platform.isWindows) {
      // Windows marker 解析（阶段 2 才启用切换；本轮只落实现）：
      // 尾部形如 <marker>%CD%<marker>%ERRORLEVEL%。
      final int first = stdoutAll.indexOf(marker);
      final int last = stdoutAll.lastIndexOf(marker);
      if (first >= 0 && last > first) {
        out = stdoutAll.substring(0, first);
        final String tail =
            stdoutAll.substring(last + marker.length).trim();
        final String mid =
            stdoutAll.substring(first + marker.length, last);
        exitCode = int.tryParse(tail) ?? exitCode;
        final String cd = mid.trim();
        if (cd.isNotEmpty) newCwd = cd;
      }
    } else {
      final ({String out, String newCwd, int exitCode}) parsed =
          SandboxProvider.parseCwdTracking(
        stdoutAll,
        marker,
        fallbackExitCode: exitCode,
      );
      out = parsed.out;
      exitCode = parsed.exitCode;
      if (parsed.newCwd.isNotEmpty) {
        final String pwd = parsed.newCwd;
        newCwd = pwd.startsWith('${workspace.path}/') ||
                pwd == workspace.path
            ? (pwd == workspace.path
                ? '.'
                : pwd.substring(workspace.path.length + 1))
            : pwd;
      }
    }
    // round20（G6）：截断按解析后的可见输出计（marker 尾部不计入长度，
    // 否则恰好 65536 字符的输出会被 marker 撑过上限而误截断）。
    final String cappedOut = SandboxProvider.capOutput(out, maxOutputChars);
    final String err = SandboxProvider.capOutput(stderrAll, maxOutputChars);
    final bool truncated =
        out.length > maxOutputChars || stderrAll.length > maxOutputChars;
    // round14：执行收尾审计（只记元数据；deny 由 checkDeny 代发、ask 被拒
    // 由 checkAsk 代发、执行错误分支由 execFailed 代发，均不重复记；
    // 接管拒绝在 exec 入口处直接返回，不记执行审计）。
    final SandboxExecResult result = SandboxExecResult(
      ok: !timedOut && exitCode == 0,
      kind: kind,
      stdout: cappedOut,
      stderr: err,
      exitCode: exitCode,
      timedOut: timedOut,
      truncated: truncated,
      status: timedOut ? 'timeout' : (exitCode == 0 ? 'ok' : 'error'),
      error: timedOut
          ? '命令超时 ${timeout.inSeconds}s 已强杀'
          : (exitCode == 0 ? '' : 'exit $exitCode'),
      cwd: newCwd,
    );
    fireAudit(SandboxAuditEvent.fromCommand(
      tool: 'shell',
      command: command,
      cwd: cwd,
      exit: exitCode,
      ms: execSw.elapsedMilliseconds,
      provider: kind.name,
      decision: result.ok ? 'allowed' : 'failed',
    ));
    return result;
  }

  @override
  Future<Map<String, dynamic>> readFile(
    String guestPath, {
    int maxBytes = 1024 * 1024,
  }) async {
    // round20（§2.8）：guest 路径统一解析；文件操作保持禁闭
    //（allowOutside: false），规范形 '/workspace/<rel>' 去前缀。
    final String? path = SandboxProvider.resolveLocalPath(
      workspacePath: workspace.path,
      guestPath: guestPath,
      allowOutside: false,
    );
    if (path == null) {
      return <String, dynamic>{
        'ok': false,
        'error': '路径越出沙箱工作区：$guestPath',
      };
    }
    final File f = File(path);
    try {
      if (!await f.exists()) {
        return <String, dynamic>{'ok': false, 'error': '文件不存在：$guestPath'};
      }
      final int size = await f.length();
      if (size > maxBytes) {
        return <String, dynamic>{
          'ok': false,
          'error': '文件过大（$size 字节，上限 $maxBytes）：$guestPath',
        };
      }
      return <String, dynamic>{
        'ok': true,
        'path': guestPath,
        'size': size,
        'content': await f.readAsString(),
      };
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': '读取失败：$e'};
    }
  }

  @override
  Future<Map<String, dynamic>> writeFile(
    String guestPath,
    String content,
  ) async {
    // round18：写策略预检（deny → ask；未接线时放行，行为与之前完全一
    // 致）+ 写审计（成功记 allowed、拒绝记 denied、失败记 failed；每次
    // 写动作恰一条事件，与 exec 审计同款）。预检在路径解析之前：被拒的
    // 写入不触碰任何磁盘状态；接管门禁不拦写（文件读写不受接管影响）。
    final Stopwatch writeSw = Stopwatch()..start();
    final Map<String, dynamic>? refused = await checkWritePolicy(
      guestPath,
      contentChars: content.length,
      ms: writeSw.elapsedMilliseconds,
    );
    if (refused != null) return refused;
    SandboxAuditEvent writeEvent(String decision, int exit) =>
        SandboxAuditEvent.fromWrite(
          guestPath: guestPath,
          chars: content.length,
          exit: exit,
          ms: writeSw.elapsedMilliseconds,
          provider: kind.name,
          decision: decision,
        );
    // round20（§2.8）：guest 路径统一解析；文件操作保持禁闭
    //（allowOutside: false），规范形 '/workspace/<rel>' 去前缀。
    final String? path = SandboxProvider.resolveLocalPath(
      workspacePath: workspace.path,
      guestPath: guestPath,
      allowOutside: false,
    );
    if (path == null) {
      fireAudit(writeEvent('failed', -1));
      return <String, dynamic>{
        'ok': false,
        'error': '路径越出沙箱工作区：$guestPath',
      };
    }
    try {
      final File f = File(path);
      await f.parent.create(recursive: true);
      await f.writeAsString(content, flush: true);
      fireAudit(writeEvent('allowed', 0));
      return <String, dynamic>{
        'ok': true,
        'path': guestPath,
        'size': content.length,
      };
    } on Object catch (e) {
      fireAudit(writeEvent('failed', -1));
      return <String, dynamic>{'ok': false, 'error': '写入失败：$e'};
    }
  }

  @override
  Future<Map<String, dynamic>> listDir(String guestPath) async {
    // round20（§2.8）：guest 路径统一解析；文件操作保持禁闭
    //（allowOutside: false），规范形 '/workspace/<rel>' 去前缀。
    final String? path = SandboxProvider.resolveLocalPath(
      workspacePath: workspace.path,
      guestPath: guestPath,
      allowOutside: false,
    );
    if (path == null) {
      return <String, dynamic>{
        'ok': false,
        'error': '路径越出沙箱工作区：$guestPath',
      };
    }
    final Directory d = Directory(path);
    try {
      if (!await d.exists()) {
        return <String, dynamic>{'ok': false, 'error': '目录不存在：$guestPath'};
      }
      final List<SandboxFileEntry> entries = <SandboxFileEntry>[];
      await for (final FileSystemEntity e in d.list(followLinks: false)) {
        final String name = e.path.split('/').last;
        int size = 0;
        if (e is File) {
          try {
            size = await e.length();
          } on Object {
            size = 0;
          }
        }
        entries.add(SandboxFileEntry(
          name: name,
          path: '$guestPath/$name',
          isDirectory: e is Directory,
          size: size,
        ));
      }
      entries.sort((SandboxFileEntry a, SandboxFileEntry b) =>
          a.name.compareTo(b.name));
      return <String, dynamic>{
        'ok': true,
        'path': guestPath,
        'entries': entries.map((SandboxFileEntry e) => e.toJson()).toList(),
      };
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': '列目录失败：$e'};
    }
  }

  @override
  Future<Map<String, dynamic>> sessionState() async => <String, dynamic>{
        'kind': kind.name,
        'running': true,
        'workspace': workspace.path,
        'note': '本机沙箱无独立屏幕会话；会话状态即宿主终端状态。',
      };

  @override
  Future<Map<String, dynamic>> selfCheck() async {
    // round20：Android 恒 ok:false——宿主 toybox 永不参与执行（与「安卓只
    // 注册 proot」呼应；hostShell() 在 Android 上会返回 /system/bin/sh，
    // 但 selfCheck 必须先拦 Android，不得只凭 shell 存在性放行）。
    if (Platform.isAndroid) {
      return <String, dynamic>{
        'ok': false,
        'kind': kind.name,
        'error': '安卓宿主 shell 不参与命令执行，请用 proot 后端。',
      };
    }
    // round20：查 picked shell 存在（Windows 上 hostShell() 返回固定
    // cmd.exe 路径，即查 cmd.exe 存在；POSIX 上为 /bin/bash 或 /bin/sh）。
    final String? shell = SandboxProvider.hostShell();
    final bool shellOk = shell != null && await File(shell).exists();
    // 工作区尚未创建也算通过：start()/exec() 会幂等创建；只有父目录
    // 也不存在（无法创建）时才算自检失败。
    bool wsOk = await workspace.exists();
    if (!wsOk) {
      try {
        wsOk = await workspace.parent.exists();
      } on Object {
        wsOk = false;
      }
    }
    return <String, dynamic>{
      'ok': shellOk && wsOk,
      'kind': kind.name,
      'shell': shellOk,
      'workspace': wsOk,
      if (!shellOk) 'error': '宿主 shell 不存在',
      if (shellOk && !wsOk) 'error': '工作区不存在且无法创建：${workspace.path}',
    };
  }
}

/// 沙箱 provider 注册表：注册 / 切换 / 执行入口。
///
/// 切换先自检（[SandboxProvider.selfCheck]），自检失败时回落默认后端
/// 并记录原因（[lastSwitchError] / [lastFallbackReason]），绝不把调用方
/// 丢在一个不可用的后端上。注册表持有唯一的 [SandboxTakeover]，注册时
/// 注入每个 provider，接管门禁因此在所有后端上一致生效。
class SandboxProviderRegistry {
  SandboxProviderRegistry({
    required this.takeover,
    this.defaultKind = SandboxProviderKind.proot,
  });

  final SandboxTakeover takeover;
  final SandboxProviderKind defaultKind;

  final Map<SandboxProviderKind, SandboxProvider Function()> _factories =
      <SandboxProviderKind, SandboxProvider Function()>{};
  SandboxProvider? _current;
  SandboxProviderKind? _currentKind;

  /// deny 预检 / 执行审计回调（round14）：注册表持有，建后端时注入各
  /// provider（与 `takeover` 同款注入）；已建好的当前后端由 setter 同步。
  /// 注册表自身不另记审计——审计只在后端 `exec` 的 choke 点记一条。
  /// round18：同款持有 ask 预检 / ask 审批入口与写策略钩子
  /// （writeDenyCheck / writeAskCheck / onWriteAskApproval），写审计
  /// 只在后端 `writeFile` 的 choke 点记一条。
  SandboxProviderDenyCheck? _denyCheck;
  SandboxProviderDenyCheck? get denyCheck => _denyCheck;
  set denyCheck(SandboxProviderDenyCheck? value) {
    _denyCheck = value;
    _current?.denyCheck = value;
  }

  SandboxProviderAskCheck? _askCheck;
  SandboxProviderAskCheck? get askCheck => _askCheck;
  set askCheck(SandboxProviderAskCheck? value) {
    _askCheck = value;
    _current?.askCheck = value;
  }

  SandboxProviderAskApproval? _onAskApproval;
  SandboxProviderAskApproval? get onAskApproval => _onAskApproval;
  set onAskApproval(SandboxProviderAskApproval? value) {
    _onAskApproval = value;
    _current?.onAskApproval = value;
  }

  SandboxProviderWriteDenyCheck? _writeDenyCheck;
  SandboxProviderWriteDenyCheck? get writeDenyCheck => _writeDenyCheck;
  set writeDenyCheck(SandboxProviderWriteDenyCheck? value) {
    _writeDenyCheck = value;
    _current?.writeDenyCheck = value;
  }

  SandboxProviderWriteAskCheck? _writeAskCheck;
  SandboxProviderWriteAskCheck? get writeAskCheck => _writeAskCheck;
  set writeAskCheck(SandboxProviderWriteAskCheck? value) {
    _writeAskCheck = value;
    _current?.writeAskCheck = value;
  }

  SandboxProviderWriteAskApproval? _onWriteAskApproval;
  SandboxProviderWriteAskApproval? get onWriteAskApproval =>
      _onWriteAskApproval;
  set onWriteAskApproval(SandboxProviderWriteAskApproval? value) {
    _onWriteAskApproval = value;
    _current?.onWriteAskApproval = value;
  }

  SandboxProviderAuditCallback? _onAudit;
  SandboxProviderAuditCallback? get onAudit => _onAudit;
  set onAudit(SandboxProviderAuditCallback? value) {
    _onAudit = value;
    _current?.onAudit = value;
  }

  /// 把注册表持有的 deny/ask/写策略/审计回调注入后端（只注入已设置的，
  /// 不覆盖后端自带的回调）。
  void _injectHooks(SandboxProvider p) {
    if (_denyCheck != null) p.denyCheck = _denyCheck;
    if (_askCheck != null) p.askCheck = _askCheck;
    if (_onAskApproval != null) p.onAskApproval = _onAskApproval;
    if (_writeDenyCheck != null) p.writeDenyCheck = _writeDenyCheck;
    if (_writeAskCheck != null) p.writeAskCheck = _writeAskCheck;
    if (_onWriteAskApproval != null) {
      p.onWriteAskApproval = _onWriteAskApproval;
    }
    if (_onAudit != null) p.onAudit = _onAudit;
  }

  /// 最近一次切换失败的原因（成功切换后清掉）。
  String? lastSwitchError;

  /// 最近一次回落默认后端的原因（成功切换到非默认后端后清掉）。
  String? lastFallbackReason;

  void register(
    SandboxProviderKind kind,
    SandboxProvider Function() factory,
  ) {
    _factories[kind] = factory;
  }

  List<String> get availableKinds =>
      _factories.keys.map((SandboxProviderKind k) => k.name).toList();

  SandboxProvider get current {
    final SandboxProvider? c = _current;
    if (c != null) return c;
    return _build(defaultKind);
  }

  SandboxProviderKind get currentKind => _currentKind ?? defaultKind;

  SandboxProvider _build(SandboxProviderKind kind) {
    final SandboxProvider Function()? factory = _factories[kind];
    if (factory == null) {
      throw StateError('未注册的沙箱后端：${kind.name}');
    }
    final SandboxProvider p = factory();
    p.takeover = takeover;
    _injectHooks(p);
    _current = p;
    _currentKind = kind;
    return p;
  }

  /// 切换后端：先对候选后端自检；自检失败则回落默认后端（同样先自检），
  /// 回落也失败时返回 ok:false，当前后端保持不变。
  Future<Map<String, dynamic>> switchTo(SandboxProviderKind kind) async {
    final SandboxProvider Function()? factory = _factories[kind];
    if (factory == null) {
      lastSwitchError = '未注册的沙箱后端：${kind.name}';
      return <String, dynamic>{
        'ok': false,
        'error': lastSwitchError,
      };
    }
    final SandboxProvider candidate = factory();
    candidate.takeover = takeover;
    _injectHooks(candidate);
    final Map<String, dynamic> check = await candidate.selfCheck();
    if (check['ok'] == true) {
      _current = candidate;
      _currentKind = kind;
      lastSwitchError = null;
      lastFallbackReason = null;
      return <String, dynamic>{'ok': true, 'kind': kind.name};
    }
    final String reason =
        (check['error'] ?? '自检失败').toString();
    lastSwitchError = '${kind.name} 自检失败：$reason';
    if (kind == defaultKind) {
      return <String, dynamic>{
        'ok': false,
        'error': lastSwitchError,
        'kind': kind.name,
      };
    }
    final SandboxProvider Function()? fbFactory = _factories[defaultKind];
    if (fbFactory == null) {
      return <String, dynamic>{
        'ok': false,
        'error': lastSwitchError,
        'kind': kind.name,
      };
    }
    final SandboxProvider fb = fbFactory();
    fb.takeover = takeover;
    _injectHooks(fb);
    final Map<String, dynamic> fbCheck = await fb.selfCheck();
    if (fbCheck['ok'] != true) {
      return <String, dynamic>{
        'ok': false,
        'error': lastSwitchError,
        'fallback_error': (fbCheck['error'] ?? '自检失败').toString(),
        'kind': kind.name,
      };
    }
    _current = fb;
    _currentKind = defaultKind;
    lastFallbackReason = lastSwitchError;
    return <String, dynamic>{
      'ok': true,
      'kind': defaultKind.name,
      'fallback': true,
      'reason': lastFallbackReason,
    };
  }

  /// 执行入口：委托当前后端（接管门禁、deny 预检与执行审计都在后端
  /// `exec` 的 choke 点生效；注册表只注入回调，不另记审计，避免重复记）。
  Future<SandboxExecResult> exec(
    String command, {
    String cwd = '.',
    Duration timeout = const Duration(seconds: 60),
    int maxOutputChars = 65536,
  }) =>
      current.exec(
        command,
        cwd: cwd,
        timeout: timeout,
        maxOutputChars: maxOutputChars,
      );

  /// 写入口（round18）：委托当前后端（写 deny/ask 预检与写审计都在后端
  /// `writeFile` 的 choke 点生效；注册表只注入回调，不另记审计）。
  Future<Map<String, dynamic>> writeFile(
    String guestPath,
    String content,
  ) =>
      current.writeFile(guestPath, content);

  /// 注册表 + 当前后端的状态快照。
  Future<Map<String, dynamic>> status() async {
    final Map<String, dynamic> currentStatus = await current.status();
    return <String, dynamic>{
      'ok': true,
      'current_kind': currentKind.name,
      'available_kinds': availableKinds,
      'takeover_active': takeover.isActive,
      if (lastSwitchError != null) 'last_switch_error': lastSwitchError,
      if (lastFallbackReason != null)
        'last_fallback_reason': lastFallbackReason,
      'current': currentStatus,
    };
  }
}
