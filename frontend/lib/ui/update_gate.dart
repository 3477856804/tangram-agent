import 'dart:async';

import 'package:flutter/material.dart';

import '../services/update_service.dart';
import 'pages/tga_settings_page.dart' show TgaSettingsUpdateDialog;

/// 启动时 + 每次回到前台主动检查更新（问题 #8 / #OTA-push）。
///
/// 挂在 MaterialApp.router 的 builder 上。与旧实现的关键差异：
///   * 旧实现在**发起检查前**就把 `_checkedThisSession` 置 true，
///     启动 3 秒时网络常未就绪，一次超时后整个会话再不检查——用户
///     只能手动去设置页点「检查更新」才看得到新版本。
///   * 新实现只有**拿到有效响应**（无论有无更新）才算检查成功并
///     收敛；网络失败按退避重试，且 App 从后台回到前台会再查一次，
///     真正做到「进入 App 主动检测、新版本主动弹出」。
///
/// 无更新/失败全程静默，不打扰用户；每个会话最多弹一次更新框。

/// 失败退避时延：第 n 次失败（n 从 1 起）后等待的秒数。
/// 8/16/32 秒递增；[retry] ≤ 0 或 > 3 时返回 null 表示停止自动重试。
/// 抽成纯函数便于无网络、无原生依赖的确定性回归测试。
Duration? autoCheckBackoff(int retry) {
  if (retry < 1 || retry > 3) return null;
  return Duration(seconds: 8 * (1 << (retry - 1)));
}

class TgaUpdateGate extends StatefulWidget {
  const TgaUpdateGate({super.key, required this.child});
  final Widget child;

  @override
  State<TgaUpdateGate> createState() => _TgaUpdateGateState();
}

class _TgaUpdateGateState extends State<TgaUpdateGate>
    with WidgetsBindingObserver {
  /// 是否已拿到一次有效响应（error 为空）。成功即收敛，避免反复请求。
  bool _settled = false;

  /// 本次会话是否已弹过更新框（避免回前台重复弹打扰）。
  bool _dialogShown = false;

  /// 是否正在检查，防止启动 Timer 与回前台回调重入。
  bool _checking = false;

  /// 失败退避计数：1→8s、2→16s、3→32s，最多 3 次后停止自动重试。
  int _retry = 0;

  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 首帧 + 网络就绪后再查，避免与启动初始化抢跑。
    _schedule(const Duration(seconds: 3));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从后台回到前台：若之前一直没成功（启动那次超时），再给一次机会。
    if (state == AppLifecycleState.resumed && !_settled) {
      _schedule(const Duration(milliseconds: 800));
    }
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, _check);
  }

  Future<void> _check() async {
    if (_settled || _checking || !mounted) return;
    _checking = true;
    try {
      final UpdateInfo info = await UpdateService().checkLatest();
      if (!mounted) return;

      // 网络/API 失败：不算收敛，退避后重试（让「进入 App 主动检测」可靠）。
      if (info.error != null) {
        if (_retry < 3) {
          _retry++;
          final Duration? backoff = autoCheckBackoff(_retry);
          if (backoff != null) _schedule(backoff);
        }
        return;
      }

      // 拿到有效响应：本次会话收敛，不再自动请求。
      _settled = true;
      if (!info.available || info.apkUrl == null || _dialogShown) return;
      _dialogShown = true;
      await showDialog<void>(
        // ignore: use_build_context_synchronously
        context: context,
        barrierDismissible: false,
        builder: (BuildContext ctx) => TgaSettingsUpdateDialog(info: info),
      );
    } finally {
      _checking = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
