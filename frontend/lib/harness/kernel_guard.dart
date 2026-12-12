
library;

const String kRootCaller = 'ui';

const String kUntrustedCaller = 'untrusted';

typedef InvokeGuard = Future<bool> Function(
  String seam,
  String method,
  Map<String, dynamic> args,
  String caller,
);

class KernelSnapshot {
  KernelSnapshot({
    required this.id,
    required this.label,
    required this.at,
    required this.nodes,
    required this.seams,
    required this.services,
    required this.mode,
    required this.seq,
  });

  final String id;
  final String label;
  final String at;
  final List<Map<String, dynamic>> nodes;
  final List<Map<String, dynamic>> seams;
  final List<String> services;
  final String mode;
  final int seq;

  Set<String> get nodeIds =>
      nodes.map((Map<String, dynamic> n) => (n['id'] ?? '').toString()).toSet();

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        'at': at,
        'nodes': nodes,
        'seams': seams,
        'services': services,
        'mode': mode,
        'seq': seq,
      };

  static KernelSnapshot fromJson(Map<String, dynamic> j) => KernelSnapshot(
        id: (j['id'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        at: (j['at'] ?? '').toString(),
        nodes: (j['nodes'] is List)
            ? (j['nodes'] as List).whereType<Map>().map(
                (Map<dynamic, dynamic> m) => Map<String, dynamic>.from(m)).toList()
            : <Map<String, dynamic>>[],
        seams: (j['seams'] is List)
            ? (j['seams'] as List).whereType<Map>().map(
                (Map<dynamic, dynamic> m) => Map<String, dynamic>.from(m)).toList()
            : <Map<String, dynamic>>[],
        services: (j['services'] is List)
            ? (j['services'] as List).map((dynamic e) => e.toString()).toList()
            : <String>[],
        mode: (j['mode'] ?? '').toString(),
        seq: (j['seq'] is num) ? (j['seq'] as num).toInt() : 0,
      );
}

Map<String, List<String>> defaultSeamCaps() => <String, List<String>>{
      'core/sandbox': <String>['sandbox:exec'],
      'core/im': <String>['channel:send'],
      'core/mcp': <String>['net:fetch'],
      'core/storage': <String>['storage:write'],
      'core/model': <String>['model:invoke'],
      'core/scheduler': <String>['scheduler:schedule'],
      'core/skills': <String>['skill:invoke'],
      'core/skills/recorded': <String>['skill:invoke'],
      'core/agent-loop': <String>['agent:run'],
      'core/trajectory': <String>['trajectory:write'],
      'ext/hooks': <String>['hooks:invoke'],
      'ui/pages': <String>['ui:open'],
    };

const Set<String> kHighRiskSeams = <String>{
  'core/sandbox',
  'core/im',
  'core/scheduler',
};

const Set<String> kPluginEmitTopics = <String>{
  'session.cell',
  'model.chat',
  'sandbox.exec',
  'agent-loop.observe',
};

bool pluginEmitAllowed(String topic) {
  if (topic.startsWith('kernel.') ||
      topic.startsWith('seam.') ||
      topic.startsWith('plugin.')) {
    return false;
  }
  return kPluginEmitTopics.contains(topic);
}
