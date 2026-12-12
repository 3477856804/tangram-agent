
import 'dart:async';
import 'dart:io';

import 'pages_repository.dart';

class PagesHttpServer {
  PagesHttpServer(this._pages);

  final PagesRepository _pages;

  HttpServer? _server;

  bool get isRunning => _server != null;

  int? get port => _server?.port;

  String? get baseUrl => isRunning ? 'http://127.0.0.1:$port' : null;

  static final RegExp _idPattern = RegExp(r'^[A-Za-z0-9\-_]+$');

  Future<Map<String, dynamic>> start() async {
    if (_server != null) {
      return <String, dynamic>{
        'ok': true,
        'serving': true,
        'port': _server!.port,
        'base_url': baseUrl,
      };
    }
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    _server = server;
    unawaited(server.forEach(_handle));
    return <String, dynamic>{
      'ok': true,
      'serving': true,
      'port': server.port,
      'base_url': baseUrl,
    };
  }

  Future<void> stop() async {
    final HttpServer? server = _server;
    _server = null;
    if (server != null) await server.close(force: true);
  }

  Future<Map<String, dynamic>> shareUrl(String id) async {
    if (_server == null) {
      return <String, dynamic>{'ok': false, 'error': '分享服务未启动'};
    }
    final Map<String, dynamic> detail = await _pages.get(id);
    if (detail['ok'] != true) return detail;
    final Map<dynamic, dynamic> page = detail['page'] as Map;
    if ('${page['visibility']}' != 'link') {
      return <String, dynamic>{
        'ok': false,
        'error': '该页面未设为链接可见，请先把可见性改为链接可见',
      };
    }
    return <String, dynamic>{
      'ok': true,
      'url': '${baseUrl!}/pages/$id',

      'version': detail['version'],
      'pinned_version': page['pinned_version'],
      'port': _server!.port,
      'base_url': baseUrl,
    };
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.method != 'GET') {
        _respond(request, HttpStatus.methodNotAllowed, '仅支持 GET');
        return;
      }
      final List<String> segments = request.uri.pathSegments;
      if (segments.length < 2 || segments[0] != 'pages') {
        _respond(request, HttpStatus.notFound, '不存在的地址');
        return;
      }
      final String id = segments[1];
      if (!_idPattern.hasMatch(id)) {
        _respond(request, HttpStatus.notFound, '页面不存在');
        return;
      }
      int? version;
      if (segments.length == 3) {
        final RegExpMatch? m =
            RegExp(r'^v(\d+)$').firstMatch(segments[2]);
        if (m == null) {
          _respond(request, HttpStatus.notFound, '不存在的地址');
          return;
        }
        version = int.tryParse(m.group(1) ?? '');
        if (version == null || version < 1) {
          _respond(request, HttpStatus.notFound, '版本不存在');
          return;
        }
      } else if (segments.length > 3) {
        _respond(request, HttpStatus.notFound, '不存在的地址');
        return;
      }
      final Map<String, dynamic> detail =
          await _pages.get(id, version: version);
      if (detail['ok'] != true) {
        _respond(request, HttpStatus.notFound, '${detail['error'] ?? '页面不存在'}');
        return;
      }
      final Map<dynamic, dynamic> page = detail['page'] as Map;
      if ('${page['visibility']}' != 'link') {
        _respond(
          request,
          HttpStatus.forbidden,
          '该页面未设为链接可见',
        );
        return;
      }
      final String html = '${detail['html'] ?? ''}';
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(html);
      await request.response.close();
    } on Object catch (e) {
      _respond(
        request,
        HttpStatus.internalServerError,
        '服务异常：$e',
      );
    }
  }

  void _respond(HttpRequest request, int status, String body) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.text
      ..write(body);
    unawaited(request.response.close());
  }
}
