import 'dart:convert';
import 'dart:io';

import 'context_budget.dart';

class MemoryScope {
  static const String private = 'private';
  static const String shared = 'shared';
}

class MemoryFact {
  MemoryFact({
    required this.id,
    required this.text,
    this.source = '',
    this.scope = MemoryScope.private,
    this.tags = const <String>[],
    DateTime? createdAt,
    this.sharedBy = '',
    DateTime? sharedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        sharedAt = sharedAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  final String id;
  final String text;
  final String source;
  final String scope;
  final List<String> tags;
  final DateTime createdAt;

  final String sharedBy;

  final DateTime sharedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'text': text,
        'source': source,
        'scope': scope,
        'tags': tags,
        'created_at': createdAt.millisecondsSinceEpoch / 1000.0,
        if (sharedBy.isNotEmpty) 'shared_by': sharedBy,
        if (sharedAt.millisecondsSinceEpoch > 0)
          'shared_at': sharedAt.millisecondsSinceEpoch / 1000.0,
      };

  factory MemoryFact.fromJson(Map<String, dynamic> json) {
    double asDouble(Object? v) {
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? 0;
      return 0;
    }

    final Object? rawTags = json['tags'];
    return MemoryFact(
      id: json['id']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      source: json['source']?.toString() ?? '',
      scope: json['scope']?.toString() ?? MemoryScope.private,
      tags: rawTags is List
          ? rawTags.map((Object? e) => e.toString()).toList()
          : const <String>[],
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (asDouble(json['created_at']) * 1000).round(),
      ),
      sharedBy: json['shared_by']?.toString() ?? '',
      sharedAt: DateTime.fromMillisecondsSinceEpoch(
        (asDouble(json['shared_at']) * 1000).round(),
      ),
    );
  }
}

class MemorySaveResult {
  const MemorySaveResult({required this.ok, this.fact, this.reason = 'ok'});

  final bool ok;
  final MemoryFact? fact;

  final String reason;
}

class MemoryForgetResult {
  const MemoryForgetResult({
    required this.ok,
    this.deleted = 0,
    this.ids = const <String>[],
  });

  final bool ok;
  final int deleted;
  final List<String> ids;
}

abstract final class MemorySecretRedactor {
  static final RegExp _authScheme = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]+',
    caseSensitive: false,
  );

  static final RegExp _secretKeyValue = RegExp(
    r'''(?<![A-Za-z0-9_])(api[_-]?key|access[_-]?token|refresh[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|authorization)(["']?\s*[:=]\s*["']?)(?!Bearer\b|Basic\b)([^"'\s,;&}\]]+)''',
    caseSensitive: false,
  );

  static final RegExp _bareToken = RegExp(
    r'\b(?:sk-[A-Za-z0-9-]{8,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|'
    r'xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|'
    r'glpat-[A-Za-z0-9_-]{10,})\b',
  );

  static String redact(String input) {
    if (input.isEmpty) return input;
    final String withoutSchemes = input.replaceAllMapped(
      _authScheme,
      (Match m) => '${m[1]} ***',
    );
    return withoutSchemes.replaceAllMapped(
      _secretKeyValue,
      (Match m) => '${m[1]}${m[2]}***',
    );
  }

  static bool containsSecret(String input) {
    if (input.isEmpty) return false;
    if (redact(input) != input) return true;
    return _bareToken.hasMatch(input);
  }
}

class MemoryStore {
  MemoryStore(this.root, {this.botId = 'tangram', this.onAudit});

  final Directory root;

  final String botId;

  final void Function(String action, String decision, String detail)? onAudit;

  static const String _file = 'memory_layers.json';
  static const int maxPointChars = 120;
  static const int maxPointsPerSession = 20;
  static const int maxFactChars = 2000;
  static const int maxFacts = 5000;

  File get _dataFile => File('${root.path}/$_file');

  bool _loaded = false;
  int _seq = 0;
  bool _learn = true;
  bool _remember = true;
  final List<MemoryFact> _facts = <MemoryFact>[];
  final Map<String, Map<String, dynamic>> _sessions =
      <String, Map<String, dynamic>>{};

  Future<void> _writeChain = Future<void>.value();

  bool get learn => _learn;
  bool get remember => _remember;

  Future<void> setLearn(bool value) async {
    await _load();
    _learn = value;
    await _save();
  }

  Future<void> setRemember(bool value) async {
    await _load();
    _remember = value;
    await _save();
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    final File file = _dataFile;
    try {
      if (!await file.exists()) {
        await _save();
        return;
      }
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final Map<String, dynamic> raw = decoded.map(
        (Object? k, Object? v) => MapEntry(k.toString(), v),
      );
      if (raw['learn'] is bool) _learn = raw['learn'] as bool;
      if (raw['remember'] is bool) _remember = raw['remember'] as bool;
      final Object? facts = raw['facts'];
      if (facts is List) {
        for (final Object? item in facts) {
          if (item is! Map) continue;
          try {
            final MemoryFact fact = MemoryFact.fromJson(
              item.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
            );
            if (fact.id.isNotEmpty && fact.text.isNotEmpty) {
              _facts.add(fact);
            }
          } on Object {
            continue;
          }
        }
      }
      final Object? sessions = raw['sessions'];
      if (sessions is Map) {
        sessions.forEach((Object? key, Object? value) {
          if (value is! Map) return;
          final Object? points = value['points'];
          if (points is! List) return;
          _sessions[key.toString()] = <String, dynamic>{
            'points': points
                .map((Object? e) => e.toString())
                .take(maxPointsPerSession)
                .toList(),
            'turns':
                value['turns'] is num ? (value['turns'] as num).toInt() : 0,
            'updated_at': value['updated_at'] is num
                ? (value['updated_at'] as num).toDouble()
                : 0.0,
          };
        });
      }
    } on Object catch (e) {
      stderr.writeln('[memory] 记忆文件损坏，已从空态开始：$e');
    }
  }

  Future<bool> _save() {
    final Future<bool> chained = _writeChain.then((_) => _saveNow());
    _writeChain = chained.then<void>((bool _) {}, onError: (Object _) {});
    return chained;
  }

  Future<bool> _saveNow() async {
    final Map<String, dynamic> doc = <String, dynamic>{
      'version': 1,
      'learn': _learn,
      'remember': _remember,
      'facts': _facts.map((MemoryFact f) => f.toJson()).toList(),
      'sessions': _sessions,
      'updated_at': DateTime.now().millisecondsSinceEpoch / 1000.0,
    };
    final File file = _dataFile;
    try {
      await file.parent.create(recursive: true);
      final File tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(doc), flush: true);
      await tmp.rename(file.path);
      if (!Platform.isWindows) {
        try {
          Process.runSync('chmod', <String>['600', file.path]);
        } on Object {}
      }
      return true;
    } on Object catch (e) {
      stderr.writeln('[memory] 写盘失败：$e');
      return false;
    }
  }

  Future<bool> learnTurn(String sessionKey, String role, String text) async {
    final String key =
        sessionKey.trim().isEmpty ? 'default' : sessionKey.trim();
    final String src = text.trim();
    if (src.isEmpty) return false;
    await _load();
    if (!_learn) return false;
    if (MemorySecretRedactor.containsSecret(src)) return false;
    String point = src.replaceAll('\n', ' ').trim();
    if (point.length > maxPointChars) {
      point = '${point.substring(0, maxPointChars)}…';
    }
    point = '${role.isEmpty ? 'user' : role}: $point';
    final Map<String, dynamic> session = _sessions.putIfAbsent(
      key,
      () => <String, dynamic>{
        'points': <String>[],
        'turns': 0,
        'updated_at': 0.0,
      },
    );
    final List<String> points =
        (session['points'] as List).map((Object? e) => e.toString()).toList();
    if (points.isNotEmpty && points.last == point) return false;
    points.add(point);
    if (points.length > maxPointsPerSession) {
      points.removeRange(0, points.length - maxPointsPerSession);
    }
    session['points'] = points;
    session['turns'] =
        (session['turns'] is num ? (session['turns'] as num).toInt() : 0) + 1;
    session['updated_at'] = DateTime.now().millisecondsSinceEpoch / 1000.0;
    await _save();
    return true;
  }

  Future<List<String>> sessionSummary(String sessionKey) async {
    final String key =
        sessionKey.trim().isEmpty ? 'default' : sessionKey.trim();
    await _load();
    final Map<String, dynamic>? session = _sessions[key];
    if (session == null) return <String>[];
    return (session['points'] as List? ?? <dynamic>[])
        .map((Object? e) => e.toString())
        .toList();
  }

  Future<bool> clearSession(String sessionKey) async {
    final String key =
        sessionKey.trim().isEmpty ? 'default' : sessionKey.trim();
    await _load();
    if (!_sessions.containsKey(key)) return false;
    _sessions.remove(key);
    await _save();
    return true;
  }

  String _nextId() {
    _seq++;
    return 'fact-${DateTime.now().microsecondsSinceEpoch}-$_seq';
  }

  Future<MemorySaveResult> saveFact(
    String text, {
    String source = '',
    List<String> tags = const <String>[],
    String scope = MemoryScope.private,
    bool shared = false,
    String? botId,
  }) async {
    final String content = text.trim();
    await _load();
    if (!_remember) {
      _audit('fact_save_rejected', 'denied', 'remember-off');
      return const MemorySaveResult(ok: false, reason: 'remember-off');
    }
    if (content.isEmpty) {
      return const MemorySaveResult(ok: false, reason: 'empty');
    }
    if (content.length > maxFactChars) {
      return const MemorySaveResult(ok: false, reason: 'too-long');
    }
    if (MemorySecretRedactor.containsSecret(content)) {
      _audit('fact_save_rejected', 'denied', 'secret-rejected');
      return const MemorySaveResult(ok: false, reason: 'secret-rejected');
    }
    if (_facts.length >= maxFacts) {
      return const MemorySaveResult(ok: false, reason: 'fact-store-full');
    }
    final String finalScope = (shared || scope == MemoryScope.shared)
        ? MemoryScope.shared
        : MemoryScope.private;
    final DateTime now = DateTime.now();
    final MemoryFact fact = MemoryFact(
      id: _nextId(),
      text: content,
      source: source.trim(),
      scope: finalScope,
      tags: tags
          .map((String t) => t.trim())
          .where((String t) => t.isNotEmpty)
          .toList(),
      sharedBy: finalScope == MemoryScope.shared ? (botId ?? this.botId) : '',
      sharedAt: finalScope == MemoryScope.shared
          ? now
          : DateTime.fromMillisecondsSinceEpoch(0),
    );
    final bool duplicate = _facts.any(
      (MemoryFact f) => f.text == fact.text && f.scope == fact.scope,
    );
    if (duplicate) {
      return MemorySaveResult(
        ok: true,
        fact: _facts.firstWhere(
          (MemoryFact f) => f.text == fact.text && f.scope == fact.scope,
        ),
        reason: 'duplicate',
      );
    }
    _facts.add(fact);
    final bool saved = await _save();
    if (!saved) {
      _facts.remove(fact);
      _audit('fact_save_failed', 'denied', 'write-failed');
      return const MemorySaveResult(ok: false, reason: 'write-failed');
    }
    _audit(
      'fact_save',
      'info',
      'id=${fact.id} scope=${fact.scope} source=${fact.source.isEmpty ? '-' : fact.source}',
    );
    return MemorySaveResult(ok: true, fact: fact);
  }

  Future<MemoryFact?> getFact(String id) async {
    await _load();
    for (final MemoryFact fact in _facts) {
      if (fact.id == id) return fact;
    }
    return null;
  }

  Future<List<MemoryFact>> listFacts({
    String? source,
    List<String>? tags,
    String? scope,
    bool includeShared = true,
  }) async {
    await _load();
    final Set<String> wantedTags = <String>{
      for (final String t in tags ?? const <String>[]) t,
    };
    return _facts.where((MemoryFact fact) {
      if (!includeShared && fact.scope == MemoryScope.shared) return false;
      if (scope != null && fact.scope != scope) return false;
      if (source != null && fact.source != source) return false;
      if (wantedTags.isNotEmpty && !fact.tags.any(wantedTags.contains)) {
        return false;
      }
      return true;
    }).toList();
  }

  /// 每轮必带的少量明确偏好；不做全量事实倾倒。
  Future<String> preferenceBlock({int limit = 2}) async {
    if (!_remember) return '';
    final List<MemoryFact> pool = await listFacts(
      tags: const <String>['preference'],
    );
    if (pool.isEmpty) return '';
    final List<MemoryFact> selected = pool.reversed.take(limit).toList();
    final StringBuffer buf = StringBuffer('\n\n【用户明确偏好】\n');
    for (final MemoryFact fact in selected) {
      buf.writeln('- ${fact.text}');
    }
    buf.write('本轮要求与偏好冲突时，以本轮要求为准。');
    return buf.toString();
  }

  Future<List<MemoryFact>> searchFacts(
    String query, {
    int limit = 6,
    int minScore = 0,
  }) async {
    final String q = query.trim();
    if (q.isEmpty) return <MemoryFact>[];
    await _load();
    final Set<String> terms = ContextBudget.termsOf(q);
    final List<MemoryFact> matches = <MemoryFact>[];
    final Map<String, int> scores = <String, int>{};
    for (final MemoryFact fact in _facts) {
      if (fact.id == q) {
        matches.add(fact);
        scores[fact.id] = 1000;
        continue;
      }
      final String body = fact.text.toLowerCase();
      int score = 0;
      for (final String term in terms) {
        if (body.contains(term)) score += term.length > 2 ? 3 : 1;
      }
      for (final String tag in fact.tags) {
        if (q.toLowerCase().contains(tag.toLowerCase())) score += 2;
      }
      if (score >= minScore && score > 0) {
        matches.add(fact);
        scores[fact.id] = score;
      }
    }
    matches.sort((MemoryFact a, MemoryFact b) {
      final int byScore = (scores[b.id] ?? 0).compareTo(scores[a.id] ?? 0);
      if (byScore != 0) return byScore;
      return b.createdAt.compareTo(a.createdAt);
    });
    return matches.take(limit).toList();
  }

  Future<MemoryForgetResult> forgetFact(String query) async {
    final String q = query.trim();
    if (q.isEmpty) {
      return const MemoryForgetResult(ok: false);
    }
    await _load();
    final MemoryFact? exact = await getFact(q);
    final List<MemoryFact> doomed;
    if (exact != null) {
      doomed = <MemoryFact>[exact];
    } else {
      final String lowered = q.toLowerCase();
      doomed = _facts
          .where((MemoryFact f) => f.text.toLowerCase().contains(lowered))
          .toList();
    }
    if (doomed.isEmpty) {
      return const MemoryForgetResult(ok: false);
    }
    final Set<String> ids = doomed.map((MemoryFact f) => f.id).toSet();
    _facts.removeWhere((MemoryFact f) => ids.contains(f.id));
    await _save();
    final List<String> sortedIds = ids.toList()..sort();
    _audit(
      'fact_forget',
      'info',
      'deleted=${doomed.length} ids=${sortedIds.join(',')}',
    );
    return MemoryForgetResult(ok: true, deleted: doomed.length, ids: sortedIds);
  }

  void _audit(String action, String decision, String detail) {
    final void Function(String, String, String)? cb = onAudit;
    if (cb == null) return;
    try {
      cb(action, decision, detail);
    } on Object {}
  }

  Future<Map<String, dynamic>> stats() async {
    await _load();
    int points = 0;
    for (final Map<String, dynamic> session in _sessions.values) {
      points += (session['points'] as List? ?? <dynamic>[]).length;
    }
    return <String, dynamic>{
      'facts': _facts.length,
      'shared_facts':
          _facts.where((MemoryFact f) => f.scope == MemoryScope.shared).length,
      'sessions': _sessions.length,
      'points': points,
      'learn': _learn,
      'remember': _remember,
      'path': _dataFile.path,
    };
  }
}
