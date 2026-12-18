import 'dart:async';
import 'dart:math';

// ignore: avoid_relative_lib_imports
import 'approval_gate.dart';

// ignore: avoid_relative_lib_imports
import 'secret_patterns.dart';

enum SubAgentStatus { active, paused, stopped }

class SubAgentRecord {
  SubAgentRecord({
    required this.id,
    required this.name,
    required this.model,
    this.group = 'default',
    this.instruction = '',
    this.instructionVersion = 1,
    this.status = SubAgentStatus.active,
    this.isSuper = false,
    String? createdAt,
    String? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now().toIso8601String(),
       updatedAt = updatedAt ?? DateTime.now().toIso8601String();

  final String id;
  String name;
  String model;
  String group;

  String instruction;

  int instructionVersion;
  SubAgentStatus status;

  final bool isSuper;

  final String createdAt;
  String updatedAt;

  Map<String, dynamic> toSummary() => <String, dynamic>{
    'id': id,
    'name': name,
    'model': model,
    'group': group,
    'instruction_version': instructionVersion,
    'status': status.name,
    'is_super': isSuper,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  Map<String, dynamic> toJson() => <String, dynamic>{
    ...toSummary(),
    'instruction': instruction,
  };

  static SubAgentRecord fromJson(Map<String, dynamic> m) {
    final SubAgentRecord r = SubAgentRecord(
      id: (m['id'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      model: (m['model'] ?? '').toString(),
      group: (m['group'] ?? 'default').toString(),
      instruction: (m['instruction'] ?? '').toString(),
      instructionVersion: (m['instruction_version'] is num)
          ? (m['instruction_version'] as num).toInt()
          : 1,
      status: SubAgentStatus.values.firstWhere(
        (SubAgentStatus s) => s.name == (m['status'] ?? '').toString(),
        orElse: () => SubAgentStatus.active,
      ),
      isSuper: m['is_super'] == true,
      createdAt: (m['created_at'] ?? '').toString(),
      updatedAt: (m['updated_at'] ?? '').toString(),
    );
    return r;
  }
}

class SecretScanResult {
  const SecretScanResult(this.found, this.pattern);
  final bool found;

  final String pattern;
}

abstract final class SecretScanner {
  static final RegExp _authScheme = SecretPatterns.authScheme;

  static final RegExp _secretKeyValue = SecretPatterns.secretKeyValue;

  static final RegExp _tokenPrefix = SecretPatterns.tokenPrefix;

  static final RegExp _privateKeyHeader = SecretPatterns.privateKeyHeader;

  static SecretScanResult scan(String text) {
    if (text.isEmpty) return const SecretScanResult(false, '');
    if (_authScheme.hasMatch(text)) {
      return const SecretScanResult(true, 'bearer_auth');
    }
    if (_secretKeyValue.hasMatch(text)) {
      return const SecretScanResult(true, 'secret_key_value');
    }
    if (_tokenPrefix.hasMatch(text)) {
      return const SecretScanResult(true, 'token_prefix');
    }
    if (_privateKeyHeader.hasMatch(text)) {
      return const SecretScanResult(true, 'private_key');
    }
    return const SecretScanResult(false, '');
  }
}

typedef AgentAuditSink =
    Future<void> Function({
      required String action,
      required String decision,
      required String actor,
      required String detail,
    });

abstract class RoutineScheduler {
  Future<Map<String, dynamic>> createRoutine({
    required String name,
    required String prompt,
    required List<String> crons,
    String? modelId,
    String timezone = 'local',
  });
}

class AgentRegistry {
  AgentRegistry({required this.superAgentId});

  final String superAgentId;

  final Map<String, SubAgentRecord> _agents = <String, SubAgentRecord>{};

  bool contains(String id) => _agents.containsKey(id);

  SubAgentRecord? get(String id) => _agents[id];

  bool hasManagementRights(String agentId) =>
      agentId == superAgentId && _agents[agentId]?.isSuper == true;

  static const List<String> managementTools = <String>[
    'listAgents',
    'groupAgents',
    'registerAgent',
    'unregisterAgent',
    'updateInstruction',
    'updateModel',
    'scheduleRoutine',
  ];

  List<String> toolsFor(String agentId) => hasManagementRights(agentId)
      ? List<String>.of(managementTools)
      : <String>[];

  Map<String, dynamic> register(
    SubAgentRecord agent, {
    required String actorId,
  }) {
    if (actorId != superAgentId && actorId != 'system') {
      return <String, dynamic>{
        'ok': false,
        'error': '无管理权：只有 super agent 可以注册子 agent',
      };
    }
    if (agent.id.trim().isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '子 agent id 不能为空'};
    }
    if (agent.name.trim().isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '子 agent 名称不能为空'};
    }
    if (agent.isSuper && agent.id != superAgentId) {
      return <String, dynamic>{
        'ok': false,
        'error': '只有 super agent 本身可以持有管理权，子 agent 不可登记为 super',
      };
    }
    if (_agents.containsKey(agent.id)) {
      return <String, dynamic>{'ok': false, 'error': '子 agent ${agent.id} 已注册'};
    }
    _agents[agent.id] = agent;
    return <String, dynamic>{'ok': true, 'agent': agent.toSummary()};
  }

  Map<String, dynamic> unregister(String id, {required String actorId}) {
    if (actorId != superAgentId) {
      return <String, dynamic>{
        'ok': false,
        'error': '无管理权：只有 super agent 可以注销子 agent',
      };
    }
    if (id == superAgentId) {
      return <String, dynamic>{'ok': false, 'error': 'super agent 不可注销自身'};
    }
    final SubAgentRecord? removed = _agents.remove(id);
    if (removed == null) {
      return <String, dynamic>{'ok': false, 'error': '子 agent $id 不存在'};
    }
    return <String, dynamic>{'ok': true, 'agent': removed.toSummary()};
  }

  List<Map<String, dynamic>> list({String? group}) {
    final List<SubAgentRecord> all = _agents.values.toList()
      ..sort((SubAgentRecord a, SubAgentRecord b) => a.id.compareTo(b.id));
    return all
        .where((SubAgentRecord a) => group == null || a.group == group)
        .map((SubAgentRecord a) => a.toSummary())
        .toList();
  }

  Map<String, List<Map<String, dynamic>>> groupBy() {
    final Map<String, List<Map<String, dynamic>>> out =
        <String, List<Map<String, dynamic>>>{};
    for (final Map<String, dynamic> s in list()) {
      final String g = (s['group'] ?? 'default').toString();
      out.putIfAbsent(g, () => <Map<String, dynamic>>[]).add(s);
    }
    return out;
  }

  List<Map<String, dynamic>> toJson() =>
      _agents.values.map((SubAgentRecord a) => a.toJson()).toList();

  void loadJson(List<Map<String, dynamic>> items) {
    _agents.clear();
    for (final Map<String, dynamic> m in items) {
      final SubAgentRecord r = SubAgentRecord.fromJson(m);
      if (r.id.isNotEmpty) _agents[r.id] = r;
    }
  }
}

class AgentManager {
  AgentManager({
    required this.registry,
    required this.gate,
    required this.audit,
    this.scheduler,
    this.superAgentId = 'super',
    this.superAgentName = 'Super Agent',
    this.superAgentModel = '',
    this.clock,
  }) {
    registry.register(
      SubAgentRecord(
        id: superAgentId,
        name: superAgentName,
        model: superAgentModel,
        group: 'super',
        isSuper: true,
      ),
      actorId: 'system',
    );
  }

  static const String categoryAgentInstruction = 'agent_instruction';

  static const int secretHitThreshold = 3;
  static const Duration secretHitWindow = Duration(seconds: 60);
  static const Duration secretPause = Duration(seconds: 60);

  final Map<String, List<DateTime>> _secretHits = <String, List<DateTime>>{};
  final Map<String, DateTime> _secretPausedUntil = <String, DateTime>{};

  final AgentRegistry registry;
  final ApprovalGate gate;
  final AgentAuditSink audit;
  final RoutineScheduler? scheduler;
  final String superAgentId;
  final String superAgentName;
  final String superAgentModel;

  final DateTime Function()? clock;

  DateTime _now() => clock?.call() ?? DateTime.now();

  String _newId() {
    final int now = DateTime.now().microsecondsSinceEpoch;
    final int salt = Random.secure().nextInt(1 << 32);
    return 'agent-${now.toRadixString(36)}-$salt';
  }

  Map<String, dynamic> _noRights(String tool) => <String, dynamic>{
    'ok': false,
    'error': '无管理权：$tool 只对 super agent 开放，子 agent 没有任何管理工具',
  };

  Future<void> _audit(
    String action,
    String decision,
    String actor,
    String detail,
  ) async {
    try {
      await audit(
        action: action,
        decision: decision,
        actor: actor,
        detail: detail,
      );
    } on Object catch (e) {
      // ignore: avoid_print
      print('[agent_manager] 审计写入失败（已忽略，不阻断管理动作）：$e');
    }
  }

  Future<bool> _recordSecretHit(String callerId) async {
    final DateTime now = _now();
    final List<DateTime> hits = _secretHits.putIfAbsent(
      callerId,
      () => <DateTime>[],
    );
    hits.add(now);
    hits.removeWhere((DateTime t) => now.difference(t) > secretHitWindow);
    if (hits.length < secretHitThreshold) return false;

    hits.clear();
    _secretPausedUntil[callerId] = now.add(secretPause);
    await _audit(
      'agent.secret_probing',
      'denied',
      callerId,
      'caller=$callerId hits=$secretHitThreshold '
          'window_s=${secretHitWindow.inSeconds} '
          'pause_until=${_secretPausedUntil[callerId]!.toIso8601String()}',
    );
    return true;
  }

  bool _isSecretPaused(String callerId) {
    final DateTime? until = _secretPausedUntil[callerId];
    if (until == null) return false;
    if (!_now().isBefore(until)) {
      _secretPausedUntil.remove(callerId);
      return false;
    }
    return true;
  }

  int _pauseRemainingSeconds(String callerId) {
    final DateTime? until = _secretPausedUntil[callerId];
    if (until == null) return 0;
    final int s = until.difference(_now()).inSeconds;
    return s > 0 ? s : 0;
  }

  Map<String, dynamic> _secretPaused(String callerId) => <String, dynamic>{
    'ok': false,
    'error':
        '调用方因连续密钥命中已被暂停管理写操作，'
        '请 ${_pauseRemainingSeconds(callerId)} 秒后重试',
    'secret_paused': true,
    'retry_after_s': _pauseRemainingSeconds(callerId),
  };

  Future<Map<String, dynamic>> registerAgent({
    required String callerId,
    required String name,
    required String model,
    String group = 'default',
    String instruction = '',
  }) async {
    if (!registry.hasManagementRights(callerId)) {
      return _noRights('registerAgent');
    }
    if (_isSecretPaused(callerId)) {
      return _secretPaused(callerId);
    }
    final SecretScanResult secret = SecretScanner.scan(instruction);
    if (secret.found) {
      await _audit(
        'agent.register',
        'denied',
        callerId,
        'name_len=${name.length} secret_pattern=${secret.pattern}',
      );
      await _recordSecretHit(callerId);
      return <String, dynamic>{
        'ok': false,
        'error': '指令含疑似密钥内容（${secret.pattern}），已拒绝注册并记审计',
      };
    }
    final SubAgentRecord agent = SubAgentRecord(
      id: _newId(),
      name: name.trim(),
      model: model.trim(),
      group: group.trim().isEmpty ? 'default' : group.trim(),
      instruction: instruction,
    );
    final Map<String, dynamic> r = registry.register(agent, actorId: callerId);
    if (r['ok'] == true) {
      await _audit(
        'agent.register',
        'allowed',
        callerId,
        'target=${agent.id} group=${agent.group} model=${agent.model}',
      );
    }
    return r;
  }

  Future<Map<String, dynamic>> unregisterAgent({
    required String callerId,
    required String targetId,
  }) async {
    if (!registry.hasManagementRights(callerId)) {
      return _noRights('unregisterAgent');
    }
    if (_isSecretPaused(callerId)) {
      return _secretPaused(callerId);
    }
    final Map<String, dynamic> r = registry.unregister(
      targetId,
      actorId: callerId,
    );
    if (r['ok'] == true) {
      await _audit('agent.unregister', 'allowed', callerId, 'target=$targetId');
    }
    return r;
  }

  Map<String, dynamic> listAgents(String callerId, {String? group}) {
    if (!registry.hasManagementRights(callerId)) {
      return _noRights('listAgents');
    }
    return <String, dynamic>{'ok': true, 'agents': registry.list(group: group)};
  }

  Map<String, dynamic> groupAgents(String callerId) {
    if (!registry.hasManagementRights(callerId)) {
      return _noRights('groupAgents');
    }
    return <String, dynamic>{'ok': true, 'groups': registry.groupBy()};
  }

  Future<Map<String, dynamic>> updateInstruction({
    required String callerId,
    required String targetId,
    required String newInstruction,
    required int expectedVersion,
  }) async {
    if (!registry.hasManagementRights(callerId)) {
      return _noRights('updateInstruction');
    }
    if (_isSecretPaused(callerId)) {
      return _secretPaused(callerId);
    }
    final SubAgentRecord? target = registry.get(targetId);
    if (target == null) {
      return <String, dynamic>{'ok': false, 'error': '子 agent $targetId 不存在'};
    }
    if (targetId == superAgentId) {
      return <String, dynamic>{
        'ok': false,
        'error': '不可通过管理工具改 super agent 自身的指令',
      };
    }
    final SecretScanResult secret = SecretScanner.scan(newInstruction);
    if (secret.found) {
      await _audit(
        'agent.update_instruction',
        'denied',
        callerId,
        'target=$targetId version=$expectedVersion '
            'len=${newInstruction.length} secret_pattern=${secret.pattern}',
      );
      await _recordSecretHit(callerId);
      return <String, dynamic>{
        'ok': false,
        'error': '新指令含疑似密钥内容（${secret.pattern}），已拒绝并记审计',
      };
    }
    if (expectedVersion != target.instructionVersion) {
      return <String, dynamic>{
        'ok': false,
        'error':
            '指令版本冲突：期望 v$expectedVersion，当前 '
            'v${target.instructionVersion}，请刷新后重试',
        'expected_version': expectedVersion,
        'current_version': target.instructionVersion,
      };
    }
    final String subject = 'instruction-v$expectedVersion';
    final bool approved = await gate.consumeApproval(
      categoryAgentInstruction,
      key: targetId,
      subject: subject,
    );
    if (!approved) {
      final Map<String, dynamic> pending = await gate.requestApproval(
        category: categoryAgentInstruction,
        key: targetId,
        subject: subject,

        detail:
            'target=$targetId version=$expectedVersion '
            'new_len=${newInstruction.length}',
        actor: callerId,
      );
      await _audit(
        'agent.update_instruction',
        'needs_approval',
        callerId,
        'target=$targetId version=$expectedVersion '
            'approval_id=${pending['id'] ?? ''}',
      );
      return <String, dynamic>{
        'ok': false,
        'needs_approval': true,
        'approval_id': pending['id'],
        'error':
            '改他人指令需审批：已生成审批卡 ${pending['id'] ?? ''}，'
            '批准后请用同一版本号重试',
        'target': targetId,
        'expected_version': expectedVersion,
      };
    }
    target.instruction = newInstruction;
    target.instructionVersion += 1;
    target.updatedAt = DateTime.now().toIso8601String();
    await _audit(
      'agent.update_instruction',
      'allowed',
      callerId,
      'target=$targetId version=$expectedVersion '
          'new_version=${target.instructionVersion} '
          'len=${newInstruction.length}',
    );
    return <String, dynamic>{
      'ok': true,
      'target': targetId,
      'instruction_version': target.instructionVersion,
    };
  }

  Future<Map<String, dynamic>> updateModel({
    required String callerId,
    required String targetId,
    required String model,
  }) async {
    if (!registry.hasManagementRights(callerId)) {
      return _noRights('updateModel');
    }
    if (_isSecretPaused(callerId)) {
      return _secretPaused(callerId);
    }
    final SubAgentRecord? target = registry.get(targetId);
    if (target == null) {
      return <String, dynamic>{'ok': false, 'error': '子 agent $targetId 不存在'};
    }
    final String next = model.trim();
    if (next.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '模型名不能为空'};
    }
    final SecretScanResult secret = SecretScanner.scan(next);
    if (secret.found) {
      await _audit(
        'agent.update_model',
        'denied',
        callerId,
        'target=$targetId secret_pattern=${secret.pattern}',
      );
      await _recordSecretHit(callerId);
      return <String, dynamic>{
        'ok': false,
        'error': '模型名含疑似密钥内容（${secret.pattern}），已拒绝并记审计',
      };
    }
    final String previous = target.model;
    target.model = next;
    target.updatedAt = DateTime.now().toIso8601String();
    await _audit(
      'agent.update_model',
      'allowed',
      callerId,
      'target=$targetId from=$previous to=$next',
    );
    return <String, dynamic>{
      'ok': true,
      'target': targetId,
      'model': next,
      'previous_model': previous,
    };
  }

  Future<Map<String, dynamic>> scheduleRoutine({
    required String callerId,
    required String targetId,
    required String name,
    required String prompt,
    required List<String> crons,
    String timezone = 'local',
  }) async {
    if (!registry.hasManagementRights(callerId)) {
      return _noRights('scheduleRoutine');
    }
    if (_isSecretPaused(callerId)) {
      return _secretPaused(callerId);
    }
    final SubAgentRecord? target = registry.get(targetId);
    if (target == null) {
      return <String, dynamic>{'ok': false, 'error': '子 agent $targetId 不存在'};
    }
    final RoutineScheduler? sched = scheduler;
    if (sched == null) {
      return <String, dynamic>{'ok': false, 'error': '未接入例程调度器，无法排例程'};
    }
    final SecretScanResult secret = SecretScanner.scan(prompt);
    if (secret.found) {
      await _audit(
        'agent.schedule_routine',
        'denied',
        callerId,
        'target=$targetId secret_pattern=${secret.pattern}',
      );
      await _recordSecretHit(callerId);
      return <String, dynamic>{
        'ok': false,
        'error': '例程提示词含疑似密钥内容（${secret.pattern}），已拒绝并记审计',
      };
    }
    if (crons.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '例程时间表不能为空'};
    }
    final Map<String, dynamic> created = await sched.createRoutine(
      name: name,
      prompt: prompt,
      crons: crons,
      modelId: target.model,
      timezone: timezone,
    );
    if (created['ok'] != true) {
      await _audit(
        'agent.schedule_routine',
        'denied',
        callerId,
        'target=$targetId reason=${created['error'] ?? 'create failed'}',
      );
      return <String, dynamic>{
        'ok': false,
        'error': '创建例程失败：${created['error'] ?? '未知错误'}',
      };
    }
    final Map<String, dynamic> routine = created['routine'] is Map
        ? Map<String, dynamic>.from(created['routine'] as Map)
        : <String, dynamic>{};
    await _audit(
      'agent.schedule_routine',
      'allowed',
      callerId,
      'target=$targetId routine=${routine['id'] ?? ''} model=${target.model}',
    );
    return <String, dynamic>{
      'ok': true,
      'target': targetId,
      'routine': routine,
    };
  }

  Future<List<Map<String, dynamic>>> listPendingApprovals() =>
      gate.listPending();
}
