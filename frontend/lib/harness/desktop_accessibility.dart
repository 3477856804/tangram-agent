/// 桌面操控适配层：优先读系统无障碍树，后台查询、不抢焦点。
///
/// * macOS：System Events（osascript）查询「UI elements enabled」与实际
///   UI 元素；未授权时明确返回 permission-required，不伪造成功。
/// * Windows：PowerShell + UIAutomationClient 枚举起桌面子元素。
/// * Linux：AT-SPI（python3-gi + at-spi2-core）；缺失时明确降级，不假装支持。
/// * Android/iOS：没有可用的跨应用无障碍树，明确返回 unsupported。
///
/// 所有实现只做查询（不 activate / 不点击），因此不会抢占鼠标焦点。
library;

import 'dart:convert';
import 'dart:io';

class DesktopAccessibility {
  static const int _timeoutMs = 8000;

  // F-13（round39）：探测结果缓存。成功（permission == 'granted'）缓存
  // 60 秒，其余（未授权 / 未安装 / 不支持）缓存 10 秒：状态页每刷新一次
  // 就 spawn 一个探测进程（Linux 上 python3 解释器启动本身就有可观开销，
  // 超时上限 8 秒），缓存后命中时不再 spawn。60 秒内插拔设备 / 改授权后
  // 状态页显示旧值是可接受的（状态页不是实时监控；失败仅缓存 10 秒，
  // 用户刚授权后最多 10 秒即刷新）。不做 in-flight 去重、不做手动失效接口。
  static Map<String, dynamic>? _cachedCaps;
  static DateTime? _cachedAt;
  static const Duration _cacheTtlGranted = Duration(seconds: 60);
  static const Duration _cacheTtlOther = Duration(seconds: 10);

  static bool get _desktop =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  /// 平台能力与真实权限状态（缓存未过期时直接返回缓存副本，不再实测；
  /// 过期或无缓存时实际探测一次，失败如实说明）。
  ///
  /// 返回值始终是副本而非缓存实例本身，防调用方改动 map 污染缓存。
  static Future<Map<String, dynamic>> capabilities() async {
    final Map<String, dynamic>? cached = _cachedCaps;
    final DateTime? cachedAt = _cachedAt;
    if (cached != null && cachedAt != null) {
      final Duration ttl = cached['permission'] == 'granted'
          ? _cacheTtlGranted
          : _cacheTtlOther;
      if (DateTime.now().difference(cachedAt) < ttl) {
        return Map<String, dynamic>.of(cached);
      }
    }
    final Map<String, dynamic> fresh = await _probeCapabilities();
    _cachedCaps = fresh;
    _cachedAt = DateTime.now();
    return Map<String, dynamic>.of(fresh);
  }

  /// 真实探测一次（spawn 系统进程），不走缓存。
  static Future<Map<String, dynamic>> _probeCapabilities() async {
    if (!_desktop) {
      return <String, dynamic>{
        'ok': true,
        'supported': false,
        'backend': 'none',
        'permission': 'unsupported',
        'focus_steal': false,
        'reason':
            '当前平台没有可用的跨应用无障碍树；'
            'Android 请用目录映射 + 应用启动能力。',
      };
    }
    if (Platform.isMacOS) {
      final ProcessResult r = await _run('osascript', <String>[
        '-e',
        'tell application "System Events" to get UI elements enabled',
      ]);
      final String out = '${r.stdout}'.trim().toLowerCase();
      if (r.exitCode == 0 && out.contains('true')) {
        return _ok('macos-system-events', 'granted');
      }
      return <String, dynamic>{
        'ok': true,
        'supported': true,
        'backend': 'macos-system-events',
        'permission': 'permission-required',
        'focus_steal': false,
        'reason':
            '需要在「系统设置 → 隐私与安全性 → 辅助功能」中授权本 App；'
            '授权后重启 App 生效。原始错误：${_brief(r.stderr)}',
      };
    }
    if (Platform.isWindows) {
      final ProcessResult r = await _powershell(
        'Add-Type -AssemblyName UIAutomationClient; '
        '[System.Windows.Automation.AutomationElement]::RootElement.Current.Name',
      );
      if (r.exitCode == 0) return _ok('windows-uiautomation', 'granted');
      return <String, dynamic>{
        'ok': true,
        'supported': false,
        'backend': 'windows-uiautomation',
        'permission': 'unavailable',
        'focus_steal': false,
        'reason': 'UIAutomation 不可用：${_brief(r.stderr)}',
      };
    }
    final ProcessResult r = await _run('python3', <String>[
      '-c',
      'import gi; gi.require_version("Atspi","2.0"); '
          'from gi.repository import Atspi; print("ok")',
    ]);
    if (r.exitCode == 0 && '${r.stdout}'.contains('ok')) {
      return _ok('linux-atspi', 'granted');
    }
    return <String, dynamic>{
      'ok': true,
      'supported': false,
      'backend': 'linux-atspi',
      'permission': 'unavailable',
      'focus_steal': false,
      'reason':
          '未检测到 AT-SPI（需要 python3-gi + at-spi2-core）。'
          '当前明确降级为不提供无障碍树；命令执行与文件读写仍可用。'
          '原始错误：${_brief(r.stderr)}',
    };
  }

  /// 读取当前桌面的无障碍树（最多 [maxNodes] 个节点）。
  /// 查询失败/未授权时返回 `ok:false` 或 `degraded:true`，绝不返回假节点。
  static Future<Map<String, dynamic>> tree({int maxNodes = 300}) async {
    final Map<String, dynamic> caps = await capabilities();
    if (caps['supported'] != true || caps['permission'] != 'granted') {
      return <String, dynamic>{
        'ok': false,
        'degraded': true,
        'nodes': <Map<String, dynamic>>[],
        'error': caps['reason'] ?? '无障碍树不可用',
        ...caps,
      };
    }
    if (Platform.isMacOS) return _macTree(maxNodes);
    if (Platform.isWindows) return _winTree(maxNodes);
    return _linuxTree(maxNodes);
  }

  static Future<Map<String, dynamic>> _macTree(int maxNodes) async {
    const String script = '''
tell application "System Events"
 set p to first application process whose frontmost is true
 set out to "APP:" & (name of p)
 tell p
  if (count of windows) > 0 then
   set w to front window
   set out to out & linefeed & "WINDOW:" & (name of w)
   repeat with e in UI elements of w
    try
     set out to out & linefeed & (role of e) & "|" & (name of e)
    end try
   end repeat
  end if
 end tell
 return out
end tell
''';
    final ProcessResult r = await _run('osascript', <String>['-e', script]);
    if (r.exitCode != 0) {
      return <String, dynamic>{
        'ok': false,
        'degraded': true,
        'nodes': <Map<String, dynamic>>[],
        'error': '读取系统无障碍树失败：${_brief(r.stderr)}',
      };
    }
    final List<Map<String, dynamic>> nodes = <Map<String, dynamic>>[];
    for (final String line in '${r.stdout}'.split('\n')) {
      final String s = line.trim();
      if (s.isEmpty) continue;
      if (s.startsWith('APP:')) {
        nodes.add(<String, dynamic>{
          'id': 'app',
          'role': 'application',
          'name': s.substring(4),
        });
      } else if (s.startsWith('WINDOW:')) {
        nodes.add(<String, dynamic>{
          'id': 'window',
          'role': 'window',
          'name': s.substring(7),
        });
      } else {
        final int i = s.indexOf('|');
        nodes.add(<String, dynamic>{
          'id': 'node-${nodes.length}',
          'role': i < 0 ? s : s.substring(0, i),
          'name': i < 0 ? '' : s.substring(i + 1),
        });
      }
      if (nodes.length >= maxNodes) break;
    }
    return <String, dynamic>{
      'ok': true,
      'backend': 'macos-system-events',
      'focus_steal': false,
      'nodes': nodes,
    };
  }

  static Future<Map<String, dynamic>> _winTree(int maxNodes) async {
    final String script =
        '''
Add-Type -AssemblyName UIAutomationClient
\$root = [System.Windows.Automation.AutomationElement]::RootElement
\$items = \$root.FindAll([System.Windows.Automation.TreeScope]::Children,
  [System.Windows.Automation.Condition]::TrueCondition)
\$i = 0
foreach (\$e in \$items) {
  if (\$i -ge $maxNodes) { break }
  Write-Output ("{0}|{1}" -f \$e.Current.ControlType.ProgrammaticName, \$e.Current.Name)
  \$i++
}
''';
    final ProcessResult r = await _powershell(script);
    if (r.exitCode != 0) {
      return <String, dynamic>{
        'ok': false,
        'degraded': true,
        'nodes': <Map<String, dynamic>>[],
        'error': '读取 UIAutomation 树失败：${_brief(r.stderr)}',
      };
    }
    final List<Map<String, dynamic>> nodes = <Map<String, dynamic>>[];
    for (final String line in '${r.stdout}'.split('\n')) {
      final String s = line.trim();
      if (s.isEmpty) continue;
      final int i = s.indexOf('|');
      nodes.add(<String, dynamic>{
        'id': 'node-${nodes.length}',
        'role': i < 0 ? s : s.substring(0, i),
        'name': i < 0 ? '' : s.substring(i + 1),
      });
    }
    return <String, dynamic>{
      'ok': true,
      'backend': 'windows-uiautomation',
      'focus_steal': false,
      'nodes': nodes,
    };
  }

  static Future<Map<String, dynamic>> _linuxTree(int maxNodes) async {
    final String py =
        '''
import json, gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi
out = []
desktop = Atspi.get_desktop(0)
if desktop:
    for i in range(min(desktop.get_child_count(), $maxNodes)):
        app = desktop.get_child_at_index(i)
        if not app:
            continue
        out.append({"id": "app-%d" % i, "role": "application", "name": app.get_name() or ""})
        try:
            for j in range(min(app.get_child_count(), 20)):
                w = app.get_child_at_index(j)
                if w:
                    out.append({"id": "app-%d-w%d" % (i, j), "role": "window", "name": w.get_name() or ""})
        except Exception:
            pass
print(json.dumps(out, ensure_ascii=False))
''';
    final ProcessResult r = await _run('python3', <String>['-c', py]);
    if (r.exitCode != 0) {
      return <String, dynamic>{
        'ok': false,
        'degraded': true,
        'nodes': <Map<String, dynamic>>[],
        'error': '读取 AT-SPI 树失败：${_brief(r.stderr)}',
      };
    }
    try {
      final dynamic decoded = jsonDecode('${r.stdout}'.trim());
      return <String, dynamic>{
        'ok': true,
        'backend': 'linux-atspi',
        'focus_steal': false,
        'nodes': decoded is List ? decoded : <dynamic>[],
      };
    } on Object catch (e) {
      return <String, dynamic>{
        'ok': false,
        'degraded': true,
        'nodes': <Map<String, dynamic>>[],
        'error': 'AT-SPI 输出解析失败：$e',
      };
    }
  }

  static Map<String, dynamic> _ok(String backend, String permission) =>
      <String, dynamic>{
        'ok': true,
        'supported': true,
        'backend': backend,
        'permission': permission,
        'focus_steal': false,
        'reason': '无障碍树可读；查询在后台进行，不抢占鼠标焦点。',
      };

  static Future<ProcessResult> _powershell(String command) => _run(
    'powershell',
    <String>['-NoProfile', '-NonInteractive', '-Command', command],
  );

  static Future<ProcessResult> _run(
    String executable,
    List<String> args,
  ) async {
    try {
      return await Process.run(
        executable,
        args,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(milliseconds: _timeoutMs));
    } on Object catch (e) {
      return ProcessResult(-1, -1, '', '$e');
    }
  }

  static String _brief(Object? raw) {
    final String s = '${raw ?? ''}'.replaceAll('\n', ' ').trim();
    return s.length > 180 ? '${s.substring(0, 180)}…' : s;
  }
}
