
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:tangram/harness/login_protocol.dart';

class QrLoginClient {
  QrLoginClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  static const String kGenericLoginPath = '/tga/login/qr';
  static const String kGenericStatusPath = '/tga/login/status';
  static const String kGenericCancelPath = '/tga/login/cancel';

  static const Map<String, List<String>> kPaths = <String, List<String>>{
    'wechat': <String>['/api/login/wechat/qr', '/api/login/wechat/status'],
    'qq': <String>['/api/login/qq/qr', '/api/login/qq/status'],
    'feishu': <String>['/api/login/feishu/qr', '/api/login/feishu/status'],
  };

  static String loginPathFor(String connector, [String? override]) {
    if (override != null && override.trim().isNotEmpty) return override.trim();
    final List<String>? p = kPaths[connector];
    return p != null ? p[0] : kGenericLoginPath;
  }

  static String statusPathFor(String connector, [String? override]) {
    if (override != null && override.trim().isNotEmpty) return override.trim();
    final List<String>? p = kPaths[connector];
    return p != null ? p[1] : kGenericStatusPath;
  }

  static Uri originOf(String gatewayUrl) {
    final Uri? u = Uri.tryParse(gatewayUrl.trim());
    if (u == null || u.host.isEmpty) {
      throw const QrLoginException('网关地址无效：请先填写完整的 ws(s):// 地址');
    }
    final String s = u.scheme.toLowerCase();
    if (s != 'ws' && s != 'wss' && s != 'http' && s != 'https') {
      throw const QrLoginException(
          '网关地址必须使用 ws:// / wss:// / http:// / https://');
    }
    final bool tls = s == 'wss' || s == 'https';
    return Uri(
      scheme: tls ? 'https' : 'http',
      host: u.host,
      port: u.hasPort ? u.port : null,
    );
  }

  Uri _endpoint(
    String gatewayUrl,
    String path,
    Map<String, String> query,
  ) {
    final Uri origin = originOf(gatewayUrl);

    return origin.replace(
      path: path,
      queryParameters: <String, String>{...query, '_': '${DateTime.now().millisecondsSinceEpoch}'},
    );
  }

  Map<String, dynamic> _decodeJson(http.Response res) {
    try {
      final Object? d = jsonDecode(utf8.decode(res.bodyBytes));
      if (d is Map) return Map<String, dynamic>.from(d);
    } on Object {

    }
    throw const QrLoginException('网关返回的不是有效 JSON，无法解析登录响应');
  }

  void _checkHttp(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    String detail = '';
    try {
      final Object? d = jsonDecode(utf8.decode(res.bodyBytes));
      if (d is Map) {
        detail = (d['hint'] ?? d['error'] ?? d['reason'] ?? '').toString();
      }
    } on Object {
      detail = '';
    }
    throw QrLoginException(
      detail.isNotEmpty
          ? '网关 HTTP ${res.statusCode}：$detail'
          : '网关返回 HTTP ${res.statusCode}',
      statusCode: res.statusCode,
    );
  }

  Future<QrLoginTicket> requestQr({
    required String gatewayUrl,
    required String connector,
    String guid = '',
    String token = '',
    String? loginPath,
  }) async {
    final String path = loginPathFor(connector, loginPath);
    final Uri uri = _endpoint(gatewayUrl, path, <String, String>{
      'connector': connector,
      if (guid.isNotEmpty) 'guid': guid,
      if (token.isNotEmpty) 'token': token,
    });
    final http.Response res = await _client.get(uri).timeout(timeout);
    final String ctype = (res.headers['content-type'] ?? '').toLowerCase();

    if (ctype.contains('image/') || _looksLikePng(res.bodyBytes)) {
      if (res.bodyBytes.isEmpty) {
        throw const QrLoginException('网关返回了空的二维码图片');
      }
      return QrLoginTicket(

        sessionId: '',
        connector: connector,
        qrContent: '',
        qrImageBytes: Uint8List.fromList(res.bodyBytes),
        expiresIn: 300,
      );
    }

    _checkHttp(res);
    final Map<String, dynamic> j = _decodeJson(res);

    if (j['already_logged_in'] == true || j['logged_in'] == true) {
      throw const QrLoginAlreadyLoggedIn();
    }
    if (j['ok'] == false) {
      throw QrLoginException(
        (j['hint'] ?? j['error'] ?? j['reason'] ?? '网关拒绝生成二维码')
            .toString(),
      );
    }

    final QrLoginTicket? ticket =
        QrLoginTicket.fromJson(j, connector: connector);
    if (ticket == null || !ticket.hasRenderableQr) {
      throw const QrLoginException(
        '网关未下发二维码内容。二维码必须由网关真实生成，本应用不伪造、'
        '也不会用本地占位码骗你扫。请确认网关已启动并接入微信/QQ 登录服务。',
      );
    }
    return ticket;
  }

  bool _looksLikePng(List<int> b) =>
      b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47;

  Future<QrLoginResult> pollStatus({
    required String gatewayUrl,
    required String sessionId,
    String connector = 'wechat',
    String? statusPath,
  }) async {
    final String path = statusPathFor(connector, statusPath);
    final Uri uri = _endpoint(gatewayUrl, path, <String, String>{
      'connector': connector,
      if (sessionId.isNotEmpty) 'session_id': sessionId,
    });
    final http.Response res = await _client.get(uri).timeout(timeout);
    _checkHttp(res);
    final Map<String, dynamic> j = _decodeJson(res);
    if (j['ok'] == false) {
      return QrLoginResult(
        status: QrLoginStatus.error,
        error: (j['hint'] ?? j['error'] ?? j['reason'] ?? '网关状态查询失败')
            .toString(),
      );
    }
    return QrLoginResult.fromJson(j);
  }

  Future<void> cancel({
    required String gatewayUrl,
    required String sessionId,
    String? cancelPath,
  }) async {
    try {
      final Uri uri = _endpoint(
        gatewayUrl,
        cancelPath?.trim().isNotEmpty == true
            ? cancelPath!.trim()
            : kGenericCancelPath,
        <String, String>{'session_id': sessionId},
      );
      await _client.post(uri).timeout(timeout);
    } on Object {

    }
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
