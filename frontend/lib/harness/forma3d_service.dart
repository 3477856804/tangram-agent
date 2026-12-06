import 'dart:convert';
import 'dart:io';

/// Forma-3D 思路的轻量外部服务适配层。
///
/// 主程序不引入任何 3D 依赖：服务是仓库内独立的纯 Node 脚本，
/// 通过一次性 JSON 请求（或 `--mcp`）调用，产物落在 App 私有目录。
class Forma3DService {
  static const String _relative = 'services/forma3d/forma3d.mjs';

  /// 服务脚本路径；支持用 TANGRAM_FORMA3D 指向打包后的位置。
  static String? resolveScript() {
    final String? override = Platform.environment['TANGRAM_FORMA3D'];
    if (override != null && override.trim().isNotEmpty) {
      final File f = File(override.trim());
      if (f.existsSync()) return f.absolute.path;
    }
    final String cwd = Directory.current.path;
    for (final String base in <String>[cwd, '$cwd/..', '$cwd/../..']) {
      final File f = File('$base/$_relative');
      if (f.existsSync()) return f.absolute.path;
    }
    return null;
  }

  static Future<Map<String, dynamic>> status() async {
    if (!Platform.isLinux && !Platform.isMacOS && !Platform.isWindows) {
      return <String, dynamic>{
        'ok': false,
        'available': false,
        'reason': '当前平台没有 Node 运行时；Forma3D 仅桌面可用，移动端请使用内置沙箱或目录映射。',
      };
    }
    final String? script = resolveScript();
    if (script == null) {
      return <String, dynamic>{
        'ok': false,
        'available': false,
        'reason':
            '未找到 services/forma3d/forma3d.mjs；'
            '开发态请从仓库根运行，或用 TANGRAM_FORMA3D 指定脚本路径。',
      };
    }
    try {
      final ProcessResult r = await Process.run('node', <String>[
        '--version',
      ]).timeout(const Duration(seconds: 5));
      final String version = (r.stdout ?? '').toString().trim();
      if (r.exitCode != 0 || version.isEmpty) {
        return <String, dynamic>{
          'ok': false,
          'available': false,
          'script': script,
          'reason': 'Node 不可用：${(r.stderr ?? '').toString().trim()}',
        };
      }
      return <String, dynamic>{
        'ok': true,
        'available': true,
        'node': version,
        'script': script,
        'tools': const <String>['forma3d_generate', 'forma3d_transform'],
        'boundary': '参数化模板 + 网格变换；不做任意文本到复杂拓扑，也没有 CSG 布尔。',
      };
    } on Object catch (e) {
      return <String, dynamic>{
        'ok': false,
        'available': false,
        'script': script,
        'reason': '无法启动 Node：$e',
      };
    }
  }

  /// 真实调用服务。`outDir` 必须已由后端创建在 App 私有目录内。
  static Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    final Map<String, dynamic> st = await status();
    if (st['available'] != true) return st;
    final String script = st['script'].toString();
    try {
      final ProcessResult r = await Process.run(
        'node',
        <String>[script, '--request', jsonEncode(request)],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 90));
      final String out = (r.stdout ?? '').toString().trim();
      final int idx = out.lastIndexOf('\n');
      final String last = idx >= 0 ? out.substring(idx + 1).trim() : out;
      if (last.isEmpty) {
        return <String, dynamic>{
          'ok': false,
          'error':
              'Forma3D 无输出（exit ${r.exitCode}）：'
              '${(r.stderr ?? '').toString().trim()}',
        };
      }
      final dynamic decoded = jsonDecode(last);
      if (decoded is! Map) {
        return <String, dynamic>{'ok': false, 'error': 'Forma3D 返回非 JSON 对象'};
      }
      final Map<String, dynamic> result = decoded.map(
        (dynamic k, dynamic v) => MapEntry(k.toString(), v),
      );
      if (result['ok'] != true) return result;

      // 不信任服务自报：文件必须真实存在、预览必须能解码为 PNG。
      final Map<String, dynamic> files =
          (result['files'] as Map?)?.cast<String, dynamic>() ??
          <String, dynamic>{};
      for (final String key in <String>['obj', 'stl']) {
        final String p = (files[key] ?? '').toString();
        final File f = File(p);
        if (p.isEmpty || !await f.exists() || await f.length() < 64) {
          return <String, dynamic>{
            'ok': false,
            'error': '服务声称生成 $key，但文件不存在或为空：$p',
          };
        }
      }
      final List<dynamic> previews =
          (result['previews'] as List?) ?? const <dynamic>[];
      if (previews.length != 4) {
        return <String, dynamic>{
          'ok': false,
          'error': '四视角预览数量不对：${previews.length}',
        };
      }
      for (final dynamic p in previews) {
        final String file = (p is Map ? p['path'] : '').toString();
        final File f = File(file);
        if (!await f.exists() || await f.length() < 2000) {
          return <String, dynamic>{'ok': false, 'error': '预览图缺失或过小：$file'};
        }
        final List<int> head = await f.openRead(0, 8).first;
        if (head.length < 8 ||
            head[0] != 0x89 ||
            head[1] != 0x50 ||
            head[2] != 0x4e ||
            head[3] != 0x47) {
          return <String, dynamic>{'ok': false, 'error': '预览图不是 PNG：$file'};
        }
      }
      return result;
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': 'Forma3D 调用失败：$e'};
    }
  }
}
