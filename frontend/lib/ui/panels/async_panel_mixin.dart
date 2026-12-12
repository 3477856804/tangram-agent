
import 'package:flutter/material.dart';

import 'package:tangram/bridge/backend_client.dart';
import 'package:tangram/ui/widgets/backend_status_banner.dart';

const String kOfflineHint = kOfflineBannerHint;

mixin AsyncPanelMixin<T extends StatefulWidget> on State<T> {
  bool loading = false;
  String? error;
  bool offline = false;

  void setLoading(bool v) {
    loading = v;
    if (v) {
      error = null;
      offline = false;
    }
    if (mounted) setState(() {});
  }

  void setError(String? e) {
    error = e;
    if (mounted) setState(() {});
  }

  Future<void> runGuarded(Future<void> Function() action) async {
    setLoading(true);
    try {
      await action();
      error = null;
      offline = false;
    } on BackendNotConnected {
      offline = true;
      error = null;
    } on Object catch (e) {
      offline = false;
      error = e.toString();
    } finally {
      if (mounted) {
        loading = false;
        setState(() {});
      }
    }
  }

  Widget buildStatusBlock() {
    return BackendStatusBanner(
      loading: loading,
      error: error,
      offline: offline,
      onDismissError: () => setError(null),
    );
  }
}
