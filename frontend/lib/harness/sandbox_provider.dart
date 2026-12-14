
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'sandbox_takeover.dart';

enum SandboxProviderKind {

  proot,

  local,
}

abstract final class SandboxPackageCommands {
  static const String apkCacheDir = '/workspace/cache/apk';

  static String apkInstall(
    List<String> packages, {
    String cacheDir = apkCacheDir,
  }) {
    final String args = packages
        .where((String p) => p.trim().isNotEmpty)
        .map(_shellQuote)
        .join(' ');
    final String cache = _shellQuote(cacheDir);
    return 'mkdir -p $cache && '
        'if apk add --cache-dir $cache $args 2>&1; then :; else '
        'apk update --cache-dir $cache 2>&1 && '
        'apk add --cache-dir $cache $args 2>&1; fi';
  }

  static String nodePackages() => apkInstall(<String>['nodejs', 'npm']);

  static String _shellQuote(String value) =>
      "'${value.replaceAll("'", r"'\''")}'";
}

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

typedef SandboxProviderDenyCheck = Future<String?> Function(
  String command,
  String cwd,
);

typedef SandboxProviderAskCheck = Future<String?> Function(
  String command,
  String cwd,
);

typedef SandboxProviderAskApproval = Future<bool> Function(
  String command,
  String cwd,
);

typedef SandboxProviderWriteDenyCheck = Future<String?> Function(
  String guestPath,
);

typedef SandboxProviderWriteAskCheck = Future<String?> Function(
  String guestPath,
);

typedef SandboxProviderWriteAskApproval = Future<bool> Function(
  String guestPath,
);

typedef SandboxProviderAuditCallback = void Function(
  SandboxAuditEvent event,
);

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

  static String firstWord(String command) {
    final String stripped = stripEnvPrefix(command);
    if (stripped.isEmpty) return '';
    final String first = stripped.split(RegExp(r'\s+')).first;
    return first.length > 40 ? first.substring(0, 40) : first;
  }

  static String stripEnvPrefix(String command) {
    String s = command;
    while (true) {
      final RegExpMatch? m =
          RegExp(r"^export\s+[A-Za-z_][A-Za-z0-9_]*=").firstMatch(s);
      if (m == null) break;
      int i = m.end;
      if (i < s.length && s[i] == "'") {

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
        i++;
      } else {

        while (i < s.length && s[i] != ';') {
          i++;
        }
        if (i >= s.length) break;
      }

      while (i < s.length && s[i] == ' ') {
        i++;
      }
      if (i >= s.length || s[i] != ';') break;
      i++;
      s = s.substring(i).trimLeft();
    }
    return s;
  }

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

abstract class SandboxProvider {
  SandboxProviderKind get kind;

  String get name;

  SandboxTakeover? takeover;

  SandboxProviderDenyCheck? denyCheck;

  SandboxProviderAskCheck? askCheck;

  SandboxProviderAskApproval? onAskApproval;

  SandboxProviderWriteDenyCheck? writeDenyCheck;

  SandboxProviderWriteAskCheck? writeAskCheck;

  SandboxProviderWriteAskApproval? onWriteAskApproval;

  SandboxProviderAuditCallback? onAudit;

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

  void fireAudit(SandboxAuditEvent event) {
    final SandboxProviderAuditCallback? cb = onAudit;
    if (cb == null) return;
    try {
      cb(event);
    } on Object {

    }
  }

  Future<Map<String, dynamic>> start();

  Future<Map<String, dynamic>> stop();

  Future<Map<String, dynamic>> status();

  Future<SandboxExecResult> exec(
    String command, {
    String cwd = '.',
    Duration timeout = const Duration(seconds: 60),
    int maxOutputChars = 65536,
  });

  Future<Map<String, dynamic>> readFile(
    String guestPath, {
    int maxBytes = 1024 * 1024,
  });

  Future<Map<String, dynamic>> writeFile(String guestPath, String content);

  Future<Map<String, dynamic>> listDir(String guestPath);

  Future<Map<String, dynamic>> sessionState();

  Future<Map<String, dynamic>> selfCheck();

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

  static String capOutput(String text, int maxChars) {
    if (maxChars <= 0) return '';
    if (text.length <= maxChars) return text;
    return '${text.substring(0, maxChars)}\n…[输出已截断，共 ${text.length} 字符，上限 $maxChars]';
  }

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

  static String shellQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

  static String newCwdMarker() =>
      '__TGA_END_${DateTime.now().microsecondsSinceEpoch}__';

  static String buildCwdTrackingScript({
    required String command,
    required String dir,
    required String marker,
  }) =>
      'cd ${shellQuote(dir)} 2>/dev/null; $command; __rc=\$?; '
      'printf "\\n$marker%s$marker\$__rc\\n" "\$(pwd -P 2>/dev/null)"; '
      'exit \$__rc';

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

  static String buildWindowsTrackingScript({
    required String command,
    required String dir,
    required String marker,
  }) =>
      'cd /d "$dir" && $command & call echo $marker%CD%$marker%ERRORLEVEL%';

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

    final String ws = clean(workspacePath);
    if (host == ws) return '/workspace';
    if (host.startsWith('$ws/')) {
      return '/workspace/${host.substring(ws.length + 1)}';
    }

    return hostPath;
  }
}

class LocalSandboxProvider extends SandboxProvider {
  LocalSandboxProvider(this.workspace, {SandboxTakeover? takeover}) {
    this.takeover = takeover;
  }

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

    final Stopwatch execSw = Stopwatch()..start();
    final SandboxExecResult? denied = await checkDeny(
      command,
      cwd: cwd,
      ms: execSw.elapsedMilliseconds,
    );
    if (denied != null) return denied;

    final SandboxExecResult? askDenied = await checkAsk(
      command,
      cwd: cwd,
      ms: execSw.elapsedMilliseconds,
    );
    if (askDenied != null) return askDenied;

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

    final String? shell = SandboxProvider.hostShell();
    if (shell == null) {
      return execFailed('宿主 shell 不可用');
    }

    try {
      if (!await workspace.exists()) {
        await workspace.create(recursive: true);
      }
    } on Object catch (e) {
      return execFailed('工作区不可用：$e');
    }

    String? dir;
    if (Platform.isWindows) {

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

    String out = stdoutAll;
    String newCwd = cwd;
    if (Platform.isWindows) {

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

    final String cappedOut = SandboxProvider.capOutput(out, maxOutputChars);
    final String err = SandboxProvider.capOutput(stderrAll, maxOutputChars);
    final bool truncated =
        out.length > maxOutputChars || stderrAll.length > maxOutputChars;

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

    if (Platform.isAndroid) {
      return <String, dynamic>{
        'ok': false,
        'kind': kind.name,
        'error': '安卓宿主 shell 不参与命令执行，请用 proot 后端。',
      };
    }

    final String? shell = SandboxProvider.hostShell();
    final bool shellOk = shell != null && await File(shell).exists();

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

  String? lastSwitchError;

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

  Future<Map<String, dynamic>> writeFile(
    String guestPath,
    String content,
  ) =>
      current.writeFile(guestPath, content);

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
