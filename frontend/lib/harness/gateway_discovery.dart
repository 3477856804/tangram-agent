import 'dart:async';
import 'dart:convert';
import 'dart:io';

class GatewayDiscovery {
  static const int discoveryPort = 50433;
  static const String _magic = 'TANGRAM_DISCOVER';
  static const String _respPrefix = 'TANGRAM_GW|';

  static Future<String?> discover({
    Duration timeout = const Duration(seconds: 3),
    List<String> broadcastHosts = const <String>[
      '255.255.255.255',
      '192.168.1.255',
    ],
  }) async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final List<InternetAddress> targets = <InternetAddress>[];
      for (final host in broadcastHosts) {
        try {
          targets.add(InternetAddress(host));
        } on Object {}
      }
      final Completer<String?> done = Completer<String?>();
      Timer? timer;
      StreamSubscription<RawSocketEvent>? sub;

      void finish(String? url) {
        timer?.cancel();
        sub?.cancel();
        if (!done.isCompleted) done.complete(url);
      }

      sub = socket.listen((RawSocketEvent event) {
        if (event != RawSocketEvent.read) return;
        final Datagram? dg = socket!.receive();
        if (dg == null) return;
        final String text = utf8.decode(dg.data, allowMalformed: true).trim();
        if (!text.startsWith(_respPrefix)) return;
        final List<String> parts = text
            .substring(_respPrefix.length)
            .split('|');
        if (parts.length < 2) return;
        final int? port = int.tryParse(parts[1]);
        if (port == null || port <= 0 || port > 65535) return;
        finish('http://${dg.address.address}:$port');
      });

      final List<int> payload = utf8.encode(_magic);
      for (final target in targets) {
        try {
          socket.send(payload, target, discoveryPort);
        } on SocketException {}
      }

      try {
        socket.send(payload, InternetAddress.loopbackIPv4, discoveryPort);
      } on SocketException {}

      timer = Timer(timeout, () => finish(null));
      return await done.future;
    } on SocketException {
      return null;
    } on Object {
      return null;
    } finally {
      socket?.close();
    }
  }
}
