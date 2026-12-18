import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:tangram/app_version.dart';

import 'mcp_hardening.dart';

class McpToolInfo {
  const McpToolInfo({
    required this.name,
    required this.description,
    required this.inputSchema,
  });
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;
}

class McpToolPage {
  const McpToolPage({
    required this.tools,
    required this.truncated,
    required this.reason,
    required this.pagesFetched,
  });
  final List<McpToolInfo> tools;
  final bool truncated;
  final String reason;
  final int pagesFetched;
}

class McpCallResult {
  const McpCallResult({required this.ok, this.text = '', this.error = ''});
  final bool ok;
  final String text;
  final String error;
}

class McpClient {
  McpClient(
    this.url, {
    this.headers = const <String, String>{},
    http.Client? client,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final String url;
  final Map<String, String> headers;
  final http.Client _client;
  final bool _ownsClient;

  String? _sessionId;
  int _rpcId = 0;
  bool _initialized = false;

  static const String protocolVersion = '2024-11-05';

  Map<String, String> get _baseHeaders => <String, String>{
    'Content-Type': 'application/json',
    'Accept': 'application/json, text/event-stream',
    ...headers,
    if (_sessionId != null) 'Mcp-Session-Id': _sessionId!,
  };

  Future<String> initialize() async {
    final resp = await _rpc('initialize', <String, dynamic>{
      'protocolVersion': protocolVersion,
      'capabilities': <String, dynamic>{},
      'clientInfo': <String, dynamic>{
        'name': 'tangram-agent',
        'version': kAppVersion,
      },
    });
    String title = '';
    final result = resp['result'];
    if (result is Map) {
      final info = result['serverInfo'];
      if (info is Map) title = (info['name'] ?? '').toString();
    }

    try {
      await _notify('notifications/initialized', <String, dynamic>{});
    } on Object {}
    _initialized = true;
    return title;
  }

  Future<McpToolPage> listToolsPaged() async {
    if (!_initialized) await initialize();
    final List<McpToolInfo> out = <McpToolInfo>[];
    String? cursor;
    int pages = 0;
    bool truncated = false;
    String reason = '';
    while (pages < McpHardening.maxPages) {
      final Map<String, dynamic> params = <String, dynamic>{};
      if (cursor != null) params['cursor'] = cursor;
      final Map<String, dynamic> resp = await _rpc('tools/list', params);
      final dynamic result = resp['result'];
      pages++;
      if (result is Map) {
        final dynamic list = result['tools'];
        if (list is List) {
          for (final dynamic t in list.whereType<Map>()) {
            final String name = (t['name'] ?? '').toString();
            if (name.isEmpty) continue;
            out.add(
              McpToolInfo(
                name: name,
                description: (t['description'] ?? '').toString(),
                inputSchema: t['inputSchema'] is Map
                    ? Map<String, dynamic>.from(t['inputSchema'] as Map)
                    : <String, dynamic>{},
              ),
            );
          }
        }
        final dynamic next = result['nextCursor'];
        cursor = next is String && next.isNotEmpty ? next : null;
      }
      if (out.length >= McpHardening.maxTools) {
        truncated = true;
        reason =
            '工具数超过上限 ${McpHardening.maxTools}，已截断到 ${McpHardening.maxTools} 个';
        break;
      }
      if (cursor == null) break;
    }
    if (!truncated && pages >= McpHardening.maxPages && cursor != null) {
      truncated = true;
      reason = '工具分页超过上限 ${McpHardening.maxPages} 页，已截断';
    }
    final List<McpToolInfo> kept = out.length > McpHardening.maxTools
        ? out.sublist(0, McpHardening.maxTools)
        : out;
    return McpToolPage(
      tools: kept,
      truncated: truncated,
      reason: reason,
      pagesFetched: pages,
    );
  }

  Future<List<McpToolInfo>> listTools() async {
    final McpToolPage page = await listToolsPaged();
    return page.tools;
  }

  Future<McpCallResult> callTool(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    if (!_initialized) {
      try {
        await initialize();
      } on Object catch (e) {
        return McpCallResult(ok: false, error: 'MCP 初始化失败：$e');
      }
    }
    try {
      final resp = await _rpc('tools/call', <String, dynamic>{
        'name': name,
        'arguments': arguments,
      });
      if (resp.containsKey('error')) {
        final err = resp['error'];
        final msg = err is Map ? (err['message'] ?? '$err') : '$err';
        return McpCallResult(ok: false, error: msg.toString());
      }
      final result = resp['result'];
      final buf = StringBuffer();
      if (result is Map) {
        final content = result['content'];
        if (content is List) {
          for (final c in content.whereType<Map>()) {
            final type = (c['type'] ?? '').toString();
            if (type == 'text') {
              buf.writeln((c['text'] ?? '').toString());
            } else if (type == 'resource') {
              buf.writeln('[资源] ${c['resource'] ?? ''}');
            }
          }
        }
        if (result['isError'] == true) {
          return McpCallResult(
            ok: false,
            text: buf.toString().trim(),
            error: '工具返回错误',
          );
        }
      }
      return McpCallResult(ok: true, text: buf.toString().trim());
    } on Object catch (e) {
      return McpCallResult(ok: false, error: '$e');
    }
  }

  Future<Map<String, dynamic>> _rpc(
    String method,
    Map<String, dynamic> params,
  ) async {
    final id = ++_rpcId;
    final body = jsonEncode(<String, dynamic>{
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    });
    final http.Response resp;
    try {
      resp = await _client
          .post(Uri.parse(url), headers: _baseHeaders, body: body)
          .timeout(McpHardening.requestTimeout);
    } on Object catch (e) {
      throw StateError('连接 MCP 服务失败：$e');
    }
    final sid =
        resp.headers['mcp-session-id'] ?? resp.headers['Mcp-Session-Id'];
    if (sid != null && sid.isNotEmpty) _sessionId = sid;
    if (resp.statusCode ~/ 100 != 2) {
      throw StateError('HTTP ${resp.statusCode}：${_trim(resp.body)}');
    }

    final decoded = _parseBody(resp.body);
    if (decoded == null) throw StateError('MCP 返回空响应');
    return decoded;
  }

  Future<void> _notify(String method, Map<String, dynamic> params) async {
    final body = jsonEncode(<String, dynamic>{
      'jsonrpc': '2.0',
      'method': method,
      'params': params,
    });
    await _client
        .post(Uri.parse(url), headers: _baseHeaders, body: body)
        .timeout(const Duration(seconds: 10));
  }

  Map<String, dynamic>? _parseBody(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    if (t.startsWith('{') || t.startsWith('[')) {
      final d = jsonDecode(t);
      if (d is Map) return Map<String, dynamic>.from(d);
      if (d is List && d.isNotEmpty && d.first is Map) {
        return Map<String, dynamic>.from(d.first as Map);
      }
      return null;
    }

    Map<String, dynamic>? last;
    for (final line in const LineSplitter().convert(raw)) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      try {
        final d = jsonDecode(payload);
        if (d is Map) last = Map<String, dynamic>.from(d);
      } on Object {}
    }
    return last;
  }

  static String _trim(String s) =>
      s.length > 200 ? '${s.substring(0, 200)}…' : s;

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
