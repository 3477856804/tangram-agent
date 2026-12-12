
library;

import 'dart:io';

import 'store.dart';

enum WorkspaceMode {

  sandbox('sandbox', '内置 Linux 沙箱'),

  localComputer('local', '本机电脑');

  const WorkspaceMode(this.wire, this.label);

  final String wire;
  final String label;

  static WorkspaceMode parse(String? raw) {
    if (raw == localComputer.wire) return localComputer;
    if (raw == sandbox.wire) return sandbox;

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

  static bool get supportsLocalComputer => isDesktop;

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
