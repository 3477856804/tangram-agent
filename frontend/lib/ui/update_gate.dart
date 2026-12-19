import 'dart:async';

import 'package:flutter/material.dart';

import '../services/update_service.dart';
import 'pages/tga_settings_page.dart' show TgaSettingsUpdateDialog;
import 'package:tangram/design/tga_glass_controls.dart';

Duration? autoCheckBackoff(int retry) {
  if (retry < 1 || retry > 3) return null;
  return Duration(seconds: 8 * (1 << (retry - 1)));
}

class TgaUpdateGate extends StatefulWidget {
  const TgaUpdateGate({super.key, required this.child, this.navigatorKey});
  final Widget child;
  // MaterialApp.router 的 builder 在 Navigator 生成之前执行，
  // 必须用路由器的 navigatorKey 拿到挂载后的 Navigator context 才能弹窗。
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<TgaUpdateGate> createState() => _TgaUpdateGateState();
}

class _TgaUpdateGateState extends State<TgaUpdateGate>
    with WidgetsBindingObserver {
  bool _settled = false;

  bool _dialogShown = false;

  bool _checking = false;

  int _retry = 0;

  int _navRetry = 0;

  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _schedule(const Duration(seconds: 3));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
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

      if (info.error != null) {
        if (_retry < 3) {
          _retry++;
          final Duration? backoff = autoCheckBackoff(_retry);
          if (backoff != null) _schedule(backoff);
        }
        return;
      }

      if (!info.available || info.apkUrl == null || _dialogShown) {
        _settled = true;
        return;
      }

      // Navigator 由 Router 在 builder 之后才创建，首帧可能尚未就绪。
      final BuildContext? navContext =
          widget.navigatorKey?.currentContext ?? context;
      if (navContext == null ||
          !navContext.mounted ||
          Navigator.maybeOf(navContext) == null) {
        if (_navRetry < 10) {
          _navRetry++;
          _schedule(const Duration(milliseconds: 300));
        } else {
          _settled = true; // 放弃弹窗，避免无限重试
        }
        return;
      }

      _settled = true;
      _dialogShown = true;
      await showTgaGlassDialog<void>(
        context: navContext,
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
