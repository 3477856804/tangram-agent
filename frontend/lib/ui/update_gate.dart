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
  const TgaUpdateGate({super.key, required this.child});
  final Widget child;

  @override
  State<TgaUpdateGate> createState() => _TgaUpdateGateState();
}

class _TgaUpdateGateState extends State<TgaUpdateGate>
    with WidgetsBindingObserver {
  bool _settled = false;

  bool _dialogShown = false;

  bool _checking = false;

  int _retry = 0;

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

      _settled = true;
      if (!info.available || info.apkUrl == null || _dialogShown) return;
      _dialogShown = true;
      await showTgaGlassDialog<void>(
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
