library;

import 'dart:convert';
import 'dart:io';

const int kMaxStepsPerSkill = 200;

const int kMaxTargetChars = 512;

const int kMaxParamValueChars = 4096;

const int kMaxParamKeyChars = 128;

const int kMaxParamsPerStep = 32;

const int kMaxSkillNameChars = 120;

const int kMaxSkillDescriptionChars = 1000;

const int kMaxSkillIdChars = 64;

const Set<String> kRecordableActionTypes = <String>{
  'tap',
  'type',
  'open',
  'navigate',
  'select',
  'scroll',
  'shell',
  'file_read',
  'file_write',
  'send_message',
  'call',
  'search',
  'wait',
  'note',
  'screenshot',
};

class SecretScanResult {
  const SecretScanResult(this.isSecret, this.reason);
  final bool isSecret;

  final String reason;
}

abstract final class SkillSecretScanner {
  static final RegExp _authScheme = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]{8,}',
    caseSensitive: false,
  );

  static final RegExp _secretKeyValue = RegExp(
    r'''(?<![A-Za-z0-9_])(api[_-]?key|access[_-]?token|refresh[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|authorization)(["']?\s*[:=]\s*["']?)(?!Bearer\b|Basic\b)([^"'\s,;&}\]]+)''',
    caseSensitive: false,
  );

  static final RegExp _sensitiveKeyName = RegExp(
    r'^(api[_-]?key|access[_-]?token|refresh[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|authorization|private[_-]?key)$',
    caseSensitive: false,
  );

  static final RegExp _tokenPrefix = RegExp(
    r'(sk-proj-|sk-|ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|xox[baprs]-|AKIA[0-9A-Z]{16}|glpat-|hf_|dapi|-----BEGIN [A-Z ]*PRIVATE KEY-----)',
  );

  static final RegExp _jwt = RegExp(
    r'eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+',
  );

  static final RegExp _urlCredentials = RegExp(r'://[^/\s]*:[^/\s@]+@');

  static final RegExp _highEntropy = RegExp(r'^[A-Za-z0-9_\-+=.]{32,}$');

  static bool _isHighEntropy(String value) {
    if (!_highEntropy.hasMatch(value)) return false;
    bool hasUpper = false;
    bool hasLower = false;
    bool hasDigit = false;
    for (int i = 0; i < value.length; i++) {
      final int c = value.codeUnitAt(i);
      if (c >= 65 && c <= 90) {
        hasUpper = true;
      } else if (c >= 97 && c <= 122) {
        hasLower = true;
      } else if (c >= 48 && c <= 57) {
        hasDigit = true;
      }
    }
    return hasUpper && hasLower && hasDigit;
  }

  static SecretScanResult scanText(String text) {
    if (text.isEmpty) return const SecretScanResult(false, '');
    if (_authScheme.hasMatch(text)) {
      return const SecretScanResult(true, 'auth-scheme');
    }
    if (_secretKeyValue.hasMatch(text)) {
      return const SecretScanResult(true, 'sensitive-key-value');
    }
    if (_tokenPrefix.hasMatch(text)) {
      return const SecretScanResult(true, 'token-prefix');
    }
    if (_jwt.hasMatch(text)) {
      return const SecretScanResult(true, 'jwt');
    }
    if (_urlCredentials.hasMatch(text)) {
      return const SecretScanResult(true, 'url-credentials');
    }
    if (_isHighEntropy(text)) {
      return const SecretScanResult(true, 'high-entropy');
    }
    return const SecretScanResult(false, '');
  }

  static SecretScanResult scanParam(String key, String value) {
    if (_sensitiveKeyName.hasMatch(key.trim())) {
      return const SecretScanResult(true, 'sensitive-key-name');
    }
    return scanText(value);
  }

  static String redactForAudit(String text) {
    String out = text.replaceAllMapped(_authScheme, (Match m) => '${m[1]} ***');
    out = out.replaceAllMapped(_urlCredentials, (Match m) => '://***@');
    out = out.replaceAll(_tokenPrefix, '***');
    out = out.replaceAll(_jwt, '***');
    out = out.replaceAllMapped(
      _secretKeyValue,
      (Match m) => '${m[1]}${m[2]}***',
    );
    if (scanText(out).isSecret) return '[已脱敏目标]';
    return out.length > 200 ? '${out.substring(0, 200)}…' : out;
  }
}

class SkillStep {
  SkillStep({
    required this.actionType,
    required this.target,
    Map<String, String>? params,
    String? recordedAt,
  }) : params = Map<String, String>.unmodifiable(params ?? <String, String>{}),
       recordedAt = recordedAt ?? DateTime.now().toIso8601String();

  final String actionType;
  final String target;
  final Map<String, String> params;
  final String recordedAt;

  static List<String> validate({
    required String actionType,
    required String target,
    required Map<String, String> params,
  }) {
    final List<String> errors = <String>[];
    if (!kRecordableActionTypes.contains(actionType)) {
      errors.add('未知动作类型：$actionType');
    }
    final String t = target.trim();
    if (t.isEmpty) {
      errors.add('目标不能为空');
    } else if (t.length > kMaxTargetChars) {
      errors.add('目标过长（${t.length} 字符，上限 $kMaxTargetChars）');
    }
    if (params.length > kMaxParamsPerStep) {
      errors.add('参数过多（${params.length} 个，上限 $kMaxParamsPerStep）');
    }
    params.forEach((String k, String v) {
      if (k.trim().isEmpty) {
        errors.add('参数名不能为空');
      } else if (k.length > kMaxParamKeyChars) {
        errors.add('参数名过长：$k');
      }
      if (v.length > kMaxParamValueChars) {
        errors.add('参数 $k 的值过长（${v.length} 字符，上限 $kMaxParamValueChars）');
      }
    });
    return errors;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'action': actionType,
    'target': target,
    'params': Map<String, String>.from(params),
    'recorded_at': recordedAt,
  };

  factory SkillStep.fromJson(Map<String, dynamic> json) {
    final Map<String, String> p = <String, String>{};
    final Object? raw = json['params'];
    if (raw is Map) {
      raw.forEach((Object? k, Object? v) {
        p[k.toString()] = v?.toString() ?? '';
      });
    }
    return SkillStep(
      actionType: (json['action'] ?? '').toString(),
      target: (json['target'] ?? '').toString(),
      params: p,
      recordedAt: (json['recorded_at'] ?? '').toString(),
    );
  }
}

class RejectedStepAudit {
  RejectedStepAudit({
    required this.actionType,
    required this.target,
    required this.paramKey,
    required this.reason,
    required this.recordedAt,
  });

  final String actionType;
  final String target;

  final String paramKey;

  final String reason;
  final String recordedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'action': actionType,
    'target': target,
    'param_key': paramKey,
    'reason': reason,
    'recorded_at': recordedAt,
  };
}

class Skill {
  Skill({
    required this.id,
    required this.name,
    this.description = '',
    List<SkillStep>? steps,
    this.version = 1,
    String? createdAt,
    this.source = 'recorded',
  }) : steps = List<SkillStep>.unmodifiable(steps ?? const <SkillStep>[]),
       createdAt = createdAt ?? DateTime.now().toIso8601String();

  final String id;
  final String name;
  final String description;
  final List<SkillStep> steps;
  final int version;
  final String createdAt;

  final String source;

  static List<String> validateMeta({
    required String id,
    required String name,
    required String description,
    required int stepCount,
  }) {
    final List<String> errors = <String>[];
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$').hasMatch(id)) {
      errors.add('skill id 非法：$id');
    }
    final String n = name.trim();
    if (n.isEmpty) {
      errors.add('skill 名称不能为空');
    } else if (n.length > kMaxSkillNameChars) {
      errors.add('skill 名称过长（${n.length} 字符，上限 $kMaxSkillNameChars）');
    }
    if (description.length > kMaxSkillDescriptionChars) {
      errors.add(
        'skill 描述过长（${description.length} 字符，上限 $kMaxSkillDescriptionChars）',
      );
    }
    if (stepCount < 0 || stepCount > kMaxStepsPerSkill) {
      errors.add('步骤数非法：$stepCount（上限 $kMaxStepsPerSkill）');
    }
    return errors;
  }

  List<String> validateSteps() {
    final List<String> errors = <String>[];
    for (int i = 0; i < steps.length; i++) {
      final SkillStep s = steps[i];
      for (final String e in SkillStep.validate(
        actionType: s.actionType,
        target: s.target,
        params: s.params,
      )) {
        errors.add('第 ${i + 1} 步：$e');
      }
    }
    return errors;
  }

  Map<String, dynamic> toPluginDescriptor() => <String, dynamic>{
    'plugin_id': 'skill.$id',
    'id': id,
    'name': name,
    'description': description,
    'version': version,
    'steps': steps.length,
    'entry': 'skill.replay',
    'source': source,
    'kind': 'recorded-skill',
    'dry_run_only': true,
    'created_at': createdAt,
  };

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'description': description,
    'version': version,
    'created_at': createdAt,
    'source': source,
    'steps': steps.map((SkillStep s) => s.toJson()).toList(),
  };

  factory Skill.fromJson(Map<String, dynamic> json) {
    final List<SkillStep> steps = <SkillStep>[];
    final Object? raw = json['steps'];
    if (raw is List) {
      for (final Object? e in raw) {
        if (e is Map) {
          steps.add(
            SkillStep.fromJson(
              e.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }
    return Skill(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      steps: steps,
      version: (json['version'] is num) ? (json['version'] as num).toInt() : 1,
      createdAt: (json['created_at'] ?? '').toString(),
      source: (json['source'] ?? 'recorded').toString(),
    );
  }
}

class SkillRecorder {
  bool _recording = false;
  String _name = '';
  String _description = '';
  final List<SkillStep> _steps = <SkillStep>[];
  final List<RejectedStepAudit> _rejected = <RejectedStepAudit>[];

  bool get isRecording => _recording;
  int get currentStepCount => _steps.length;

  List<RejectedStepAudit> get rejectedAudits =>
      List<RejectedStepAudit>.unmodifiable(_rejected);

  Map<String, dynamic> startRecording(String name, {String description = ''}) {
    if (_recording) {
      return <String, dynamic>{'ok': false, 'error': '已在录制中，请先停止当前录制'};
    }
    final String n = name.trim();
    if (n.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '录制名称不能为空'};
    }
    if (n.length > kMaxSkillNameChars) {
      return <String, dynamic>{
        'ok': false,
        'error': '录制名称过长（${n.length} 字符，上限 $kMaxSkillNameChars）',
      };
    }
    if (description.length > kMaxSkillDescriptionChars) {
      return <String, dynamic>{'ok': false, 'error': '录制描述过长'};
    }
    _recording = true;
    _name = n;
    _description = description;
    _steps.clear();
    _rejected.clear();
    return <String, dynamic>{'ok': true, 'name': _name};
  }

  Map<String, dynamic> recordStep(
    String actionType,
    String target, {
    Map<String, String>? params,
  }) {
    if (!_recording) {
      return <String, dynamic>{'ok': false, 'error': '未开始录制'};
    }
    if (_steps.length >= kMaxStepsPerSkill) {
      return <String, dynamic>{
        'ok': false,
        'error': '步骤已达上限 $kMaxStepsPerSkill，拒绝继续记录',
      };
    }
    final Map<String, String> p = params ?? <String, String>{};
    final List<String> errors = SkillStep.validate(
      actionType: actionType,
      target: target,
      params: p,
    );
    if (errors.isNotEmpty) {
      return <String, dynamic>{'ok': false, 'error': errors.join('；')};
    }

    final SecretScanResult targetHit = SkillSecretScanner.scanText(
      target.trim(),
    );
    if (targetHit.isSecret) {
      _rejected.add(
        RejectedStepAudit(
          actionType: actionType,

          target: SkillSecretScanner.redactForAudit(target.trim()),
          paramKey: '',
          reason: targetHit.reason,
          recordedAt: DateTime.now().toIso8601String(),
        ),
      );
      return <String, dynamic>{
        'ok': false,
        'error': '该步目标疑似含密钥（${targetHit.reason}），已拒绝记录',
        'rejected_reason': targetHit.reason,
      };
    }
    for (final MapEntry<String, String> e in p.entries) {
      final SecretScanResult hit = SkillSecretScanner.scanParam(e.key, e.value);
      if (hit.isSecret) {
        _rejected.add(
          RejectedStepAudit(
            actionType: actionType,
            target: target.trim(),
            paramKey: e.key,
            reason: hit.reason,
            recordedAt: DateTime.now().toIso8601String(),
          ),
        );
        return <String, dynamic>{
          'ok': false,
          'error': '参数 ${e.key} 疑似含密钥（${hit.reason}），已拒绝记录该步',
          'rejected_reason': hit.reason,
        };
      }
    }
    _steps.add(
      SkillStep(
        actionType: actionType,
        target: target.trim(),
        params: Map<String, String>.from(p),
      ),
    );
    return <String, dynamic>{'ok': true, 'steps': _steps.length};
  }

  Map<String, dynamic> stopRecording() {
    if (!_recording) {
      return <String, dynamic>{'ok': false, 'error': '未开始录制'};
    }
    _recording = false;
    if (_steps.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '未录到任何步骤，不产出空 skill'};
    }
    final Skill skill = Skill(
      id: _newId(),
      name: _name,
      description: _description,
      steps: List<SkillStep>.from(_steps),
      version: 1,
      source: 'recorded',
    );
    _steps.clear();
    return <String, dynamic>{'ok': true, 'skill': skill};
  }

  Map<String, dynamic> cancelRecording() {
    if (!_recording) {
      return <String, dynamic>{'ok': false, 'error': '未开始录制'};
    }
    _recording = false;
    _steps.clear();
    _rejected.clear();
    return <String, dynamic>{'ok': true, 'cancelled': true};
  }

  static String _newId() => 'skill-${DateTime.now().microsecondsSinceEpoch}';
}

abstract final class SkillReplay {
  static String describeStep(int index, SkillStep step) {
    final String params = step.params.isEmpty
        ? ''
        : '（${step.params.keys.join('、')}）';
    return '第 ${index + 1} 步：${step.actionType} ${step.target}$params';
  }

  static Map<String, dynamic> dryRun(Skill skill) {
    final List<Map<String, dynamic>> steps = <Map<String, dynamic>>[];
    bool allValid = true;
    for (int i = 0; i < skill.steps.length; i++) {
      final SkillStep s = skill.steps[i];
      final List<String> errors = SkillStep.validate(
        actionType: s.actionType,
        target: s.target,
        params: s.params,
      );
      if (errors.isNotEmpty) allValid = false;
      steps.add(<String, dynamic>{
        'index': i,
        'action': s.actionType,
        'target': s.target,
        'params': Map<String, String>.from(s.params),
        'description': describeStep(i, s),
        'valid': errors.isEmpty,
        if (errors.isNotEmpty) 'errors': errors,
      });
    }
    return <String, dynamic>{
      'ok': allValid,
      'executed': false,
      'mode': 'dry-run',
      'skill_id': skill.id,
      'skill_name': skill.name,
      'steps': steps,
      'note': '回放仅做校验与 dry-run 描述，不执行任何真实操作，不发消息、不扫码',
    };
  }
}

typedef SkillLibraryWriter =
    Future<Map<String, dynamic>> Function(String guestPath, String content);

class SkillStore {
  SkillStore(
    this.dir, {
    this.saveViaProvider,
    this.guestPath = libraryGuestPath,
  });

  static const String libraryGuestPath = '/workspace/skills/skills.json';

  final Directory dir;

  final SkillLibraryWriter? saveViaProvider;

  final String guestPath;

  static const String fileName = 'skills.json';

  File get _file => File('${dir.path}/$fileName');

  String lastWarning = '';

  final Map<String, Skill> _skills = <String, Skill>{};
  bool _loaded = false;

  List<Skill> get all => List<Skill>.unmodifiable(_skills.values);

  Future<List<Skill>> load() async {
    _skills.clear();
    lastWarning = '';
    final File f = _file;
    if (!await f.exists()) {
      _loaded = true;
      return all;
    }
    String raw;
    try {
      raw = await f.readAsString();
    } on Object catch (e) {
      lastWarning = 'skill 库读取失败（$e），从空态开始';
      _loaded = true;
      return all;
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException('顶层不是对象');
      final Object? list = decoded['skills'];
      if (list is! List) throw const FormatException('缺少 skills 列表');
      for (final Object? e in list) {
        if (e is! Map) continue;
        try {
          final Skill s = Skill.fromJson(
            e.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
          );
          if (s.id.isEmpty) continue;
          _skills[s.id] = s;
        } on Object {
          continue;
        }
      }
    } on Object catch (e) {
      _skills.clear();
      lastWarning = 'skill 库文件损坏（$e），从空态开始';
      try {
        final File corrupt = File(
          '${f.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}',
        );
        await f.rename(corrupt.path);
      } on Object {}
    }
    _loaded = true;
    return all;
  }

  Future<void> _ensureLoaded() async {
    if (!_loaded) await load();
  }

  String _encode() {
    final Map<String, dynamic> doc = <String, dynamic>{
      'version': 1,
      'updated_at': DateTime.now().toIso8601String(),
      'skills': _skills.values.map((Skill s) => s.toJson()).toList(),
    };
    return jsonEncode(doc);
  }

  Future<bool> _verifySaved(String encoded) async {
    try {
      if (!await _file.exists()) return false;
      return await _file.readAsString() == encoded;
    } on Object {
      return false;
    }
  }

  Future<Map<String, dynamic>> _save() async {
    final String encoded = _encode();
    if (saveViaProvider != null) {
      bool providerOk = false;
      try {
        final Map<String, dynamic> r = await saveViaProvider!(
          guestPath,
          encoded,
        );
        providerOk = r['ok'] == true && await _verifySaved(encoded);
      } on Object {
        providerOk = false;
      }
      if (providerOk) {
        return <String, dynamic>{
          'ok': true,
          'via': 'provider',
          'count': _skills.length,
        };
      }
      final Map<String, dynamic> local = await _saveLocal(encoded);
      if (local['ok'] == true) local['via'] = 'local-fallback';
      return local;
    }
    return _saveLocal(encoded);
  }

  Future<Map<String, dynamic>> _saveLocal(String encoded) async {
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
      final File tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(encoded, flush: true);
      try {
        await Process.run('chmod', <String>['600', tmp.path]);
      } on Object {}
      await tmp.rename(_file.path);
      return <String, dynamic>{'ok': true, 'count': _skills.length};
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': 'skill 库保存失败：$e'};
    }
  }

  Future<Map<String, dynamic>> put(Skill skill) async {
    await _ensureLoaded();
    final List<String> errors = Skill.validateMeta(
      id: skill.id,
      name: skill.name,
      description: skill.description,
      stepCount: skill.steps.length,
    )..addAll(skill.validateSteps());
    if (errors.isNotEmpty) {
      return <String, dynamic>{'ok': false, 'error': errors.join('；')};
    }
    _skills[skill.id] = skill;
    final Map<String, dynamic> saved = await _save();
    if (saved['ok'] != true) {
      _skills.remove(skill.id);
      return saved;
    }
    return <String, dynamic>{
      'ok': true,
      'id': skill.id,
      if (saved['via'] != null) 'via': saved['via'],
    };
  }

  Future<Skill?> get(String id) async {
    await _ensureLoaded();
    return _skills[id];
  }

  Future<List<Skill>> list() async {
    await _ensureLoaded();
    return all;
  }

  Future<Map<String, dynamic>> delete(String id) async {
    await _ensureLoaded();
    if (!_skills.containsKey(id)) {
      return <String, dynamic>{'ok': false, 'error': 'skill 不存在：$id'};
    }
    final Skill removed = _skills.remove(id)!;
    final Map<String, dynamic> saved = await _save();
    if (saved['ok'] != true) {
      _skills[id] = removed;
      return saved;
    }
    return <String, dynamic>{
      'ok': true,
      'deleted': id,
      if (saved['via'] != null) 'via': saved['via'],
    };
  }

  Future<Map<String, dynamic>> rename(String id, String newName) async {
    await _ensureLoaded();
    final Skill? existing = _skills[id];
    if (existing == null) {
      return <String, dynamic>{'ok': false, 'error': 'skill 不存在：$id'};
    }
    final String n = newName.trim();
    if (n.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '新名称不能为空'};
    }
    if (n.length > kMaxSkillNameChars) {
      return <String, dynamic>{'ok': false, 'error': '新名称过长'};
    }
    final Skill renamed = Skill(
      id: existing.id,
      name: n,
      description: existing.description,
      steps: existing.steps,
      version: existing.version,
      createdAt: existing.createdAt,
      source: existing.source,
    );
    _skills[id] = renamed;
    final Map<String, dynamic> saved = await _save();
    if (saved['ok'] != true) {
      _skills[id] = existing;
      return saved;
    }
    return <String, dynamic>{
      'ok': true,
      'id': id,
      'name': n,
      if (saved['via'] != null) 'via': saved['via'],
    };
  }
}
