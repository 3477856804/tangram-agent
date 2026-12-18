import 'dart:convert';
import 'dart:typed_data';

enum QrLoginStatus {
  idle,
  waiting,
  scanned,
  confirmed,
  expired,
  needVerify,
  error,
}

extension QrLoginStatusWire on QrLoginStatus {
  String get wire => switch (this) {
    QrLoginStatus.idle => 'idle',
    QrLoginStatus.waiting => 'waiting',
    QrLoginStatus.scanned => 'scanned',
    QrLoginStatus.confirmed => 'confirmed',
    QrLoginStatus.expired => 'expired',
    QrLoginStatus.needVerify => 'need_verify',
    QrLoginStatus.error => 'error',
  };

  bool get isTerminal =>
      this == QrLoginStatus.confirmed ||
      this == QrLoginStatus.expired ||
      this == QrLoginStatus.error;

  static QrLoginStatus parse(Object? v) {
    final s = (v ?? '').toString().trim().toLowerCase();
    return switch (s) {
      'idle' || 'none' || 'init' => QrLoginStatus.idle,
      'waiting' ||
      'pending' ||
      'wait' ||
      'not_logged_in' ||
      'qr_ready' ||
      '408' => QrLoginStatus.waiting,
      'scanned' ||
      'scaned' ||
      'scanned_wait_confirm' ||
      '404' => QrLoginStatus.scanned,
      'confirmed' ||
      'logged_in' ||
      'login_success' ||
      'success' ||
      'ok' ||
      'online' ||
      '405' => QrLoginStatus.confirmed,
      'expired' ||
      'timeout' ||
      'qr_expired' ||
      '403' ||
      '402' => QrLoginStatus.expired,
      'need_verify' ||
      'verify' ||
      'needverify' ||
      'need_authentication' => QrLoginStatus.needVerify,
      'error' || 'failed' || 'failure' || _ => QrLoginStatus.error,
    };
  }
}

String? _firstString(Map<String, dynamic> j, List<String> keys) {
  for (final k in keys) {
    final v = j[k];
    if (v != null && v.toString().trim().isNotEmpty) return v.toString().trim();
  }
  return null;
}

int? _firstInt(Map<String, dynamic> j, List<String> keys) {
  for (final k in keys) {
    final v = j[k];
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) {
      final n = int.tryParse(v.trim());
      if (n != null) return n;
    }
  }
  return null;
}

Uint8List? _decodeImage(Object? raw) {
  if (raw == null) return null;
  String s = raw.toString().trim();
  if (s.isEmpty) return null;
  final comma = s.indexOf(',');
  if (s.startsWith('data:') && comma > 0) s = s.substring(comma + 1);
  try {
    final Uint8List bytes = base64Decode(s.replaceAll(RegExp(r'\s'), ''));
    return bytes.isEmpty ? null : bytes;
  } on Object {
    return null;
  }
}

class QrLoginTicket {
  const QrLoginTicket({
    required this.sessionId,
    required this.connector,
    required this.qrContent,
    this.qrImageBytes,
    this.qrUrl,
    this.expiresIn = 300,
    this.verifyUrl,
  });

  final String sessionId;

  final String connector;

  final String qrContent;

  final Uint8List? qrImageBytes;

  final String? qrUrl;

  final int expiresIn;

  final String? verifyUrl;

  bool get hasRenderableQr => qrContent.isNotEmpty || qrImageBytes != null;

  static QrLoginTicket? fromJson(
    Map<String, dynamic> j, {
    String connector = 'wechat',
  }) {
    final Map<String, dynamic> body = _unwrap(j);

    final String session =
        _firstString(body, <String>[
          'session_id',
          'sessionId',
          'session',
          'wId',
          'wid',
          'uuid',
          'login_id',
          'loginId',
          'state',
          'qr_id',
          'qrId',
        ]) ??
        '';

    String? content = _firstString(body, <String>[
      'qr_content',
      'qrContent',
      'qr_data',
      'qrData',
      'qrcode_content',
      'qr_text',
      'qrText',
      'auth_url',
      'authUrl',
      'qrconnect_url',
      'login_url',
      'loginUrl',
      'qr_code',
      'qrCode',
      'qrcode',
      'content',
      'url',
    ]);
    String? url = _firstString(body, <String>[
      'qr_code_url',
      'qrCodeUrl',
      'qrcode_url',
      'qrcodeUrl',
      'qr_url',
      'qrUrl',
      'image_url',
      'imageUrl',
    ]);

    if ((content == null || content.isEmpty) && url != null) content = url;

    final Uint8List? image = _decodeImage(
      body['qr_image_base64'] ??
          body['qrImageBase64'] ??
          body['qr_image'] ??
          body['qrImage'] ??
          body['qrcode_base64'] ??
          body['image_base64'] ??
          body['image'] ??
          body['qrcodeImage'],
    );

    if ((content == null || content.isEmpty) && image == null) {
      return null;
    }

    final int ttl =
        _firstInt(body, <String>[
          'expires_in',
          'expiresIn',
          'expire',
          'expire_in',
          'ttl',
          'timeout',
          'valid_seconds',
        ]) ??
        300;

    return QrLoginTicket(
      sessionId: session,
      connector: (body['connector'] ?? connector).toString(),
      qrContent: content ?? '',
      qrImageBytes: image,
      qrUrl: url,
      expiresIn: ttl <= 0 ? 300 : ttl,
      verifyUrl: _firstString(body, <String>[
        'verify_url',
        'verifyUrl',
        'verification_url',
      ]),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'session_id': sessionId,
    'connector': connector,
    'qr_content': qrContent,
    'expires_in': expiresIn,
    if (qrUrl != null) 'qr_url': qrUrl,
    if (verifyUrl != null) 'verify_url': verifyUrl,
    if (qrImageBytes != null) 'qr_image_bytes': qrImageBytes!.length,
  };
}

class QrLoginResult {
  const QrLoginResult({
    required this.status,
    this.wsUrl,
    this.guid,
    this.token,
    this.nickname,
    this.verifyUrl,
    this.code,
    this.error,
  });

  final QrLoginStatus status;

  final String? wsUrl;
  final String? guid;
  final String? token;
  final String? nickname;
  final String? verifyUrl;

  final String? code;
  final String? error;

  bool get hasCredentials =>
      status == QrLoginStatus.confirmed &&
      wsUrl != null &&
      wsUrl!.trim().isNotEmpty;

  static QrLoginResult fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> body = _unwrap(j);
    final Object? rawStatus =
        body['status'] ??
        body['state'] ??
        body['login_status'] ??
        body['loginStatus'] ??
        body['wx_errcode'];
    QrLoginStatus st = QrLoginStatusWire.parse(rawStatus);
    final String? err = _firstString(body, <String>['error', 'message', 'msg']);
    final String? reason = _firstString(body, <String>['hint', 'reason']);

    final bool loggedIn =
        body['logged_in'] == true || body['already_logged_in'] == true;
    final bool online = body['online'] == true;
    final String loginState = (body['login_state'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (loggedIn || online) {
      st = QrLoginStatus.confirmed;
    } else if (loginState == 'scanned' || loginState == 'scaned') {
      st = QrLoginStatus.scanned;
    } else if (loginState == 'expired' || loginState == 'timeout') {
      st = QrLoginStatus.expired;
    } else if (loginState == 'waiting_scan' || loginState == 'idle') {
      st = QrLoginStatus.waiting;
    }

    final String? code = _firstString(body, <String>[
      'code',
      'wx_code',
      'wxCode',
    ]);
    final String? ws = _firstString(body, <String>[
      'ws_url',
      'wsUrl',
      'wss_url',
      'websocket_url',
      'wechatWsUrl',
      'gateway_url',
      'gatewayUrl',
      'agent_ws',
    ]);
    final String? problem = err ?? reason;
    if (st != QrLoginStatus.confirmed &&
        (ws != null || code != null) &&
        problem == null) {
      st = QrLoginStatus.confirmed;
    }

    if (err != null && st != QrLoginStatus.confirmed) {
      st = QrLoginStatus.error;
    }

    return QrLoginResult(
      status: st,
      wsUrl: ws,
      guid: _firstString(body, <String>[
        'guid',
        'device_guid',
        'deviceGuid',
        'device_id',
      ]),
      token: _firstString(body, <String>[
        'token',
        'channel_token',
        'openclaw_channel_token',
        'jwt_token',
        'jwtToken',
        'access_token',
      ]),
      nickname: _firstString(body, <String>[
        'nickname',
        'nickName',
        'nick_name',
        'user_name',
        'wcId',
        'bot_id',
      ]),
      verifyUrl: _firstString(body, <String>[
        'verify_url',
        'verifyUrl',
        'verification_url',
      ]),
      code: code,
      error: st == QrLoginStatus.error ? (problem ?? '登录状态异常') : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'status': status.wire,
    if (wsUrl != null) 'ws_url': wsUrl,
    if (guid != null) 'guid': guid,
    if (token != null) 'token': token,
    if (nickname != null) 'nickname': nickname,
    if (verifyUrl != null) 'verify_url': verifyUrl,
    if (code != null) 'code': code,
    if (error != null) 'error': error,
  };
}

Map<String, dynamic> _unwrap(Map<String, dynamic> j) {
  for (final k in <String>['data', 'result', 'payload', 'resp']) {
    final v = j[k];
    if (v is Map) {
      final Map<String, dynamic> inner = Map<String, dynamic>.from(v);
      if (inner.isNotEmpty) return <String, dynamic>{...j, ...inner};
    }
  }
  return j;
}

class QrLoginException implements Exception {
  const QrLoginException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class QrLoginAlreadyLoggedIn implements Exception {
  const QrLoginAlreadyLoggedIn();

  @override
  String toString() => '网关已登录';
}
