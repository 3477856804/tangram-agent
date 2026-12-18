import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/audio_transcribe_service.dart';
import '../../bridge/backend_client.dart';
import '../../bridge/bridge_protocol.dart';
import '../../design/tga_design.dart';
import '../panels/proactive_send_sheet.dart';
import '../../design/tga_glass_controls.dart';

class TgaChannelsPage extends StatefulWidget {
  const TgaChannelsPage({super.key});

  static List<_Channel> get _channels => <_Channel>[
    _Channel(
      '飞书',
      'feishu',
      Icons.flutter_dash_rounded,
      Tga.iconCyanBg,
      Tga.iconCyan,
    ),
    _Channel(
      '微信',
      'wechat',
      Icons.wechat_rounded,
      Tga.iconGreenBg,
      Tga.iconGreen,
    ),
    _Channel(
      'QQ',
      'qq',
      Icons.chat_bubble_outline_rounded,
      Tga.iconBlueBg,
      Tga.iconBlue,
    ),
  ];

  @override
  State<TgaChannelsPage> createState() => _TgaChannelsPageState();
}

class _TgaChannelsPageState extends State<TgaChannelsPage> {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _authKey = 'tangram.channels.v1';

  Map<String, Map<String, dynamic>> _adapters =
      <String, Map<String, dynamic>>{};

  final Set<String> _authorized = <String>{};

  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final String? raw = await _storage.read(key: _authKey);
      if (raw != null && raw.isNotEmpty) {
        final dynamic decoded = jsonDecode(raw);
        if (decoded is Map) {
          _authorized
            ..clear()
            ..addAll(
              ((decoded['connected'] as List?) ?? <dynamic>[]).map(
                (dynamic e) => e.toString(),
              ),
            );
        }
      }
    } on Object {}
    await _refreshStatus();
    if (mounted) setState(() => _loading = false);
  }

  BackendClient? _safeClient() {
    try {
      if (!mounted) return null;
      return context.read<BackendClient>();
    } on Object {
      return null;
    }
  }

  Future<void> _refreshStatus() async {
    final BackendClient? client = _safeClient();
    if (client == null) {
      if (mounted) setState(() => _error = '后端未就绪：稍后点右上角刷新重试');
      return;
    }
    try {
      final BridgeEnvelope env = await client.sendControl(
        'im_event',
        <String, dynamic>{'action': 'status'},
      );
      final dynamic p = env.payload;
      final Map<String, dynamic> m = p is Map
          ? Map<String, dynamic>.from(p)
          : <String, dynamic>{};
      final List<dynamic> list = m['adapters'] as List? ?? <dynamic>[];
      final Map<String, Map<String, dynamic>> next =
          <String, Map<String, dynamic>>{};
      for (final dynamic a in list) {
        if (a is Map && a['id'] != null) {
          next[a['id'].toString()] = Map<String, dynamic>.from(a);
        }
      }
      if (mounted) setState(() => _adapters = next);
    } on Object catch (e) {
      if (mounted) setState(() => _error = '后端未就绪：$e');
    }
  }

  Future<void> _markAuthorized(String id) async {
    _authorized.add(id);
    try {
      await _storage.write(
        key: _authKey,
        value: jsonEncode(<String, dynamic>{
          'connected': _authorized.toList(),
          'updated_at': DateTime.now().toIso8601String(),
        }),
      );
    } on Object {}
    await _refreshStatus();
  }

  (String, Color) _statusOf(_Channel ch) {
    final Map<String, dynamic>? a = _adapters[ch.id];
    if (a != null) {
      if (a['connected'] == true) return ('已连接', Tga.green);
      final String state = (a['state'] ?? '').toString();
      if (state == 'connecting' || state == 'reconnecting') {
        return ('连接中', Tga.orange);
      }
      if (a['configured'] == true) return ('已配置未连接', Tga.orange);
      return ('未连接', Tga.textSub);
    }
    if (_authorized.contains(ch.id)) return ('已授权(本地记录)', Tga.cyan);
    return ('未连接', Tga.textSub);
  }

  void _showQr(_Channel ch) {
    final BackendClient? client = _safeClient();
    if (client == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(TgaGlassSnackBar(content: Text('后端未就绪，暂时无法发起授权')));
      return;
    }
    showTgaGlassDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (BuildContext ctx) => ch.id == 'qq'
          ? _QqAuthSheet(
              client: client,
              channel: ch,
              onConfirmed: () => _markAuthorized(ch.id),
            )
          : _QrAuthSheet(
              client: client,
              channel: ch,
              onConfirmed: () => _markAuthorized(ch.id),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TgaPage(
      title: '更多通信',
      actions: <Widget>[
        TgaIconButton(
          icon: Icon(Icons.send_rounded, color: Tga.primary),
          tooltip: '主动发送消息',
          onPressed: () => showProactiveSendSheet(context),
        ),
        TgaIconButton(
          icon: Icon(Icons.refresh_rounded, color: Tga.textSub),
          tooltip: '刷新连接状态',
          onPressed: () => _refreshStatus(),
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Tga.pagePad, 6, Tga.pagePad, 24),
        children: <Widget>[
          const TgaGroupTitle('渠道'),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(_error, style: Tga.caption),
            ),
          TgaCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: <Widget>[
                for (
                  int i = 0;
                  i < TgaChannelsPage._channels.length;
                  i++
                ) ...<Widget>[
                  if (i > 0) const TgaTileDivider(),
                  _ChannelRow(
                    channel: TgaChannelsPage._channels[i],
                    status: _loading
                        ? ('检测中…', Tga.textDim)
                        : _statusOf(TgaChannelsPage._channels[i]),
                    onAuthorize: () => _showQr(TgaChannelsPage._channels[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Channel {
  const _Channel(this.name, this.id, this.icon, this.bg, this.fg);
  final String name, id;
  final IconData icon;
  final Color bg, fg;
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    required this.channel,
    required this.status,
    required this.onAuthorize,
  });
  final _Channel channel;
  final (String, Color) status;
  final VoidCallback onAuthorize;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: channel.bg,
              shape: BoxShape.circle,
            ),
            child: _BrandIcon(channel: channel, size: 22),
          ),
          const SizedBox(width: 12),
          Text(channel.name, style: Tga.body),
          const SizedBox(width: 8),
          TgaTag(status.$1, color: status.$2),
          const Spacer(),
          TgaButton(label: '去授权', onTap: onAuthorize, filled: false),
        ],
      ),
    );
  }
}

class _BrandIcon extends StatelessWidget {
  const _BrandIcon({required this.channel, required this.size});
  final _Channel channel;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/icons/${channel.id}.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
          Icon(channel.icon, size: size * 0.72, color: channel.fg),
    );
  }
}

class _QrAuthSheet extends StatefulWidget {
  const _QrAuthSheet({
    required this.client,
    required this.channel,
    required this.onConfirmed,
    this.embedded = false,
    this.mode,
  });
  final BackendClient client;
  final _Channel channel;
  final Future<void> Function() onConfirmed;
  final bool embedded;

  final String? mode;

  @override
  State<_QrAuthSheet> createState() => _QrAuthSheetState();
}

class _QrAuthSheetState extends State<_QrAuthSheet> {
  static const int _qrSize = 190;
  final GlobalKey _qrKey = GlobalKey();

  String _content = '';
  Uint8List? _image;
  String _status = 'loading';
  String _error = '';
  Timer? _timer;
  bool _persisted = false;

  int _remaining = 0;
  Timer? _cdTimer;
  bool _expired = false;

  bool get _needsNewCode => _expired || _status == 'error';

  bool _guide = false;
  String _guideText = '';
  final TextEditingController _gwCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _requestQr();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _cdTimer?.cancel();
    _gwCtl.dispose();

    if (widget.mode == 'qq_sandbox' && _status != 'confirmed') {
      unawaited(
        widget.client.sendControl('im_event', <String, dynamic>{
          'action': 'qq_sandbox_cancel',
        }),
      );
    }
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _cdTimer?.cancel();
    _expired = false;
    _remaining = seconds <= 0 ? 300 : seconds;
    _cdTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        if (_remaining > 0) _remaining -= 1;
        if (_remaining == 0) {
          _expired = true;
          _timer?.cancel();
          _error = '真码 5 分钟已到期，点「要新码」重新取一张';
        }
      });
    });
  }

  Map<String, dynamic> _map(BridgeEnvelope env) {
    final dynamic p = env.payload;
    return p is Map ? Map<String, dynamic>.from(p) : <String, dynamic>{};
  }

  String _friendlyError(String raw) {
    if (raw.contains('404') || raw.contains('not found')) {
      return '该渠道暂不支持扫码授权（网关未提供对应登录端点）';
    }
    return raw;
  }

  Future<void> _requestQr({String? gatewayUrl}) async {
    final String gw = gatewayUrl?.trim() ?? '';
    if (gw.isNotEmpty) {
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setString(AudioTranscribeService.gatewayPrefKey, gw),
        onError: (_) {},
      );
    }
    _timer?.cancel();
    _cdTimer?.cancel();
    setState(() {
      _status = 'loading';
      _error = '';
      _guide = false;
      _guideText = '';
      _expired = false;
      _remaining = 0;
    });
    try {
      if (widget.mode == 'qq_sandbox') {
        try {
          await widget.client.sendControl('im_event', <String, dynamic>{
            'action': 'qq_sandbox_cancel',
          });
        } on Object {}
      }
      final String action = widget.mode == 'qq_sandbox'
          ? 'qq_sandbox_start'
          : 'login_qr';
      final BridgeEnvelope env = await widget.client
          .sendControl('im_event', <String, dynamic>{
            'action': action,
            'connector': widget.channel.id,
            if (gatewayUrl != null) 'url': gatewayUrl,
          });
      final Map<String, dynamic> m = _map(env);
      if (m['ok'] != true) {
        if (!mounted) return;
        setState(() {
          _status = 'error';
          _error = _friendlyError((m['error'] ?? '网关未返回二维码').toString());
        });
        return;
      }

      if (m['guide'] == true) {
        if (!mounted) return;
        setState(() {
          _guide = true;
          _guideText = (m['guide_text'] ?? '未发现网关，扫码查看部署说明').toString();
          _content = (m['qr_content'] ?? '').toString();
          _image = null;
          _status = 'waiting';
        });
        return;
      }
      if (m['already_logged_in'] == true ||
          (m['status'] ?? '').toString() == 'confirmed') {
        if (!mounted) return;
        await _onConfirmed();
        return;
      }

      if (widget.mode == 'qq_sandbox') {
        if (!mounted) return;
        setState(() => _status = 'waiting');
        _startCountdown(300);
        _timer = Timer.periodic(
          const Duration(seconds: 1),
          (Timer _) => _poll(),
        );
        return;
      }
      final String content = (m['qr_content'] ?? '').toString();
      Uint8List? img;
      final String? b64 = m['qr_image_base64']?.toString();
      if (b64 != null && b64.isNotEmpty) {
        try {
          img = base64Decode(b64);
        } on Object {
          img = null;
        }
      }
      if (content.isEmpty && img == null) {
        if (!mounted) return;
        setState(() {
          _status = 'error';
          _error = '网关未返回二维码内容';
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _content = content;
        _image = img;
        _status = 'waiting';
      });
      final int ttl = (m['expires_in'] is num)
          ? (m['expires_in'] as num).toInt()
          : 300;
      _startCountdown(ttl);
      _timer = Timer.periodic(const Duration(seconds: 1), (Timer _) => _poll());
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'error';
        _error = '无法连接网关：$e';
      });
    }
  }

  Future<void> _poll() async {
    Map<String, dynamic> m = <String, dynamic>{};
    try {
      final String action = widget.mode == 'qq_sandbox'
          ? 'qq_sandbox_status'
          : 'login_status';
      final BridgeEnvelope env = await widget.client.sendControl(
        'im_event',
        <String, dynamic>{'action': action, 'connector': widget.channel.id},
      );
      m = _map(env);
    } on Object {
      return;
    }
    if (!mounted) return;

    final String? qr = m['qr_content']?.toString();
    if (qr != null && qr.isNotEmpty && qr != _content) {
      setState(() => _content = qr);
    }
    final String s = (m['status'] ?? 'waiting').toString();
    if (s == 'confirmed') {
      _timer?.cancel();
      await _onConfirmed();
    } else if (s == 'expired' || s == 'error') {
      _timer?.cancel();
      _cdTimer?.cancel();
      setState(() {
        _status = 'error';
        _expired = s == 'expired';
        _error = s == 'expired'
            ? '真码已过期，点「要新码」重新获取'
            : _friendlyError(m['error']?.toString() ?? _error);
      });
    } else if (s == 'scanned' && _status != 'scanned') {
      setState(() => _status = 'scanned');
    }
  }

  Future<void> _onConfirmed() async {
    setState(() => _status = 'confirmed');
    if (!_persisted) {
      _persisted = true;
      await widget.onConfirmed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (!widget.embedded) ...<Widget>[
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: widget.channel.bg,
              shape: BoxShape.circle,
            ),
            child: _BrandIcon(channel: widget.channel, size: 26),
          ),
          const SizedBox(height: 10),
          Text('${widget.channel.name}授权', style: Tga.h2),
        ],
        const SizedBox(height: 18),

        RepaintBoundary(
          key: _qrKey,
          child: Container(
            width: _qrSize.toDouble() + 20,
            height: _qrSize.toDouble() + 20,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Tga.border),
            ),
            alignment: Alignment.center,
            child: _buildQr(),
          ),
        ),
        const SizedBox(height: 14),
        Text(_hint(), style: Tga.sub, textAlign: TextAlign.center),

        if (_guide)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Tga.bgSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: TgaTextField(
                      controller: _gwCtl,
                      keyboardType: TextInputType.url,
                      style: TextStyle(fontSize: 13, color: Tga.text),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: 'ws://192.168.x.x:50432',
                        hintStyle: TextStyle(fontSize: 13, color: Tga.textDim),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: _retryWithGateway,
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Tga.primary,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '填写并重试出码',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Tga.onPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 20),

        Row(
          children: <Widget>[
            Expanded(
              child: GestureDetector(
                onTap: () => Navigator.of(context).maybePop(),
                child: Container(
                  height: 40,
                  decoration: BoxDecoration(
                    color: Tga.bgSoft,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '取消',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Tga.textSub,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: GestureDetector(
                onTap: _needsNewCode
                    ? () => _requestQr(
                        gatewayUrl: _gwCtl.text.trim().isEmpty
                            ? null
                            : _gwCtl.text.trim(),
                      )
                    : (_hasQr ? _saveToAlbum : null),
                child: Container(
                  height: 40,
                  decoration: BoxDecoration(
                    color: _needsNewCode
                        ? Tga.primary
                        : (_hasQr ? Tga.primary : Tga.bgSoft),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _needsNewCode ? '要新码' : '保存到相册',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _needsNewCode || _hasQr
                          ? Tga.onPrimary
                          : Tga.textDim,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    if (widget.embedded) return content;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32),
      child: Container(
        decoration: BoxDecoration(
          color: Tga.card,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
        child: content,
      ),
    );
  }

  bool get _hasQr => _content.isNotEmpty || _image != null;

  String _hint() {
    if (_guide) return _guideText;
    if (widget.mode == 'qq_sandbox') {
      if (_status == 'confirmed') return 'QQ 沙箱直连已绑定成功';
      if (_status == 'error') {
        return _error.isEmpty ? '暂时拿不到二维码' : _error;
      }
      return '正在我们的沙箱里运行官方 dsh-qqbot，请使用手机 QQ 扫描上方二维码'
          '完成绑定（真码有效 ${_remaining}s）';
    }
    if (_expired) {
      return _error.isEmpty ? '真码 5 分钟已到期，点「要新码」重新取一张' : _error;
    }
    switch (_status) {
      case 'scanned':
        return '已扫码，请在手机上确认授权';
      case 'confirmed':
        return '授权成功，连接已建立';
      case 'error':
        return _error.isEmpty ? '暂时拿不到二维码' : _error;
      default:
        if (widget.channel.id == 'wechat') {
          return '腾讯 iLink 刚发的真码，有效 ${_remaining}s；'
              '扫完在微信里发条消息就是真链路';
        }
        if (widget.channel.id == 'feishu') {
          return '请用飞书 App 扫码并确认——官方设备授权，扫码即自动创建 bot 应用';
        }
        return '请使用${widget.channel.name}扫码并确认授权'
            '（真码有效 ${_remaining}s）';
    }
  }

  Future<void> _retryWithGateway() async {
    final String url = _gwCtl.text.trim();
    if (url.isEmpty) {
      setState(() {
        _guide = false;
        _status = 'error';
        _error = '请先填写网关地址（ws:// 或 http:// 开头，im.serve 默认端口 50432）';
      });
      return;
    }
    await _requestQr(gatewayUrl: url);
  }

  Widget _buildQr() {
    switch (_status) {
      case 'loading':
        return SizedBox(
          width: 32,
          height: 32,
          child: CircularProgressIndicator(strokeWidth: 2, color: Tga.primary),
        );
      case 'confirmed':
        return Icon(Icons.check_circle_rounded, size: 62, color: Tga.green);
      case 'error':
        return Icon(Icons.link_off_rounded, size: 42, color: Tga.orange);
      default:
        if (_image != null) {
          return Image.memory(
            _image!,
            width: _qrSize.toDouble(),
            height: _qrSize.toDouble(),
            fit: BoxFit.contain,
            errorBuilder: (BuildContext c, Object e, StackTrace? s) =>
                Icon(Icons.broken_image_rounded, size: 42, color: Tga.orange),
          );
        }
        return QrImageView(
          data: _content,
          version: QrVersions.auto,
          size: _qrSize.toDouble(),
          backgroundColor: Colors.white,
          gapless: false,
        );
    }
  }

  Future<void> _saveToAlbum() async {
    if (!_hasQr) return;
    try {
      final RenderRepaintBoundary boundary =
          _qrKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
      final ByteData? data = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (data == null) throw StateError('二维码渲染失败');
      final Uint8List bytes = data.buffer.asUint8List();

      final Directory dir = await getTemporaryDirectory();
      final File file = File(
        '${dir.path}/tga_${widget.channel.id}_qr_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes, flush: true);

      await Share.shareXFiles(<XFile>[
        XFile(file.path, mimeType: 'image/png'),
      ], subject: '${widget.channel.name}授权二维码');
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(TgaGlassSnackBar(content: Text('保存失败：$e')));
      }
    }
  }
}

class _QqAuthSheet extends StatefulWidget {
  const _QqAuthSheet({
    required this.client,
    required this.channel,
    required this.onConfirmed,
  });
  final BackendClient client;
  final _Channel channel;
  final Future<void> Function() onConfirmed;

  @override
  State<_QqAuthSheet> createState() => _QqAuthSheetState();
}

class _QqAuthSheetState extends State<_QqAuthSheet> {
  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 40),
      child: Container(
        decoration: BoxDecoration(
          color: Tga.card,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: widget.channel.bg,
                  shape: BoxShape.circle,
                ),
                child: _BrandIcon(channel: widget.channel, size: 26),
              ),
              const SizedBox(height: 10),
              Text('${widget.channel.name}授权', style: Tga.h2),
              const SizedBox(height: 6),
              Text(
                '在 Linux 沙箱内运行官方 dsh-qqbot，扫码登录后由沙箱直连。',
                style: TextStyle(fontSize: 12, color: Tga.textSub),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),

              _QrAuthSheet(
                client: widget.client,
                channel: widget.channel,
                onConfirmed: widget.onConfirmed,
                embedded: true,
                mode: 'qq_sandbox',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ignore: unused_element
class _QqOfficialBody extends StatefulWidget {
  const _QqOfficialBody({required this.client, required this.onConfirmed});
  final BackendClient client;
  final Future<void> Function() onConfirmed;

  @override
  State<_QqOfficialBody> createState() => _QqOfficialBodyState();
}

class _QqOfficialBodyState extends State<_QqOfficialBody> {
  static const String _consoleUrl = 'https://q.qq.com/';
  static const String _docsUrl = 'https://bot.q.qq.com/wiki/develop/api-v2/';

  final TextEditingController _appIdCtl = TextEditingController();
  final TextEditingController _secretCtl = TextEditingController();
  bool _obscure = true;
  bool _sandbox = false;
  bool _saving = false;
  bool _loading = true;

  Map<String, dynamic> _snap = <String, dynamic>{};
  String _detail = '';
  String _result = '';
  bool? _resultOk;

  @override
  void initState() {
    super.initState();
    _fetchStatus();
  }

  @override
  void dispose() {
    _appIdCtl.dispose();
    _secretCtl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _map(BridgeEnvelope env) {
    final dynamic p = env.payload;
    return p is Map ? Map<String, dynamic>.from(p) : <String, dynamic>{};
  }

  Future<void> _fetchStatus() async {
    try {
      final BridgeEnvelope env = await widget.client.sendControl(
        'im_event',
        <String, dynamic>{'action': 'qq_official_status'},
      );
      final Map<String, dynamic> m = _map(env);
      if (!mounted) return;
      setState(() {
        _snap = m['status'] is Map
            ? Map<String, dynamic>.from(m['status'] as Map)
            : <String, dynamic>{};
        _detail = (m['detail'] ?? '').toString();
        _loading = false;
        final String savedAppId = (_snap['app_id'] ?? '').toString();
        if (savedAppId.isNotEmpty && _appIdCtl.text.isEmpty) {
          _appIdCtl.text = savedAppId;
          _sandbox = _snap['sandbox'] == true;
        }
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _result = '读取官方机器人状态失败：$e';
        _resultOk = null;
      });
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _result = '';
      _resultOk = null;
    });
    try {
      final BridgeEnvelope env = await widget.client
          .sendControl('im_event', <String, dynamic>{
            'action': 'qq_official_save',
            'app_id': _appIdCtl.text.trim(),
            'client_secret': _secretCtl.text.trim(),
            'sandbox': _sandbox,
          });
      final Map<String, dynamic> m = _map(env);
      if (!mounted) return;
      if (m['ok'] == true) {
        final int ttl = (m['token_expires_in'] is num)
            ? (m['token_expires_in'] as num).toInt()
            : 0;
        setState(() {
          _resultOk = true;
          _result = m['gateway_ready'] == true
              ? '验证成功：官方 bots.qq.com 已签发 access_token（${ttl}s 有效），'
                    '网关 wss 已连接（READY）。QQ 里给机器人发消息即真实回复。'
              : '验证成功：官方 bots.qq.com 已签发 access_token（${ttl}s 有效）。'
                    '但网关暂未连上：${m['gateway_error'] ?? '未知原因'}'
                    '——token 为真，稍后自动重试。';
        });
        await widget.onConfirmed();
        await _fetchStatus();
      } else {
        setState(() {
          _resultOk = false;
          _result = (m['error'] ?? '官方验证未通过').toString();
        });
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _resultOk = false;
        _result = '验证请求失败：$e';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _open(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(TgaGlassSnackBar(content: Text('打开失败：$e')));
      }
    }
  }

  (String, Color) _liveTag() {
    if (_loading) return ('检测中…', Tga.textDim);
    final bool hasCred = _snap['has_cred'] == true;
    if (!hasCred) return ('未配置', Tga.textSub);
    if (_snap['gateway_ready'] == true) return ('已连接', Tga.green);
    if (_snap['token_valid'] == true) return ('已连接', Tga.green);
    return ('token 已过期', Tga.orange);
  }

  @override
  Widget build(BuildContext context) {
    final (String tag, Color tagColor) = _liveTag();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            TgaTag(tag, color: tagColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _detail.isNotEmpty
                    ? _detail
                    : (_snap['has_cred'] == true ? '凭据已存本机' : '尚未配置官方机器人凭据'),
                style: Tga.caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '在 QQ 开放平台创建机器人，拿到 AppID / AppSecret 填入即可——'
          '保存时会真实调用官方 getAppAccessToken 端点验证，'
          '验证通过才算「已连接」，本应用绝不假绿。',
          style: Tga.sub,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          children: <Widget>[
            _linkChip('开放平台 q.qq.com', _consoleUrl),
            _linkChip('APIv2 文档', _docsUrl),
          ],
        ),
        const SizedBox(height: 12),
        _field(_appIdCtl, 'AppID（机器人唯一标识，纯数字）', keyboard: TextInputType.number),
        const SizedBox(height: 8),
        _field(
          _secretCtl,
          'AppSecret（开发设置页获取）',
          obscure: _obscure,
          suffix: TgaIconButton(
            icon: Icon(
              _obscure
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_rounded,
              size: 18,
              color: Tga.textDim,
            ),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
        const SizedBox(height: 4),
        CheckboxListTile(
          value: _sandbox,
          onChanged: (bool? v) => setState(() => _sandbox = v ?? false),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          visualDensity: VisualDensity.compact,
          title: Text(
            '沙箱环境（机器人未发布时，官方要求先走 '
            'sandbox.api.sgroup.qq.com + 沙箱成员/群测试）',
            style: Tga.caption,
          ),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: _saving ? null : _save,
          child: Container(
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _saving ? Tga.bgSoft : Tga.primary,
              borderRadius: BorderRadius.circular(11),
            ),
            child: _saving
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Tga.primary,
                    ),
                  )
                : Text(
                    '保存并真实验证',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Tga.onPrimary,
                    ),
                  ),
          ),
        ),
        if (_result.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 0, 0),
            child: Text(
              _result,
              style: Tga.sub.copyWith(
                color: _resultOk == true
                    ? Tga.green
                    : (_resultOk == false ? Tga.orange : Tga.textSub),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Tga.bgSoft,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Text(
            '当前已打通：官方 token 验证 · wss 网关事件接收（群@/私聊）· '
            '收到消息后真实推理并被动回复（msg_id 20 分钟内有效）。'
            '主动消息需平台开通对应消息权限，群列表拉取需用户级 OAuth 授权，'
            '本应用如实呈现边界、不伪造全链路。',
            style: Tga.caption,
          ),
        ),
      ],
    );
  }

  Widget _linkChip(String label, String url) {
    return GestureDetector(
      onTap: () => _open(url),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Tga.bgSoft,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: Tga.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.open_in_new_rounded, size: 14, color: Tga.cyan),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, color: Tga.cyan)),
          ],
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController ctl,
    String hint, {
    TextInputType? keyboard,
    bool obscure = false,
    Widget? suffix,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Tga.bgSoft,
        borderRadius: BorderRadius.circular(11),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TgaTextField(
              controller: ctl,
              obscureText: obscure,
              keyboardType: keyboard,
              style: TextStyle(fontSize: 13, color: Tga.text),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: TextStyle(fontSize: 13, color: Tga.textDim),
              ),
            ),
          ),
          if (suffix != null) suffix,
        ],
      ),
    );
  }
}
