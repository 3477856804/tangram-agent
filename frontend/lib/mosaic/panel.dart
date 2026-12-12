
import 'package:flutter/widgets.dart';

enum MosaicCapability {
  net('net:fetch'),
  files('fs:read'),
  filesWrite('fs:write'),
  secure('secret:read'),
  model('model:call'),
  channel('channel:send');

  const MosaicCapability(this.token);

  final String token;
}

class MosaicPanel {
  const MosaicPanel({
    required this.id,
    required this.title,
    required this.icon,
    required this.builder,
    this.order = 100,
    this.capabilities = const <MosaicCapability>[],
    this.core = false,
  });

  final String id;
  final String title;
  final String icon;
  final WidgetBuilder builder;
  final int order;

  final List<MosaicCapability> capabilities;

  final bool core;
}
