
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'package:tangram/bridge/bridge_protocol.dart';
import 'package:tangram/harness/embedded_backend.dart';

enum BridgeMode { inProcess, stdio, tcp, embedded }

enum BridgeConnectionState { disconnected, connecting, connected, reconnecting }

class BackendNotConnected implements Exception {
  const BackendNotConnected();

  @override
  String toString() =>
      '后端尚未就绪：进程未连接或连接失败。请点击离线状态条上的「重新连接」，'
      '或在设置里连接外部 TCP 桥。';
}

class BackendClient {

  static const MethodChannel _embeddedChannel =
      MethodChannel('tangram/embedded_bridge');

  BackendClient({
    this.mode = BridgeMode.inProcess,
    this.host = '127.0.0.1',
    this.port = 0,
    this.workingDirectory = '',
    this.pythonExecutable = 'python3',

    this.requestTimeout = const Duration(seconds: 45),
  });

  final BridgeMode mode;
  final String host;
  final int port;
  final String workingDirectory;
  final String pythonExecutable;
  final Duration requestTimeout;

  Process? _process;
  Socket? _socket;
  final FrameParser _parser = FrameParser();
  final StreamController<BridgeEnvelope> _hotStream =
      StreamController<BridgeEnvelope>.broadcast();
  final Map<String, Completer<BridgeEnvelope>> _pending = {};
  int _seq = 0;
  bool _ready = false;
  bool _closed = false;
  Map<String, dynamic> _embeddedInfo = const <String, dynamic>{};
  BridgeConnectionState _connState = BridgeConnectionState.disconnected;
  int _reconnectAttempts = 0;
  final StreamController<BridgeConnectionState> _connController =
      StreamController<BridgeConnectionState>.broadcast();

  EmbeddedBackend? _embedded;

  StreamSubscription<Map<String, dynamic>>? _embeddedHotSub;

  bool get ready => _ready;

  Map<String, dynamic> get embeddedInfo => _embeddedInfo;

  EmbeddedBackend? get embeddedBackend => _embedded;

  BridgeConnectionState get connectionState => _connState;

  Stream<BridgeConnectionState> get onConnectionState => _connController.stream;

  Stream<BridgeEnvelope> get onHotPath => _hotStream.stream;

  void _setConnState(BridgeConnectionState s) {
    if (_connState == s) return;
    _connState = s;
    if (!_connController.isClosed) _connController.add(s);
  }

  Future<void> connect() async {
    _closed = false;
    _setConnState(BridgeConnectionState.connecting);
    try {
      if (mode == BridgeMode.inProcess) {

        // 先取消旧订阅：每次 reconnect 都会走到这里，若不取消会造成
        // hotPath 事件被重复注入 _hotStream，消息越多载荷越高（重复处理、
        // 重复界面刷新），是移动端长时间运行后「越用越卡」的隐患之一。
        await _embeddedHotSub?.cancel();
        _embeddedHotSub = null;
        _embedded = await EmbeddedBackend.instance();
        _embeddedHotSub = _embedded!.onHotPath.listen((Map<String, dynamic> e) {
          final String t = (e['topic'] ?? '').toString();
          if (t.isEmpty || _hotStream.isClosed) return;
          _hotStream.add(BridgeEnvelope.hot(t, e, '', _nextMsgId()));
        });
        _embeddedInfo = <String, dynamic>{
          'ok': true,
          'backend': 'pure-dart-in-process',
          'version': EmbeddedBackend.version,
          'data_dir': _embedded!.store.root.path,
        };
      } else if (mode == BridgeMode.embedded) {

        final String? raw = await _embeddedChannel.invokeMethod<String>('init');
        final Map<String, dynamic> info = raw == null
            ? <String, dynamic>{'ok': false, 'error': '原生层返回空结果'}
            : Map<String, dynamic>.from(jsonDecode(raw) as Map);
        if (info['ok'] != true) {
          throw StateError(
            '内置 Python 启动失败：${info['error'] ?? '未知原因'}',
          );
        }
        _embeddedInfo = info;
      } else if (mode == BridgeMode.tcp) {
        _socket = await Socket.connect(host, port);
        _socket!.listen(
          _onData,
          onDone: _onDisconnect,
          onError: (_) => _onDisconnect(),
        );
      } else {
        _process = await Process.start(
          pythonExecutable,
          _buildArgs(),
          workingDirectory: workingDirectory.isEmpty ? null : workingDirectory,
        );
        _process!.stdout.listen(_onData, onDone: _onDisconnect);
        _process!.stderr.listen((d) => stderr.add(d));
      }
      _ready = true;
      _reconnectAttempts = 0;
      _setConnState(BridgeConnectionState.connected);
    } on Object {
      _ready = false;
      _setConnState(BridgeConnectionState.disconnected);
      rethrow;
    }
  }

  List<String> _buildArgs() {
    if (mode == BridgeMode.tcp) {
      return ['main.py', '--bridge', 'tcp', '--bridge-port', port.toString()];
    }
    return ['main.py', '--bridge', 'stdio'];
  }

  Future<BridgeEnvelope> sendControl(
    String topic,
    Map<String, dynamic> payload,
  ) async {

    if (!_ready) {
      throw const BackendNotConnected();
    }
    final id = _nextMsgId();
    if (mode == BridgeMode.inProcess) {
      final backend = _embedded;
      if (backend == null) throw const BackendNotConnected();

      final Duration budget = (topic == 'agent_command' || topic == 'chat')
          ? const Duration(minutes: 10)
          : (topic == 'distill' &&
                  (payload['action'] == 'train_sft' ||
                      payload['action'] == 'install_trainer')
              ? const Duration(minutes: 65)
              : requestTimeout);
      final reply = await backend.dispatch(topic, payload).timeout(budget);

      return BridgeEnvelope(BridgeChannel.control, topic, reply.payload, '', id);
    }
    if (mode == BridgeMode.embedded) {
      final String? raw = await _embeddedChannel
          .invokeMethod<String>(
            'call',
            <String, dynamic>{
              'topic': topic,
              'payload': jsonEncode(payload),
              'msg_id': id,
            },
          )
          .timeout(requestTimeout);
      final dynamic decoded = raw == null
          ? <String, dynamic>{
              'ok': false,
              'error': '原生层返回空结果',
            }
          : jsonDecode(raw);
      return BridgeEnvelope(BridgeChannel.control, topic, decoded, '', id);
    }
    if (_process == null && _socket == null) {
      throw const BackendNotConnected();
    }
    final env = BridgeEnvelope.control(topic, payload, '', id);
    final completer = Completer<BridgeEnvelope>();
    _pending[id] = completer;
    _write(encodeFrame(env));
    try {
      return await completer.future.timeout(requestTimeout);
    } on TimeoutException {
      _pending.remove(id);
      throw TimeoutException('control $topic 超时（msg_id=$id）', requestTimeout);
    }
  }

  Future<Map<String, dynamic>> deviceFile(
    String action, {
    Map<String, dynamic> args = const <String, dynamic>{},
  }) async {
    final env = await sendControl('device_file', <String, dynamic>{
      'action': action,
      'args': args,
    });
    final payload = env.payload;
    if (payload is Map) {
      return payload.map((dynamic k, dynamic v) => MapEntry(k.toString(), v));
    }
    return <String, dynamic>{
      'ok': false,
      'op': action,
      'error': '后端返回了非预期结构',
    };
  }

  Future<Map<String, dynamic>> distill(
    String action, {
    Map<String, dynamic> args = const <String, dynamic>{},
  }) async {
    final env = await sendControl('distill', <String, dynamic>{
      'action': action,
      'args': args,
    });
    final payload = env.payload;
    if (payload is Map) {
      return payload.map((dynamic k, dynamic v) => MapEntry(k.toString(), v));
    }
    return <String, dynamic>{
      'ok': false,
      'action': action,
      'error': '后端返回了非预期结构',
    };
  }

  void sendHotPath(String topic, dynamic payload, [String sid = '']) {
    pushHotPath(BridgeEnvelope.hot(topic, payload, sid, _nextMsgId()));
  }

  void pushHotPath(BridgeEnvelope env) {

    if (mode == BridgeMode.inProcess) {
      if (!_hotStream.isClosed) _hotStream.add(env);
      return;
    }
    _write(encodeFrame(env));
  }

  Future<void> disconnect() async {
    _closed = true;
    _ready = false;
    _pending.clear();
    _setConnState(BridgeConnectionState.disconnected);
    if (_process != null) {
      await _process!.stdin.close();
      _process!.kill();
      _process = null;
    }
    if (_socket != null) {
      await _socket!.close();
      _socket = null;
    }
  }

  Future<void> reconnect({
    Duration maxBackoff = const Duration(seconds: 8),
  }) async {
    if (_closed) return;
    _setConnState(BridgeConnectionState.reconnecting);
    final attempt = _reconnectAttempts;
    final backoff = Duration(
      milliseconds: (200 * (1 << attempt)).clamp(0, maxBackoff.inMilliseconds),
    );
    if (attempt > 0) {
      await Future<void>.delayed(backoff);
    }
    try {
      await disconnect();
      await connect();
      _reconnectAttempts = 0;
    } on Object {
      _reconnectAttempts = attempt + 1;
      _setConnState(BridgeConnectionState.disconnected);
      rethrow;
    }
  }

  void dispose() {
    disconnect();
    _embeddedHotSub?.cancel();
    _embeddedHotSub = null;
    _hotStream.close();
    if (!_connController.isClosed) _connController.close();
  }

  void _write(Uint8List frame) {

    if (mode == BridgeMode.inProcess || mode == BridgeMode.embedded) return;
    if (_socket != null) {
      _socket!.add(frame);
    } else if (_process != null) {
      _process!.stdin.add(frame);
    }
  }

  void _onData(List<int> chunk) {
    for (final env in _parser.feed(chunk)) {
      if (env.channel == BridgeChannel.hotPath) {
        _hotStream.add(env);
        continue;
      }
      final completer = _pending.remove(env.msgId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(env);
      }
    }
  }

  void _onDisconnect() {
    _ready = false;
    if (!_closed) {
      _pending.clear();
      _setConnState(BridgeConnectionState.disconnected);
      reconnect().catchError((_) {
      });
    }
  }

  String _nextMsgId() {
    _seq += 1;
    return '$_seq-${DateTime.now().microsecondsSinceEpoch}';
  }
}
