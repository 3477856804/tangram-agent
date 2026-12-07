/// 工作区来源选择（一套源码，多平台适配）。
///
/// 桌面端可在「内置 Linux 沙箱」与「本机电脑」之间选择；Android 固定使用
/// 内置沙箱，并通过目录授权把用户选定目录真实映射进工作区。平台差异只
/// 收敛在本文件与 [DesktopAccessibility] 适配层，UI 与 Agent 不写平台分支。
library;

import 'dart:io';

import 'store.dart';

enum WorkspaceMode {
  /// 内置沙箱：隔离的可写目录（Android 为 proot 用户态）。
  sandbox('sandbox', '内置 Linux 沙箱'),

  /// 本机电脑：模型直接使用宿主 shell 与用户主目录。
  localComputer('local', '本机电脑');

  const WorkspaceMode(this.wire, this.label);

  final String wire;
  final String label;

  static WorkspaceMode parse(String? raw) {
    if (raw == localComputer.wire) return localComputer;
    if (raw == sandbox.wire) return sandbox;
    // 未知值必须报错而不是静默回落：调用方传错模式（如 'loca'）时
    // 静默切到沙箱并持久化，会把配置错误藏起来（F-11）。
    throw FormatException('未知工作区模式：$raw，可选 sandbox / local');
  }
}

class WorkspaceModeStore {
  WorkspaceModeStore(this.store);

  final HarnessStore store;

  static const String _file = 'workspace_mode.json';

  Future<WorkspaceMode> load() async {
    try {
      final Map<String, dynamic> raw = await store.readJson(_file);
      final String saved = (raw['mode'] ?? '').toString();
      if (saved.isEmpty) {
        return Platform.isAndroid
            ? WorkspaceMode.sandbox
            : WorkspaceMode.localComputer;
      }
      try {
        return WorkspaceMode.parse(saved);
      } on FormatException {
        // 已存值损坏/拼错时落到隔离沙箱，不按"无值"回落到本机电脑；
        // 只捕 FormatException，读文件失败仍走外层兜底（平台默认）。
        return WorkspaceMode.sandbox;
      }
    } on Object {
      return Platform.isAndroid
          ? WorkspaceMode.sandbox
          : WorkspaceMode.localComputer;
    }
  }

  Future<void> save(WorkspaceMode mode) async {
    await store.writeJson(_file, <String, dynamic>{
      'mode': mode.wire,
      'updated_at': DateTime.now().toIso8601String(),
    });
  }
}

/// 平台能力声明：只报告真实支持项；不支持时给出可操作的降级原因。
class WorkspacePlatform {
  static bool get isDesktop =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  static bool get isAndroid => Platform.isAndroid;

  static String get platformName {
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isLinux) return 'Linux';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    return Platform.operatingSystem;
  }

  /// 本机电脑模式只对桌面三端开放；移动端没有宿主 shell 权限模型。
  static bool get supportsLocalComputer => isDesktop;

  /// Android 目录授权映射：依赖系统「所有文件访问」授权。
  static bool get supportsDirectoryMapping => isAndroid || isDesktop;

  static Map<String, dynamic> capabilities() => <String, dynamic>{
    'platform': platformName,
    'modes': <String>[
      WorkspaceMode.sandbox.wire,
      if (supportsLocalComputer) WorkspaceMode.localComputer.wire,
    ],
    'local_computer': <String, dynamic>{
      'supported': supportsLocalComputer,
      'reason': supportsLocalComputer
          ? '桌面端可使用宿主 shell、文件与桌面应用'
          : '移动端没有宿主 shell 权限模型；请使用内置沙箱 + 目录映射',
    },
    'directory_mapping': <String, dynamic>{
      'supported': supportsDirectoryMapping,
      'bind_mode': Platform.isAndroid ? 'proot-bind' : 'directory-link',
      'reason': supportsDirectoryMapping
          ? (Platform.isAndroid
                ? '需在系统设置中授予「所有文件访问」，映射后即时读写'
                : '桌面端使用目录链接，写入即时落到宿主目录')
          : '当前平台不支持目录映射',
    },
  };
}
