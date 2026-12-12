import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:tangram/bridge/backend_client.dart';
import 'package:tangram/services/persona_store.dart';
import 'package:tangram/services/ssh_sandbox.dart';

enum PythonRuntimeState { unknown, available, unavailable }

const String kNoPythonHint = '当前处于外部 Python 桥模式，但未检测到可用的 python3。'
    '请安装 Python 或在设置里切回「内置沙箱」（纯 Dart 内嵌后端，无需 Python）。';

class SandboxRuntime extends ChangeNotifier {
  SandboxRuntime({required this.backend, this.persona});

  final BackendClient backend;
  final PersonaStore? persona;

  static const String kBuiltin = '内置沙箱';

  static bool get singleLinuxHost => Platform.isAndroid;

  static List<String> get environments => Platform.isAndroid
      ? const <String>[kBuiltin]
      : const <String>[
          kBuiltin,
          '远端沙箱（SSH）',
          'TCP 桥',
          '仅本地',
        ];

  PythonRuntimeState python = PythonRuntimeState.unknown;
  bool starting = false;
  String? notice;

  bool get online => backend.ready;

  String get environment {
    final String saved = persona?.sandboxEnvironment ?? kBuiltin;
    if (Platform.isAndroid) return kBuiltin;
    return environments.contains(saved) ? saved : kBuiltin;
  }

  bool get managedLinux => Platform.isAndroid && environment == kBuiltin;

  bool get embeddedReady => backend.mode == BridgeMode.inProcess && backend.ready;

  bool get needsPythonHint =>
      backend.mode != BridgeMode.inProcess &&
      backend.mode != BridgeMode.embedded &&
      python == PythonRuntimeState.unavailable;

  Future<void> probe() async {
    if (backend.mode == BridgeMode.inProcess ||
        backend.mode == BridgeMode.embedded) {

      python = PythonRuntimeState.unavailable;
    } else {
      try {
        final ProcessResult result = await Process.run(
          'python3',
          <String>['--version'],
        ).timeout(const Duration(seconds: 3));
        python = result.exitCode == 0
            ? PythonRuntimeState.available
            : PythonRuntimeState.unavailable;
      } on Object {
        python = PythonRuntimeState.unavailable;
      }
    }
    notifyListeners();
  }

  Future<void> launch() async {
    if (starting) return;
    starting = true;
    notice = null;
    notifyListeners();

    await probe();
    if (backend.mode == BridgeMode.inProcess ||
        backend.mode == BridgeMode.embedded) {
      try {
        if (!backend.ready) {
          await backend.reconnect();
        }
        notice = backend.ready
            ? null
            : '内嵌后端未就绪，请重启应用后重试。';
      } on Object catch (e) {
        notice = '内嵌后端重连失败：$e';
      }
    } else if (python != PythonRuntimeState.available) {
      notice = kNoPythonHint;
    } else if (environment == '仅本地') {
      notice = '当前为「仅本地」环境，不启动 Python 后端；'
          '如需外部桥数据请切换到「内置沙箱」或「TCP 桥」。';
    } else {
      try {
        if (!backend.ready) {
          await backend.reconnect();
        }
        notice = backend.ready ? null : '外部后端未就绪，请确认 backend/main.py 存在后重试。';
      } on Object catch (e) {
        notice = '外部 Python 启动失败：$e';
      }
    }

    starting = false;
    notifyListeners();
  }

  void setEnvironment(String value) {

    if (Platform.isAndroid && value != kBuiltin) return;
    if (!environments.contains(value)) return;
    persona?.setSandboxEnvironment(value);
    notice = null;
    if (value != '远端沙箱（SSH）') {

      SshSandbox.instance.disconnect();
    }

    unawaited(_syncBackendEnvironment(value));
    notifyListeners();
  }

  Future<void> _syncBackendEnvironment(String value) async {
    try {
      await backend.sendControl('rpc', <String, dynamic>{
        'action': 'sandbox_policy_set',
        'environment': value,
      });
    } on Object {
      notice = '环境已在本机保存；后端策略同步失败（后端未就绪），'
          '终端将按后端当前环境执行。';
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> report() async {
    try {
      final env = await backend.sendControl(
          'code_task', <String, dynamic>{'action': 'env_report'});
      final payload = env.payload;
      if (payload is Map) {
        return payload.map((k, v) => MapEntry(k.toString(), v));
      }
      return <String, dynamic>{'ok': false, 'error': '后端返回了非预期结构'};
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': '$e'};
    }
  }

  void clearNotice() {
    notice = null;
    notifyListeners();
  }
}