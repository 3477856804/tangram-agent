import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class FeishuDirectException implements Exception {
  const FeishuDirectException(this.message, {this.code = ''});
  final String message;
  final String code;

  @override
  String toString() => code.isEmpty ? message : '$code: $message';
}

enum FeishuPollOutcome {
  pending,
  slowDown,
  domainSwitched,
  success,
  accessDenied,
  expired,
  error,
}

class FeishuPollResult {
  const FeishuPollResult(
    this.outcome, {
    this.clientId = '',
    this.clientSecret = '',
    this.userInfo,
    this.error = '',
    this.errorDescription = '',
  });

  final FeishuPollOutcome outcome;
  final String clientId;
  final String clientSecret;
  final Map<String, dynamic>? userInfo;
  final String error;
  final String errorDescription;
}

class FeishuDirectTicket {
  const FeishuDirectTicket({
    required this.deviceCode,
    required this.verificationUrl,
    required this.intervalSeconds,
    required this.expiresIn,
  });

  final String deviceCode;

  final String verificationUrl;
  final int intervalSeconds;
  final int expiresIn;
}

class FeishuDirectFlow {
  FeishuDirectFlow({
    http.Client? client,
    this.source = 'tangram-app',
    this.domain = kAccountsFeishuDomain,
    this.larkDomain = kAccountsLarkDomain,
    this.appName,
    this.appDesc,
    this.addons,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _base = domain;

  static const String kAccountsFeishuDomain = 'https://accounts.feishu.cn';
  static const String kAccountsLarkDomain = 'https://accounts.larksuite.com';
  static const String kOpenApiBase = 'https://open.feishu.cn';
  static const String _endpoint = '/oauth/v1/app/registration';

  final http.Client _client;
  final bool _ownsClient;
  final String source;
  final String domain;
  final String larkDomain;
  final String? appName;
  final String? appDesc;
  final Map<String, dynamic>? addons;
  final Duration timeout;

  String _base;
  bool _disposed = false;

  Future<FeishuDirectTicket> begin() async {
    final Map<String, dynamic> init = await _post(<String, String>{
      'action': 'init',
    });
    final List<String> methods =
        (init['supported_auth_methods'] as List?)
            ?.map((dynamic e) => e.toString())
            .toList() ??
        const <String>[];
    if (!methods.contains('client_secret')) {
      throw const FeishuDirectException(
        '飞书开放平台未提供 client_secret 授权方式，直连不可用',
        code: 'unsupported_auth_method',
      );
    }

    final Map<String, dynamic> begin = await _post(<String, String>{
      'action': 'begin',
      'archetype': 'PersonalAgent',
      'auth_method': 'client_secret',
      'request_user_info': 'open_id',
    });
    final String deviceCode = (begin['device_code'] ?? '').toString();
    final String verification = (begin['verification_uri_complete'] ?? '')
        .toString();
    if (deviceCode.isEmpty ||
        verification.isEmpty ||
        Uri.tryParse(verification)?.hasScheme != true) {
      throw const FeishuDirectException(
        '飞书官方端点未返回真实 device_code / verification_uri_complete，'
        '本应用拒绝伪造二维码',
        code: 'no_verification_uri',
      );
    }
    final int interval = _asInt(begin['interval'], 5);
    final int expiresIn = _asInt(begin['expires_in'], 600);
    return FeishuDirectTicket(
      deviceCode: deviceCode,
      verificationUrl: _buildQrUrl(verification),
      intervalSeconds: interval < 1 ? 5 : interval,
      expiresIn: expiresIn <= 0 ? 600 : expiresIn,
    );
  }

  Future<FeishuPollResult> poll(String deviceCode) async {
    final Map<String, dynamic> j = await _post(<String, String>{
      'action': 'poll',
      'device_code': deviceCode,
    });
    return _handlePollResponse(j);
  }

  FeishuPollResult _handlePollResponse(Map<String, dynamic> data) {
    final String cid = (data['client_id'] ?? '').toString();
    final String secret = (data['client_secret'] ?? '').toString();
    final Map<String, dynamic>? userInfo = data['user_info'] is Map
        ? Map<String, dynamic>.from(data['user_info'] as Map)
        : null;

    if (cid.isNotEmpty && secret.isNotEmpty) {
      return FeishuPollResult(
        FeishuPollOutcome.success,
        clientId: cid,
        clientSecret: secret,
        userInfo: userInfo,
      );
    }

    if (userInfo?['tenant_brand']?.toString().toLowerCase() == 'lark' &&
        _base != larkDomain) {
      _base = larkDomain;
      return FeishuPollResult(
        FeishuPollOutcome.domainSwitched,
        userInfo: userInfo,
      );
    }

    final String error = (data['error'] ?? '').toString();
    final String desc = (data['error_description'] ?? '').toString();
    switch (error) {
      case 'authorization_pending':
        return const FeishuPollResult(FeishuPollOutcome.pending);
      case 'slow_down':
        return const FeishuPollResult(FeishuPollOutcome.slowDown);
      case 'access_denied':
        return FeishuPollResult(
          FeishuPollOutcome.accessDenied,
          error: error,
          errorDescription: desc,
        );
      case 'expired_token':
        return FeishuPollResult(
          FeishuPollOutcome.expired,
          error: error,
          errorDescription: desc,
        );
    }
    return FeishuPollResult(
      FeishuPollOutcome.error,
      error: error.isEmpty ? 'unknown_error' : error,
      errorDescription: desc,
    );
  }

  Future<bool> verifyCredentials(String clientId, String clientSecret) async {
    try {
      final http.Response res = await _client
          .post(
            Uri.parse(
              '$kOpenApiBase/open-apis/auth/v3/tenant_access_token/internal',
            ),
            headers: const <String, String>{
              'Content-Type': 'application/json; charset=utf-8',
            },
            body: jsonEncode(<String, String>{
              'app_id': clientId,
              'app_secret': clientSecret,
            }),
          )
          .timeout(timeout);
      final Object? d = jsonDecode(utf8.decode(res.bodyBytes));
      return d is Map &&
          d['code'] == 0 &&
          (d['tenant_access_token'] ?? '').toString().isNotEmpty;
    } on Object {
      return false;
    }
  }

  String _buildQrUrl(String verificationUriComplete) {
    final Uri u = Uri.parse(verificationUriComplete);
    final Map<String, List<String>> params = Map<String, List<String>>.from(
      u.queryParametersAll,
    );
    params['from'] = const <String>['sdk'];
    params['tp'] = const <String>['sdk'];
    params['source'] = <String>['dart-sdk/$source'];
    final String? name = appName;
    final String? desc = appDesc;
    if (name != null && name.trim().isNotEmpty) {
      params['name'] = <String>[name.trim()];
    }
    if (desc != null && desc.trim().isNotEmpty) {
      params['desc'] = <String>[desc.trim()];
    }
    final Map<String, dynamic>? a = addons;
    if (a != null) params['addons'] = <String>[encodeAddons(a)];
    return u.replace(queryParameters: params).toString();
  }

  static String encodeAddons(Map<String, dynamic> addons) {
    final List<int> compressed = gzip.encode(utf8.encode(jsonEncode(addons)));
    return base64Url.encode(compressed).replaceAll('=', '');
  }

  Future<Map<String, dynamic>> _post(Map<String, String> form) async {
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$_base$_endpoint'),
            headers: const <String, String>{
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: form,
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const FeishuDirectException(
        '连接飞书开放平台超时，拿不到真实验证链接',
        code: 'timeout',
      );
    }

    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(res.bodyBytes));
    } on Object {
      decoded = null;
    }
    if (decoded is! Map) {
      throw FeishuDirectException(
        '飞书开放平台返回 HTTP ${res.statusCode} 且响应不是 JSON，'
        '无法解析设备授权流',
        code: 'bad_response',
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  static int _asInt(Object? v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? fallback;
    return fallback;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_ownsClient) _client.close();
  }
}

class FeishuSendResult {
  const FeishuSendResult({
    required this.ok,
    this.messageId = '',
    this.error = '',
  });
  final bool ok;
  final String messageId;
  final String error;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'ok': ok,
    if (messageId.isNotEmpty) 'message_id': messageId,
    if (error.isNotEmpty) 'error': error,
  };
}

class FeishuBotApi {
  FeishuBotApi({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  static const String kOpenApiBase = 'https://open.feishu.cn';

  Future<String> tenantToken({
    required String appId,
    required String appSecret,
  }) async {
    final http.Response res = await _client
        .post(
          Uri.parse(
            '$kOpenApiBase/open-apis/auth/v3/tenant_access_token/internal',
          ),
          headers: const <String, String>{
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode(<String, String>{
            'app_id': appId,
            'app_secret': appSecret,
          }),
        )
        .timeout(timeout);
    final Object? d = jsonDecode(utf8.decode(res.bodyBytes));
    if (d is! Map) {
      throw FeishuDirectException(
        '取 tenant_access_token 失败：响应不是 JSON',
        code: 'bad_response',
      );
    }
    final String token = (d['tenant_access_token'] ?? '').toString();
    if (d['code'] != 0 || token.isEmpty) {
      throw FeishuDirectException(
        '取 tenant_access_token 失败：${d['msg'] ?? d['code']}',
        code: '${d['code'] ?? ''}',
      );
    }
    return token;
  }

  Future<FeishuSendResult> sendText({
    required String appId,
    required String appSecret,
    required String receiveId,
    required String text,
    String receiveIdType = 'open_id',
  }) async {
    if (receiveId.trim().isEmpty) {
      return const FeishuSendResult(
        ok: false,
        error: '缺少接收方（open_id / chat_id）',
      );
    }
    if (text.trim().isEmpty) {
      return const FeishuSendResult(ok: false, error: '消息内容为空');
    }
    final String token = await tenantToken(appId: appId, appSecret: appSecret);
    final http.Response res = await _client
        .post(
          Uri.parse(
            '$kOpenApiBase/open-apis/im/v1/messages'
            '?receive_id_type=${Uri.encodeQueryComponent(receiveIdType)}',
          ),
          headers: <String, String>{
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode(<String, dynamic>{
            'receive_id': receiveId,
            'msg_type': 'text',
            'content': jsonEncode(<String, String>{'text': text}),
          }),
        )
        .timeout(timeout);
    final Object? decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is! Map) {
      return FeishuSendResult(
        ok: false,
        error: '飞书返回 HTTP ${res.statusCode} 且非 JSON',
      );
    }
    if (decoded['code'] == 0) {
      final dynamic data = decoded['data'];
      final String mid =
          (data is Map ? data['message_id'] : '')?.toString() ?? '';
      return FeishuSendResult(ok: true, messageId: mid);
    }
    return FeishuSendResult(
      ok: false,
      error: '飞书发送失败 code=${decoded['code']}：${decoded['msg'] ?? ''}',
    );
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
