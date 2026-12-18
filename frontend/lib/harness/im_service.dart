import 'dart:async';
import 'dart:convert';

import 'package:tangram/harness/approval_gate.dart';
import 'package:tangram/harness/core.dart';
import 'package:tangram/harness/feishu_direct.dart';
import 'package:tangram/harness/gateway_discovery.dart';
import 'package:tangram/harness/im_gateway.dart';
import 'package:tangram/harness/ilink_wechat.dart';
import 'package:tangram/harness/login_protocol.dart';
import 'package:tangram/harness/qq_official.dart';
import 'package:tangram/harness/qq_sandbox.dart';
import 'package:tangram/harness/qr_login_client.dart';
import 'package:tangram/harness/store.dart';

const String kDefaultGatewayUrl = String.fromEnvironment('TANGRAM_GATEWAY_URL');

const String kGatewayDocsUrl = String.fromEnvironment(
  'TANGRAM_GATEWAY_DOCS_URL',
  defaultValue: 'https://github.com/3477856804/tangram-agent',
);

class ImAdapterStatus {
  const ImAdapterStatus({
    required this.id,
    required this.name,
    required this.connected,
    required this.state,
    required this.detail,
    this.url = '',
    this.lastError,
    this.inbound = 0,
    this.outbound = 0,
    this.guid = '',
    this.configured = false,
  });

  final String id;
  final String name;
  final bool connected;
  final String state;
  final String detail;
  final String url;
  final String? lastError;
  final int inbound;
  final int outbound;
  final String guid;
  final bool configured;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'connected': connected,
    'state': state,
    'status': detail,
    'detail': detail,
    'url': url,
    if (lastError != null) 'last_error': lastError,
    'inbound': inbound,
    'outbound': outbound,
    'guid': guid,
    'configured': configured,
  };
}

class ImService {
  ImService(
    this.store,
    this.infer, {
    this.onLog,
    QrLoginClient? qrClient,
    this.qqShell,
  }) : _qrClient = qrClient ?? QrLoginClient();

  final HarnessStore store;

  final Future<String> Function(String text) infer;
  final void Function(String line)? onLog;

  final QrLoginClient _qrClient;

  static const String _file = 'im_gateways.json';

  static const String _feishuCredFile = 'feishu_direct.json';

  bool _feishuDirectAuthorized = false;
  String _feishuDirectDetail = '';

  static const String _targetsFile = 'im_targets.json';
  final Map<String, List<Map<String, dynamic>>> _targetBook =
      <String, List<Map<String, dynamic>>>{};

  FeishuBotApi? _feishuApi;

  ApprovalGate? _approvalGate;

  IlinkWeChat? _ilink;
  CancelTokenSource? _ilinkReceive;
  int _ilinkInbound = 0;
  int _ilinkOutbound = 0;
  String _ilinkDetail = '';

  QQOfficial? _qqOfficial;
  int _qqInbound = 0;
  int _qqOutbound = 0;
  String _qqDetail = '';
  bool _qqEventSubscribed = false;

  final QqShellRunner? qqShell;
  QqSandboxController? _qqSandbox;

  static const Map<String, dynamic> kFeishuAppAddons = <String, dynamic>{
    'scopes': <String, dynamic>{
      'tenant': <String>[
        'im:message:send_as_bot',
        'im:message:readonly',
        'im:message.p2p_msg:readonly',
        'im:message.group_at_msg:readonly',
        'im:resource',
        'application:bot.basic_info:read',
      ],
    },
    'events': <String, dynamic>{
      'items': <String, dynamic>{
        'tenant': <String>['im.message.receive_v1'],
      },
    },
    'callbacks': <String, dynamic>{
      'items': <String>['card.action.trigger'],
    },
  };

  static const List<Map<String, String>> kConnectors = <Map<String, String>>[
    <String, String>{
      'id': 'qq',
      'name': 'QQ',
      'detail': '官方机器人（AppID/Secret 直连）/ NapCat 沙箱网关',
    },
    <String, String>{
      'id': 'wechat',
      'name': '微信',
      'detail': 'iLink 直连（腾讯真码）/ AGP 网关',
    },
    <String, String>{'id': 'feishu', 'name': '飞书', 'detail': '扫码一键创建 bot 应用'},
  ];

  final Map<String, ImGateway> _gateways = <String, ImGateway>{};
  final Map<String, Map<String, dynamic>> _configs =
      <String, Map<String, dynamic>>{};

  final Map<String, _LoginSession> _sessions = <String, _LoginSession>{};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    final raw = await store.readJson(_file);
    final list = raw['gateways'];
    if (list is List) {
      for (final dynamic e in list) {
        if (e is Map && e['id'] != null) {
          _configs[e['id'].toString()] = Map<String, dynamic>.from(e);
        }
      }
    }
    final cred = await store.readJson(_feishuCredFile);
    if ((cred['client_id'] ?? '').toString().isNotEmpty &&
        (cred['client_secret'] ?? '').toString().isNotEmpty) {
      _feishuDirectAuthorized = true;
      _feishuDirectDetail = '飞书直连 · 应用已创建，凭据已存本机';
    }

    final ilink = _ilink ??= IlinkWeChat(store);
    await ilink.loadCred();
    if (ilink.hasToken) {
      _ilinkDetail = 'iLink 直连 · 凭据已存本机（weixin_ilink.json）';
      _ensureIlinkReceive();
    }

    final qq = _qqOfficial ??= QQOfficial(store);
    await qq.loadCred();
    if (qq.hasCred) {
      _qqDetail = '官方机器人 · 凭据已存本机（qq_official.json）';
      _subscribeQqEvents();
      unawaited(
        qq.connectGateway().catchError((Object e) {
          onLog?.call('[im] QQ 官方机器人网关恢复失败：$e');
        }),
      );
    }

    final rawTargets = await store.readJson(_targetsFile);
    final dynamic t = rawTargets['targets'];
    if (t is Map) {
      for (final MapEntry<dynamic, dynamic> e in t.entries) {
        final dynamic list = e.value;
        if (list is List) {
          _targetBook[e.key.toString()] = list
              .whereType<Map>()
              .map((Map m) => Map<String, dynamic>.from(m))
              .toList(growable: true);
        }
      }
    }
    _loaded = true;
  }

  void _ensureIlinkReceive() {
    if (_ilinkReceive != null) return;
    final ilink = _ilink;
    if (ilink == null || !ilink.hasToken) return;
    final CancelTokenSource src = CancelTokenSource();
    _ilinkReceive = src;
    unawaited(_ilinkReceiveLoop(src.token));
  }

  Future<void> _ilinkReceiveLoop(CancelToken token) async {
    final IlinkWeChat ilink = _ilink!;
    onLog?.call('[im] 微信 iLink 接收循环已启动（getupdates 长轮询）');
    while (!token.isCancelled && ilink.hasToken) {
      try {
        final List<IlinkInboundMessage> msgs = await ilink.getUpdates();
        for (final IlinkInboundMessage m in msgs) {
          if (token.isCancelled) return;
          if (m.text.trim().isEmpty) continue;
          _ilinkInbound++;
          _rememberTarget('wechat', m.fromUserId, 'user');
          String reply;
          try {
            reply = await infer(m.text);
          } on Object catch (e) {
            reply = '（这条消息处理失败了：$e）';
          }
          try {
            await ilink.sendText(
              m.fromUserId,
              reply,
              contextToken: m.contextToken,
            );
            _ilinkOutbound++;
            _ilinkDetail = 'iLink 直连 · 收 $_ilinkInbound / 发 $_ilinkOutbound';
            onLog?.call('[im] 微信 iLink：已回复 ${m.fromUserId}');
          } on Object catch (e) {
            onLog?.call('[im] 微信 iLink 发送失败：$e');
          }
        }
      } on Object catch (e) {
        onLog?.call('[im] 微信 iLink 接收异常：$e');

        try {
          await Future.any<Object?>(<Future<Object?>>[
            Future<void>.delayed(const Duration(seconds: 3)),
            token.onCancel,
          ]);
        } on Object {
          return;
        }
      }
    }
    onLog?.call('[im] 微信 iLink 接收循环已停止');
  }

  Future<void> _persist() async {
    await store.writeJson(_file, <String, dynamic>{
      'gateways': _configs.values.toList(growable: false),
      'updated_at': DateTime.now().toIso8601String(),
    });
  }

  void _rememberTarget(String connector, String id, String type) {
    final String clean = id.trim();
    if (clean.isEmpty) return;
    final List<Map<String, dynamic>> list = _targetBook.putIfAbsent(
      connector,
      () => <Map<String, dynamic>>[],
    );
    list.removeWhere((Map<String, dynamic> e) => e['id'] == clean);
    list.insert(0, <String, dynamic>{
      'id': clean,
      'type': type,
      'at': DateTime.now().toIso8601String(),
    });
    if (list.length > 20) list.removeRange(20, list.length);
    unawaited(
      store.writeJson(_targetsFile, <String, dynamic>{
        'targets': _targetBook,
        'updated_at': DateTime.now().toIso8601String(),
      }),
    );
  }

  Future<Map<String, dynamic>> _sendProactive(Map<String, dynamic> p) async {
    final String text = (p['text'] ?? p['message'] ?? '').toString().trim();
    if (text.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '消息内容为空'};
    }
    final String connector = (p['connector'] ?? p['channel'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final String to = (p['to'] ?? p['target'] ?? '').toString().trim();
    final String scope = (p['scope'] ?? '').toString().trim();

    Future<Map<String, dynamic>> viaWechat() async {
      final IlinkWeChat ilink = _ilink ??= IlinkWeChat(store);
      await ilink.loadCred();
      if (!ilink.hasToken) {
        throw StateError('微信 iLink 尚未完成扫码登录（本机无凭据）');
      }
      if (to.isEmpty) {
        throw StateError(
          '微信发送需要 to_user_id：可在「更多通信」先收到对方一条消息，'
          '或在目标簿里选一个真实会话',
        );
      }
      await ilink.sendText(to, text);
      return <String, dynamic>{
        'ok': true,
        'connector': 'wechat',
        'to': to,
        'via': 'ilink',
      };
    }

    Future<Map<String, dynamic>> viaQq() async {
      final QQOfficial qq = _qqOfficial ??= QQOfficial(store);
      await qq.loadCred();
      if (!qq.hasCred) {
        throw StateError('QQ 官方机器人未配置 AppID/AppSecret');
      }
      if (to.isEmpty) {
        throw StateError('QQ 发送需要 openid 或 group_openid');
      }
      await qq.sendProactive(
        scope: scope.isEmpty ? 'users' : scope,
        targetId: to,
        text: text,
        msgId: (p['msg_id'] ?? '').toString(),
      );
      return <String, dynamic>{
        'ok': true,
        'connector': 'qq',
        'to': to,
        'via': 'qq-official',
      };
    }

    Future<Map<String, dynamic>> viaFeishu() async {
      final raw = await store.readJson(_feishuCredFile);
      final String appId = (raw['client_id'] ?? '').toString();
      final String secret = (raw['client_secret'] ?? '').toString();
      if (appId.isEmpty || secret.isEmpty) {
        throw StateError('飞书应用尚未授权（本机无 client_id/client_secret）');
      }
      if (to.isEmpty) {
        throw StateError('飞书发送需要 open_id 或 chat_id');
      }
      final FeishuBotApi api = _feishuApi ??= FeishuBotApi();
      final FeishuSendResult r = await api.sendText(
        appId: appId,
        appSecret: secret,
        receiveId: to,
        receiveIdType: scope.isEmpty ? 'open_id' : scope,
        text: text,
      );
      if (!r.ok) throw StateError(r.error);
      return <String, dynamic>{
        'ok': true,
        'connector': 'feishu',
        'to': to,
        'via': 'feishu-bot',
        'message_id': r.messageId,
      };
    }

    final Map<String, Future<Map<String, dynamic>> Function()> senders =
        <String, Future<Map<String, dynamic>> Function()>{
          'wechat': viaWechat,
          'qq': viaQq,
          'feishu': viaFeishu,
        };
    final List<String> order = connector.isEmpty
        ? <String>['wechat', 'qq', 'feishu']
        : <String>[connector];
    final List<Map<String, dynamic>> results = <Map<String, dynamic>>[];
    for (final String id in order) {
      final Future<Map<String, dynamic>> Function()? fn = senders[id];
      if (fn == null) {
        return <String, dynamic>{
          'ok': false,
          'error': '未知渠道：$connector（支持 qq / wechat / feishu）',
          'results': results,
        };
      }

      if (to.isNotEmpty) {
        final ApprovalGate gate = _approvalGate ??= ApprovalGate(store.root);
        final String level = await gate.decide(
          ApprovalGate.categoryOutbound,
          key: id,
        );
        if (level == ApprovalGate.levelDeny) {
          results.add(<String, dynamic>{
            'ok': false,
            'connector': id,
            'error': 'approval-deny:$id（主动发送被审批策略拒绝）',
          });
          continue;
        }
        if (level == ApprovalGate.levelAsk) {
          final bool approved = await gate.consumeApproval(
            ApprovalGate.categoryOutbound,
            key: id,
            subject: to,
          );
          if (!approved) {
            final Map<String, dynamic> entry = await gate.requestApproval(
              category: ApprovalGate.categoryOutbound,
              key: id,
              subject: to,
              detail: '主动发送 $id',
            );
            results.add(<String, dynamic>{
              'ok': false,
              'connector': id,
              'error': 'needs-approval:${entry['id']}',
            });
            continue;
          }
        }
      }
      try {
        results.add(await fn());
      } on Object catch (e) {
        results.add(<String, dynamic>{
          'ok': false,
          'connector': id,
          'error': '$e'.replaceFirst('Bad state: ', ''),
        });
      }
    }
    final bool sent = results.any((Map<String, dynamic> r) => r['ok'] == true);
    return <String, dynamic>{
      'ok': sent,
      'sent': sent,
      'results': results,
      if (!sent)
        'error': results
            .map((Map<String, dynamic> r) => (r['error'] ?? '').toString())
            .where((String s) => s.isNotEmpty)
            .join('；'),
    };
  }

  Map<String, dynamic> _configOf(String id) =>
      _configs[id] ?? <String, dynamic>{'id': id};

  ImGatewayConfig _gatewayConfig(String id, [Map<String, dynamic>? override]) {
    final c = <String, dynamic>{..._configOf(id), ...?override};
    return ImGatewayConfig(
      url: (c['url'] ?? '').toString(),
      guid: (c['guid'] ?? '').toString(),
      userId: (c['user_id'] ?? c['userId'] ?? '').toString(),
      token: (c['token'] ?? '').toString(),
      connector: id,
    );
  }

  Future<Map<String, dynamic>> handle(
    String action,
    Map<String, dynamic> p,
  ) async {
    await load();
    switch (action) {
      case 'list_adapters':
      case 'list':
      case 'status':
        return <String, dynamic>{
          'ok': true,
          'adapters': adapters()
              .map((ImAdapterStatus a) => a.toJson())
              .toList(),
        };
      case 'configure':
        return _configure(p);
      case 'connect':
        return await _connect(p);
      case 'disconnect':
        return await _disconnect(p);

      case 'login_qr':
      case 'qr_session':
        return await _startLogin(p);
      case 'login_status':
        return _loginStatus(p);
      case 'login_cancel':
        return await _cancelLogin(p);

      case 'qq_official_save':
        return await _qqOfficialSave(p);
      case 'qq_official_status':
        return _qqOfficialStatus();
      case 'qq_official_disconnect':
        return await _qqOfficialDisconnect();

      case 'qq_sandbox_start':
        return await _qqSandboxStart();
      case 'qq_sandbox_status':
        return _qqSandboxStatus();
      case 'qq_sandbox_cancel':
        return await _qqSandboxCancel();

      case 'send':
      case 'send_message':
        return await _sendProactive(p);
      case 'send_targets':
      case 'targets':
        return <String, dynamic>{'ok': true, 'targets': _targetBook};
      case 'get_config':
        final id = _id(p);
        return <String, dynamic>{
          'ok': true,
          'config': <String, dynamic>{
            'id': id,
            'url': (_configOf(id)['url'] ?? '').toString(),
            'guid': (_configOf(id)['guid'] ?? '').toString(),
            'user_id': (_configOf(id)['user_id'] ?? '').toString(),
            'token': (_configOf(id)['token'] ?? '').toString(),
          },
        };
      default:
        return <String, dynamic>{
          'ok': false,
          'error': '未知 im_event 动作：$action',
        };
    }
  }

  String _id(Map<String, dynamic> p) =>
      (p['connector'] ?? p['id'] ?? 'wechat').toString();

  Future<Map<String, dynamic>> _configure(Map<String, dynamic> p) async {
    final id = _id(p);
    final c = <String, dynamic>{..._configOf(id), 'id': id};
    for (final key in <String>[
      'url',
      'guid',
      'user_id',
      'token',

      'login_path',
      'status_path',
      'cancel_path',
    ]) {
      if (p.containsKey(key)) c[key] = (p[key] ?? '').toString();
    }
    _configs[id] = c;
    await _persist();
    onLog?.call('[im] 已保存 $id 网关配置');
    return <String, dynamic>{
      'ok': true,
      'config': c,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Future<Map<String, dynamic>> _connect(Map<String, dynamic> p) async {
    final id = _id(p);

    if (p.containsKey('url')) {
      await _configure(p);
    }
    final cfg = _gatewayConfig(id, p);
    if (cfg.url.trim().isEmpty) {
      return <String, dynamic>{
        'ok': false,
        'error':
            '未配置 $id 登录凭据：请先点「连接」扫码授权，'
            '本应用不会伪造连接状态。',
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }

    final old = _gateways.remove(id);
    if (old != null) await old.dispose();

    final gw = ImGateway(
      cfg,
      onPromptText: (InboundPrompt prompt) async {
        _rememberTarget(id, prompt.userId, 'user');
        return infer(prompt.prompt.text);
      },
      onLog: onLog,
    );
    _gateways[id] = gw;
    try {
      await gw.connect();
    } on Object catch (e) {
      return <String, dynamic>{
        'ok': false,
        'error': '$e',
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }
    final a = adapterOf(id);
    return <String, dynamic>{
      'ok': true,
      'connected': a.connected,
      'state': a.state,
      'adapter': a.toJson(),
      'adapters': adapters().map((ImAdapterStatus x) => x.toJson()).toList(),
      if (!a.connected && a.lastError != null) 'error': a.lastError,
    };
  }

  Future<Map<String, dynamic>> _disconnect(Map<String, dynamic> p) async {
    final id = _id(p);
    final gw = _gateways.remove(id);
    if (gw != null) await gw.dispose();
    return <String, dynamic>{
      'ok': true,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Future<Map<String, dynamic>> _startLogin(Map<String, dynamic> p) async {
    final String id = _id(p);
    String url = (p['url'] ?? _configOf(id)['url'] ?? '').toString().trim();

    if (id == 'wechat' && url.isEmpty) {
      final Map<String, dynamic>? direct = await _startWechatIlinkDirect();
      if (direct != null) return direct;
      onLog?.call('[im] 微信 iLink 直连不可用，回退网关流程');
    }

    if (id == 'feishu' && url.isEmpty) {
      final Map<String, dynamic>? direct = await _startFeishuDirect();
      if (direct != null) return direct;
      onLog?.call('[im] 飞书直连不可用，回退网关流程');
    }

    bool discovered = false;
    if (url.isEmpty) {
      final String? found = await GatewayDiscovery.discover();
      if (found != null && found.isNotEmpty) {
        url = found;
        discovered = true;
        onLog?.call('[im] 局域网发现网关：$url');
      }
    }
    if (url.isEmpty) {
      final bool feishu = id == 'feishu';
      return <String, dynamic>{
        'ok': true,
        'guide': true,
        'need_gateway': true,
        'connector': id,
        'qr_content': kGatewayDocsUrl,
        'guide_text': feishu
            ? '飞书直连暂时不可用（连不上官方 accounts.feishu.cn），网关侧'
                  '登录也未发现。扫码查看网关部署说明'
                  '（电脑运行 `python3 -m im.serve --port 50432`），'
                  '或在下方填写网关地址后重试'
            : '微信/QQ 登录码需由本地网关（iLink/NapCat）向腾讯换取，'
                  '当前未发现同一局域网内的网关。扫码查看网关部署说明'
                  '（电脑运行 `python3 -m im.serve --port 50432`），'
                  '或在「网络设置」/下方填写网关地址后重试。'
                  '本应用绝不伪造登录二维码。',
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }

    if (discovered || p.containsKey('url')) {
      await _configure(<String, dynamic>{'connector': id, 'url': url});
    }

    await _cancelLogin(<String, dynamic>{'connector': id});

    final Map<String, dynamic> cfg = _configOf(id);
    try {
      final QrLoginTicket ticket = await _qrClient.requestQr(
        gatewayUrl: url,
        connector: id,
        guid: (cfg['guid'] ?? '').toString(),
        token: (cfg['token'] ?? '').toString(),
        loginPath: cfg['login_path']?.toString(),
      );
      final CancelTokenSource source = CancelTokenSource();
      final _LoginSession session = _LoginSession(
        ticket: ticket,
        cancelSource: source,
        connector: id,
      );
      _sessions[id] = session;
      onLog?.call(
        '[im] 已获取 $id 登录二维码（会话 ${ticket.sessionId}，'
        '${ticket.expiresIn}s 有效），开始轮询网关',
      );

      unawaited(_pollLoop(session, url, cfg['status_path']?.toString()));
      return <String, dynamic>{
        'ok': true,
        'active': true,
        'session_id': ticket.sessionId,
        'connector': id,
        'status': QrLoginStatus.waiting.wire,
        'qr_content': ticket.qrContent,
        if (ticket.qrUrl != null) 'qr_url': ticket.qrUrl,
        if (ticket.qrImageBytes != null)
          'qr_image_base64': base64Encode(ticket.qrImageBytes!),
        'expires_in': ticket.expiresIn,
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    } on QrLoginAlreadyLoggedIn {
      try {
        final QrLoginResult r = await _qrClient.pollStatus(
          gatewayUrl: url,
          sessionId: '',
          connector: id,
          statusPath: cfg['status_path']?.toString(),
        );
        final _LoginSession session = _LoginSession(
          ticket: QrLoginTicket(
            sessionId: '',
            connector: id,
            qrContent: '',
            expiresIn: 300,
          ),
          cancelSource: CancelTokenSource(),
          connector: id,
        );
        session.result = r;
        await _onConfirmed(session);
        onLog?.call(
          '[im] $id 网关已有登录态，状态=${r.status.wire}，'
          '已连接=${session.autoConnected}',
        );
        return <String, dynamic>{
          'ok': true,
          'active': true,
          'already_logged_in': true,
          'status': r.status.wire,
          'connected': adapterOf(id).connected,
          'auto_connected': session.autoConnected,
          'adapters': adapters()
              .map((ImAdapterStatus a) => a.toJson())
              .toList(),
        };
      } on Object catch (e) {
        return <String, dynamic>{
          'ok': false,
          'error': '读取网关登录状态失败：$e',
          'adapters': adapters()
              .map((ImAdapterStatus a) => a.toJson())
              .toList(),
        };
      }
    } on QrLoginException catch (e) {
      onLog?.call('[im] $id 二维码获取失败：${e.message}');
      return <String, dynamic>{
        'ok': false,
        'error': e.message,
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    } on Object catch (e) {
      onLog?.call('[im] $id 二维码请求异常：$e');
      return <String, dynamic>{
        'ok': false,
        'error': '无法从网关获取二维码：$e。请确认网关已部署并接入微信/QQ 登录服务。',
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }
  }

  Future<Map<String, dynamic>?> _startWechatIlinkDirect() async {
    const String id = 'wechat';
    final IlinkWeChat ilink = _ilink ??= IlinkWeChat(store);
    await ilink.loadCred();
    if (ilink.hasToken) {
      _ensureIlinkReceive();
      return <String, dynamic>{
        'ok': true,
        'active': true,
        'direct': 'ilink',
        'already_logged_in': true,
        'connector': id,
        'status': QrLoginStatus.confirmed.wire,
        'connected': adapterOf(id).connected,
        'detail': _ilinkDetail.isNotEmpty ? _ilinkDetail : 'iLink 直连 · 凭据已存本机',
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }
    final IlinkQrTicket qr;
    try {
      qr = await ilink.fetchQr();
    } on Object catch (e) {
      onLog?.call('[im] 微信 iLink 取码失败：$e');
      return null;
    }
    await _cancelLogin(<String, dynamic>{'connector': id});
    final _LoginSession session = _LoginSession(
      ticket: QrLoginTicket(
        sessionId: qr.qrcode,
        connector: id,
        qrContent: qr.scanContent,
        expiresIn: qr.expiresIn,
      ),
      cancelSource: CancelTokenSource(),
      connector: id,
    )..directKind = 'ilink';
    _sessions[id] = session;
    onLog?.call('[im] 微信 iLink 真码已下发（${qr.expiresIn}s 有效），开始轮询');
    unawaited(_pollIlinkDirect(session, ilink));
    return <String, dynamic>{
      'ok': true,
      'active': true,
      'direct': 'ilink',
      'session_id': qr.qrcode,
      'connector': id,
      'status': QrLoginStatus.waiting.wire,
      'qr_content': qr.scanContent,
      'expires_in': qr.expiresIn,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Future<void> _pollIlinkDirect(_LoginSession s, IlinkWeChat ilink) async {
    final CancelToken token = s.cancelSource.token;
    final DateTime deadline = DateTime.now().add(
      Duration(seconds: s.ticket.expiresIn),
    );
    while (!token.isCancelled) {
      await Future.any<Object?>(<Future<Object?>>[
        Future<void>.delayed(const Duration(seconds: 2)),
        token.onCancel,
      ]);
      if (token.isCancelled) return;
      if (DateTime.now().isAfter(deadline)) {
        s.result = const QrLoginResult(
          status: QrLoginStatus.expired,
          error: '腾讯 iLink 真码 5 分钟已到期，点「要新码」重新取一张',
        );
        onLog?.call('[im] wechat iLink 二维码过期');
        return;
      }
      final IlinkPollResult r = await ilink.pollQrStatus(s.ticket.sessionId);
      switch (r.status) {
        case 'confirmed':
          s.result = const QrLoginResult(status: QrLoginStatus.confirmed);
          _ilinkDetail = 'iLink 直连 · 扫码确认，凭据已落盘';
          _ensureIlinkReceive();
          onLog?.call('[im] wechat iLink 扫码确认（bot ${ilink.botId}）');
          return;
        case 'scaned':
        case 'scanned':
          s.result = const QrLoginResult(status: QrLoginStatus.scanned);
        case 'expired':
          s.result = const QrLoginResult(
            status: QrLoginStatus.expired,
            error: '二维码已在微信侧过期，点「要新码」重新获取',
          );
          return;
        default:
          s.result = const QrLoginResult(status: QrLoginStatus.waiting);
          if (r.error.isNotEmpty) s.pollError = r.error;
      }
    }
  }

  Future<Map<String, dynamic>> _qqOfficialSave(Map<String, dynamic> p) async {
    final qq = _qqOfficial ??= QQOfficial(store);
    await qq.loadCred();
    final String appId = (p['app_id'] ?? '').toString().trim();
    final String secret = (p['client_secret'] ?? '').toString().trim();
    if (appId.isEmpty || secret.isEmpty) {
      return <String, dynamic>{
        'ok': false,
        'error':
            'AppID 与 AppSecret 均不能为空（QQ 开放平台 q.qq.com 机器人'
            '「开发设置」页可查）',
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }
    qq.appId = appId;
    qq.clientSecret = secret;
    qq.sandbox = p['sandbox'] == true;
    final String token;
    try {
      token = await qq.fetchAccessToken();
    } on Object catch (e) {
      onLog?.call('[im] QQ 官方机器人 token 验证失败：$e');
      return <String, dynamic>{
        'ok': false,
        'error': '$e',
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }
    final int expiresIn =
        (qq.expiresAt - DateTime.now().millisecondsSinceEpoch / 1000).round();
    _subscribeQqEvents();
    String gatewayError = '';
    bool gatewayReady = false;
    try {
      await qq.connectGateway();
      gatewayReady = qq.gatewayReady;
    } on Object catch (e) {
      gatewayError = '$e';
    }
    _qqDetail = gatewayReady
        ? '官方机器人 · 网关已连接（READY）'
        : '官方机器人 · token 已验证，网关未连接'
              '${gatewayError.isNotEmpty ? '（$gatewayError）' : ''}';
    onLog?.call(
      '[im] QQ 官方机器人：token 已验证'
      '（${token.length > 6 ? token.substring(0, 6) : token}…，'
      '${expiresIn}s 有效），'
      '网关${gatewayReady ? '已连接' : '未连接：$gatewayError'}',
    );
    return <String, dynamic>{
      'ok': true,
      'connected': true,
      'token_expires_in': expiresIn,
      'gateway_ready': gatewayReady,
      'gateway_error': gatewayError,
      'detail': _qqDetail,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Map<String, dynamic> _qqOfficialStatus() {
    final qq = _qqOfficial;
    return <String, dynamic>{
      'ok': true,
      'status': qq?.status() ?? <String, dynamic>{'has_cred': false},
      'detail': _qqDetail,
      'inbound': _qqInbound,
      'outbound': _qqOutbound,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Future<Map<String, dynamic>> _qqOfficialDisconnect() async {
    final qq = _qqOfficial;
    if (qq != null) await qq.disconnectGateway();
    _qqDetail = qq != null && qq.hasCred ? '官方机器人 · 凭据已存本机，网关已手动断开' : '';
    return <String, dynamic>{
      'ok': true,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Future<Map<String, dynamic>> _qqSandboxStart() async {
    if (qqShell == null) {
      return <String, dynamic>{
        'ok': false,
        'error': '沙箱 shell 未就绪（后端未提供真实执行环境），无法运行 dsh-qqbot。',
      };
    }
    _qqSandbox ??= QqSandboxController(
      runner: qqShell!,
      profileDir: store.sub('sandbox'),
    )..onLog = onLog;
    return await _qqSandbox!.start();
  }

  Map<String, dynamic> _qqSandboxStatus() {
    if (_qqSandbox == null) {
      return <String, dynamic>{'active': false, 'status': 'idle'};
    }
    return _qqSandbox!.poll();
  }

  Future<Map<String, dynamic>> _qqSandboxCancel() async {
    await _qqSandbox?.cancel();
    return <String, dynamic>{
      'ok': true,
      'active': false,
      'status': 'idle',
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  void _subscribeQqEvents() {
    if (_qqEventSubscribed) return;
    final qq = _qqOfficial;
    if (qq == null) return;
    _qqEventSubscribed = true;
    qq.onEvent.listen((QqInboundMessage m) => unawaited(_onQqInbound(m)));
  }

  Future<void> _onQqInbound(QqInboundMessage m) async {
    if (m.text.trim().isEmpty) return;
    _qqInbound++;
    _rememberTarget('qq', m.targetId, m.scope == 'groups' ? 'group' : 'user');
    String reply;
    try {
      reply = await infer(m.text);
    } on Object catch (e) {
      reply = '（这条消息处理失败了：$e）';
    }
    final qq = _qqOfficial;
    if (qq == null) return;
    try {
      await qq.replyText(
        scope: m.scope,
        targetId: m.targetId,
        text: reply,
        msgId: m.msgId,
      );
      _qqOutbound++;
      _qqDetail = '官方机器人 · 收 $_qqInbound / 发 $_qqOutbound';
      onLog?.call('[im] QQ 官方机器人：已回复 ${m.scope}:${m.targetId}');
    } on Object catch (e) {
      onLog?.call('[im] QQ 官方机器人发送失败：$e');
    }
  }

  Future<Map<String, dynamic>?> _startFeishuDirect() async {
    const String id = 'feishu';
    if (_feishuDirectAuthorized && !_sessions.containsKey(id)) {
      return <String, dynamic>{
        'ok': true,
        'active': true,
        'direct': 'feishu',
        'already_logged_in': true,
        'connector': id,
        'status': QrLoginStatus.confirmed.wire,
        'connected': adapterOf(id).connected,
        'detail': _feishuDirectDetail,
        'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
      };
    }

    final FeishuDirectFlow flow = FeishuDirectFlow(
      source: 'tangram-app',
      appName: 'TGA 助手',
      appDesc: '由 Tangram Agent 扫码创建，权限与事件已自动预置',
      addons: kFeishuAppAddons,
    );
    final FeishuDirectTicket ticket;
    try {
      ticket = await flow.begin();
    } on Object catch (e) {
      onLog?.call('[im] 飞书直连发起失败：$e');
      flow.dispose();
      return null;
    }

    await _cancelLogin(<String, dynamic>{'connector': id});
    final _LoginSession session =
        _LoginSession(
            ticket: QrLoginTicket(
              sessionId:
                  'feishu-direct-${DateTime.now().millisecondsSinceEpoch}',
              connector: id,
              qrContent: ticket.verificationUrl,
              expiresIn: ticket.expiresIn,
            ),
            cancelSource: CancelTokenSource(),
            connector: id,
          )
          ..directFlow = flow
          ..deviceCode = ticket.deviceCode
          ..pollInterval = ticket.intervalSeconds;
    _sessions[id] = session;
    onLog?.call(
      '[im] 飞书直连：已拿到官方验证 URL（会话 ${session.ticket.sessionId}，'
      '${ticket.expiresIn}s 有效），开始轮询 accounts.feishu.cn',
    );
    unawaited(_pollFeishuDirect(session));
    return <String, dynamic>{
      'ok': true,
      'active': true,
      'direct': 'feishu',
      'session_id': session.ticket.sessionId,
      'connector': id,
      'status': QrLoginStatus.waiting.wire,
      'qr_content': ticket.verificationUrl,
      'expires_in': ticket.expiresIn,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Future<void> _pollFeishuDirect(_LoginSession s) async {
    final CancelToken token = s.cancelSource.token;
    final FeishuDirectFlow flow = s.directFlow!;
    final String deviceCode = s.deviceCode!;
    int interval = s.pollInterval;
    final DateTime deadline = DateTime.now().add(
      Duration(seconds: s.ticket.expiresIn),
    );
    int failures = 0;
    while (!token.isCancelled) {
      await Future.any<Object?>(<Future<Object?>>[
        Future<void>.delayed(Duration(seconds: interval)),
        token.onCancel,
      ]);
      if (token.isCancelled) {
        flow.dispose();
        return;
      }
      if (DateTime.now().isAfter(deadline)) {
        s.result = const QrLoginResult(
          status: QrLoginStatus.expired,
          error: '飞书设备码已过期，请点「要新码」重新获取',
        );
        onLog?.call('[im] feishu 直连设备码过期');
        flow.dispose();
        return;
      }
      try {
        final FeishuPollResult r = await flow.poll(deviceCode);
        failures = 0;
        switch (r.outcome) {
          case FeishuPollOutcome.pending:
            break;
          case FeishuPollOutcome.slowDown:
            interval += 5;
            onLog?.call('[im] feishu 直连轮询被限速，间隔调整为 ${interval}s');
          case FeishuPollOutcome.domainSwitched:
            onLog?.call(
              '[im] feishu 直连：检测到 Lark 国际版租户，'
              '已切换 accounts.larksuite.com 继续轮询',
            );
          case FeishuPollOutcome.success:
            await _onFeishuDirectConfirmed(s, r);
            flow.dispose();
            return;
          case FeishuPollOutcome.accessDenied:
            s.result = const QrLoginResult(
              status: QrLoginStatus.error,
              error: '飞书侧已拒绝授权（access_denied），请重新发起',
            );
            flow.dispose();
            return;
          case FeishuPollOutcome.expired:
            s.result = const QrLoginResult(
              status: QrLoginStatus.expired,
              error: '飞书设备码已过期，请点「要新码」重新获取',
            );
            flow.dispose();
            return;
          case FeishuPollOutcome.error:
            s.result = QrLoginResult(
              status: QrLoginStatus.error,
              error:
                  '飞书授权失败：'
                  '${(r.errorDescription.isNotEmpty ? r.errorDescription : r.error)}',
            );
            flow.dispose();
            return;
        }
      } on Object catch (e) {
        failures++;
        s.pollError = '$e';
        onLog?.call('[im] feishu 直连轮询失败($failures)：$e');
        if (failures >= 3) {
          s.result = QrLoginResult(
            status: QrLoginStatus.error,
            error: '飞书授权状态查询连续失败：$e',
          );
          flow.dispose();
          return;
        }
      }
    }
    flow.dispose();
  }

  Future<void> _onFeishuDirectConfirmed(
    _LoginSession s,
    FeishuPollResult r,
  ) async {
    await store.writeJson(_feishuCredFile, <String, dynamic>{
      'client_id': r.clientId,
      'client_secret': r.clientSecret,
      'saved_at': DateTime.now().toIso8601String(),
    });
    _feishuDirectAuthorized = true;
    s.result = const QrLoginResult(status: QrLoginStatus.confirmed);
    final bool verified = await s.directFlow!.verifyCredentials(
      r.clientId,
      r.clientSecret,
    );
    _feishuDirectDetail = verified
        ? '飞书直连 · 应用已创建，凭据经官方端点验证可用'
        : '飞书直连 · 应用已创建，凭据已存本机（验证请求暂未成功）';
    onLog?.call('[im] feishu 直连确认：${verified ? '凭据已验证' : '凭据已落盘，验证未完成'}');
  }

  Map<String, dynamic> _loginStatus(Map<String, dynamic> p) {
    final String id = _id(p);
    final _LoginSession? s = _sessions[id];
    final List<Map<String, dynamic>> list = adapters()
        .map((ImAdapterStatus a) => a.toJson())
        .toList();
    if (s == null) {
      return <String, dynamic>{
        'ok': true,
        'active': false,
        'status': QrLoginStatus.idle.wire,
        'connected': adapterOf(id).connected,
        'adapters': list,
      };
    }
    return <String, dynamic>{
      'ok': true,
      'active': true,
      'session_id': s.ticket.sessionId,
      'connector': id,
      'expires_in': s.ticket.expiresIn,
      'qr_content': s.ticket.qrContent,
      if (s.ticket.qrUrl != null) 'qr_url': s.ticket.qrUrl,
      if (s.ticket.qrImageBytes != null)
        'qr_image_base64': base64Encode(s.ticket.qrImageBytes!),
      ...s.result.toJson(),
      if (s.pollError != null) 'poll_error': s.pollError,
      'auto_connected': s.autoConnected,
      'connected': adapterOf(id).connected,
      'adapters': list,
    };
  }

  Future<Map<String, dynamic>> _cancelLogin(Map<String, dynamic> p) async {
    final String id = _id(p);
    final _LoginSession? s = _sessions.remove(id);
    if (s != null) {
      s.cancelSource.cancel('user_cancel');
      if (s.directFlow != null || s.directKind == 'ilink') {
        s.directFlow?.dispose();
      } else {
        final String url = (_configOf(id)['url'] ?? '').toString();
        if (url.isNotEmpty) {
          await _qrClient.cancel(
            gatewayUrl: url,
            sessionId: s.ticket.sessionId,
            cancelPath: _configOf(id)['cancel_path']?.toString(),
          );
        }
      }
    }
    return <String, dynamic>{
      'ok': true,
      'active': false,
      'status': QrLoginStatus.idle.wire,
      'adapters': adapters().map((ImAdapterStatus a) => a.toJson()).toList(),
    };
  }

  Future<void> _pollLoop(
    _LoginSession s,
    String gatewayUrl,
    String? statusPath,
  ) async {
    final CancelToken token = s.cancelSource.token;
    final DateTime deadline = DateTime.now().add(
      Duration(seconds: s.ticket.expiresIn),
    );
    int failures = 0;
    while (!token.isCancelled) {
      await Future.any<Object?>(<Future<Object?>>[
        Future<void>.delayed(const Duration(seconds: 2)),
        token.onCancel,
      ]);
      if (token.isCancelled) return;
      if (DateTime.now().isAfter(deadline)) {
        s.result = const QrLoginResult(
          status: QrLoginStatus.expired,
          error: '二维码已过期，请点「要新码」重新获取',
        );
        onLog?.call('[im] ${s.connector} 登录二维码过期');
        return;
      }
      try {
        final QrLoginResult r = await _qrClient.pollStatus(
          gatewayUrl: gatewayUrl,
          sessionId: s.ticket.sessionId,
          connector: s.connector,
          statusPath: statusPath,
        );
        failures = 0;
        s.result = r;
        if (r.status.isTerminal) {
          if (r.status == QrLoginStatus.confirmed) {
            await _onConfirmed(s);
          } else {
            onLog?.call('[im] ${s.connector} 登录结束：${r.status.wire}');
          }
          return;
        }
      } on Object catch (e) {
        failures++;
        s.pollError = '$e';
        onLog?.call('[im] ${s.connector} 状态轮询失败($failures)：$e');
        if (failures >= 3) {
          s.result = QrLoginResult(
            status: QrLoginStatus.error,
            error: '网关状态查询连续失败：$e',
          );
          return;
        }
      }
    }
  }

  Future<void> _onConfirmed(_LoginSession s) async {
    final QrLoginResult r = s.result;
    final String id = s.connector;
    final Map<String, dynamic> c = <String, dynamic>{
      ..._configOf(id),
      'id': id,
    };
    if (r.wsUrl != null && r.wsUrl!.trim().isNotEmpty) {
      c['url'] = r.wsUrl!.trim();
    }
    if (r.guid != null && r.guid!.isNotEmpty) c['guid'] = r.guid!;
    if (r.token != null && r.token!.isNotEmpty) c['token'] = r.token!;
    _configs[id] = c;
    await _persist();
    onLog?.call('[im] $id 扫码确认，写入真实凭据并连接 AGP 网关');
    if ((c['url'] ?? '').toString().trim().isNotEmpty) {
      await _connect(<String, dynamic>{'connector': id});
      s.autoConnected = adapterOf(id).connected;
    }
  }

  ImAdapterStatus adapterOf(String id) {
    final meta = kConnectors.firstWhere(
      (Map<String, String> c) => c['id'] == id,
      orElse: () => <String, String>{'id': id, 'name': id, 'detail': ''},
    );
    final gw = _gateways[id];
    final cfg = _configOf(id);
    final configured = (cfg['url'] ?? '').toString().trim().isNotEmpty;
    if (gw == null) {
      if (id == 'wechat' && (_ilink?.hasToken ?? false)) {
        final bool running = _ilinkReceive != null;
        return ImAdapterStatus(
          id: id,
          name: meta['name'] ?? id,
          connected: running,
          state: running ? 'connected' : 'configured',
          detail: _ilinkDetail.isNotEmpty ? _ilinkDetail : 'iLink 直连 · 凭据已存本机',
          url: (cfg['url'] ?? '').toString(),
          guid: _ilink!.botId,
          inbound: _ilinkInbound,
          outbound: _ilinkOutbound,
          configured: true,
        );
      }

      if (id == 'qq' && (_qqOfficial?.hasCred ?? false)) {
        final QQOfficial q = _qqOfficial!;
        final bool connected = q.tokenValid || q.gatewayReady;
        final String detail = q.gatewayReady
            ? (_qqDetail.isNotEmpty ? _qqDetail : '官方机器人 · 网关已连接（READY）')
            : connected
            ? '官方机器人 · token 已验证，网关未连接'
                  '${q.lastError.isNotEmpty ? '（${q.lastError}）' : ''}'
            : '官方机器人 · 凭据已存本机，token 已过期'
                  '${q.lastError.isNotEmpty ? '（${q.lastError}）' : ''}';
        return ImAdapterStatus(
          id: id,
          name: meta['name'] ?? id,
          connected: connected,
          state: q.gatewayReady
              ? 'connected'
              : (connected ? 'configured' : 'disconnected'),
          detail: detail,
          url: (cfg['url'] ?? '').toString(),
          guid: q.appId,
          inbound: _qqInbound,
          outbound: _qqOutbound,
          configured: true,
        );
      }

      if (id == 'feishu' && _feishuDirectAuthorized) {
        return ImAdapterStatus(
          id: id,
          name: meta['name'] ?? id,
          connected: true,
          state: 'connected',
          detail: _feishuDirectDetail.isNotEmpty
              ? _feishuDirectDetail
              : '飞书直连 · 应用已创建',
          url: (cfg['url'] ?? '').toString(),
          guid: (cfg['guid'] ?? '').toString(),
          configured: true,
        );
      }
      return ImAdapterStatus(
        id: id,
        name: meta['name'] ?? id,
        connected: false,
        state: 'disconnected',
        detail: configured ? '已配置，未连接' : '未配置网关，待填写',
        url: (cfg['url'] ?? '').toString(),
        guid: (cfg['guid'] ?? '').toString(),
        configured: configured,
      );
    }
    final s = gw.status();
    final connected = s['connected'] == true;
    final state = (s['state'] ?? 'disconnected').toString();
    final err = s['last_error']?.toString();
    final detail = connected
        ? '已连接 · 收 ${s['inbound']} / 发 ${s['outbound']}'
        : (err != null && err.isNotEmpty)
        ? err
        : _stateLabel(state);
    return ImAdapterStatus(
      id: id,
      name: meta['name'] ?? id,
      connected: connected,
      state: state,
      detail: detail,
      url: (s['url'] ?? '').toString(),
      lastError: err,
      inbound: (s['inbound'] is int) ? s['inbound'] as int : 0,
      outbound: (s['outbound'] is int) ? s['outbound'] as int : 0,
      guid: (s['guid'] ?? '').toString(),
      configured: configured,
    );
  }

  String _stateLabel(String s) => switch (s) {
    'connecting' => '连接中…',
    'reconnecting' => '重连中…',
    _ => '未连接',
  };

  List<ImAdapterStatus> adapters() =>
      kConnectors.map((Map<String, String> c) => adapterOf(c['id']!)).toList();

  Future<void> dispose() async {
    for (final _LoginSession s in _sessions.values) {
      s.cancelSource.cancel('dispose');
    }
    _sessions.clear();
    _ilinkReceive?.cancel('dispose');
    _ilinkReceive = null;
    _ilink?.dispose();
    _ilink = null;
    _qqOfficial?.dispose();
    _qqOfficial = null;
    _qqEventSubscribed = false;
    await _qqSandbox?.cancel();
    _qqSandbox = null;
    _feishuApi?.dispose();
    _feishuApi = null;
    for (final gw in _gateways.values) {
      await gw.dispose();
    }
    _gateways.clear();
    _qrClient.dispose();
  }
}

class _LoginSession {
  _LoginSession({
    required this.ticket,
    required this.cancelSource,
    required this.connector,
  });

  final QrLoginTicket ticket;
  final CancelTokenSource cancelSource;
  final String connector;
  QrLoginResult result = const QrLoginResult(status: QrLoginStatus.waiting);
  bool autoConnected = false;
  String? pollError;

  FeishuDirectFlow? directFlow;
  String? deviceCode;
  int pollInterval = 5;

  String? directKind;
}
