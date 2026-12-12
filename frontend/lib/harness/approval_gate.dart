
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tangram/harness/security_policy.dart';

class ApprovalGate {
  ApprovalGate(this.root);

  final Directory root;

  static const String levelAsk = 'ask';
  static const String levelAuto = 'auto';
  static const String levelDeny = 'deny';
  static const List<String> levels = <String>[levelAsk, levelAuto, levelDeny];
  static const String defaultLevel = levelAsk;

  static const String categoryOutbound = 'outbound_send';
  static const String categorySandbox = 'sandbox_exec';
  static const List<String> categories = <String>[
    categoryOutbound,
    categorySandbox,
  ];

  static const int approvalTtlMs = 600 * 1000;

  static final RegExp _forcedDenyCommand =
      RegExp(PermissionPolicy.destructiveShellArgsPattern);

  static const String _policyFile = 'approval_policy.json';
  static const String _pendingFile = 'approval_pending.json';

  Future<void> _tail = Future<void>.value();

  Future<T> _guard<T>(Future<T> Function() work) {
    final Completer<T> done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await work());
      } on Object catch (e, s) {
        done.completeError(e, s);
      }
    });
    return done.future;
  }

  File get _policyTarget => File('${root.path}/$_policyFile');
  File get _pendingTarget => File('${root.path}/$_pendingFile');

  final List<Map<String, dynamic>> _tokens = <Map<String, dynamic>>[];

  Map<String, dynamic> _readJson(File target) {
    try {
      if (!target.existsSync()) return <String, dynamic>{};
      final dynamic decoded = jsonDecode(target.readAsStringSync());
      if (decoded is Map) {
        return decoded.map(
          (dynamic k, dynamic v) => MapEntry(k.toString(), v),
        );
      }
    } on Object {

    }
    return <String, dynamic>{};
  }

  Future<bool> _writeJson(File target, Map<String, dynamic> data) async {
    try {
      await target.parent.create(recursive: true);
      final File tmp = File('${target.path}.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename(target.path);
      return true;
    } on Object catch (e) {

      // ignore: avoid_print
      print('[approval] 写入失败（已忽略）：$e');
      return false;
    }
  }

  Map<String, Map<String, Map<String, dynamic>>> _readLevels() {
    final Map<String, dynamic> raw = _readJson(_policyTarget);
    final Map<String, Map<String, Map<String, dynamic>>> out =
        <String, Map<String, Map<String, dynamic>>>{};
    final dynamic rawLevels = raw['levels'];
    if (rawLevels is! Map) return out;
    for (final MapEntry<dynamic, dynamic> cat in rawLevels.entries) {
      if (cat.value is! Map) continue;
      final Map<String, Map<String, dynamic>> keys =
          <String, Map<String, dynamic>>{};
      for (final MapEntry<dynamic, dynamic> e in cat.value.entries) {
        if (e.value is! Map) continue;
        final String level = '${e.value['level'] ?? ''}';
        if (!ApprovalGate.levels.contains(level)) continue;
        keys[e.key.toString()] = <String, dynamic>{
          'level': level,
          'set_by': '${e.value['set_by'] ?? ''}',
          'set_at': e.value['set_at'] is num
              ? (e.value['set_at'] as num).toDouble()
              : 0.0,
        };
      }
      out[cat.key.toString()] = keys;
    }
    return out;
  }

  List<Map<String, dynamic>> _readPending() {
    final Map<String, dynamic> raw = _readJson(_pendingTarget);
    final dynamic list = raw['pending'];
    if (list is! List) return <Map<String, dynamic>>[];
    return list
        .whereType<Map>()
        .map((Map m) => m.map(
              (dynamic k, dynamic v) => MapEntry(k.toString(), v),
            ))
        .where((Map<String, dynamic> p) => '${p['id'] ?? ''}'.isNotEmpty)
        .toList();
  }

  static double _expiresAtOf(Map<String, dynamic> p) {
    if (p['expires_at'] is num) return (p['expires_at'] as num).toDouble();
    final double created =
        p['created_at'] is num ? (p['created_at'] as num).toDouble() : 0.0;
    return created + approvalTtlMs / 1000.0;
  }

  static int _pruneExpired(List<Map<String, dynamic>> pending, double now) {
    final int before = pending.length;
    pending.removeWhere(
        (Map<String, dynamic> p) => _expiresAtOf(p) <= now);
    return before - pending.length;
  }

  Future<void> _save(
    Map<String, Map<String, Map<String, dynamic>>> levels,
    List<Map<String, dynamic>> pending,
  ) async {
    await _writeJson(_policyTarget, <String, dynamic>{'levels': levels});
    await _writeJson(_pendingTarget, <String, dynamic>{'pending': pending});
  }

  String _newId() {
    final int now = DateTime.now().microsecondsSinceEpoch;
    final int salt = Random.secure().nextInt(1 << 32);
    return 'appr-${now.toRadixString(36)}-${salt.toRadixString(36)}';
  }

  Future<String> decide(String category, {String key = ''}) async {
    final Map<String, Map<String, Map<String, dynamic>>> levels =
        _readLevels();
    final Map<String, Map<String, dynamic>>? byKey = levels[category];
    Map<String, dynamic>? item = byKey?[key] ?? byKey?[''];
    if (item == null) return defaultLevel;
    final String level = '${item['level'] ?? ''}';
    return ApprovalGate.levels.contains(level) ? level : defaultLevel;
  }

  Future<String> decideSandbox(String command) async {
    if (_forcedDenyCommand.hasMatch(command)) return levelDeny;
    return decide(categorySandbox);
  }

  Future<Map<String, dynamic>> setLevel({
    required String category,
    String key = '',
    required String level,
    String actor = 'user',
    bool confirmed = false,
  }) {
    return _guard(() async {
      if (!categories.contains(category)) {
        return <String, dynamic>{'ok': false, 'error': '未知审批分类：$category'};
      }
      if (!levels.contains(level)) {
        return <String, dynamic>{'ok': false, 'error': '未知审批级别：$level'};
      }
      if (level == levelAuto && !confirmed) {
        return <String, dynamic>{
          'ok': false,
          'error': '设为 auto（不再询问）需要用户显式确认：confirmed=true',
        };
      }
      final Map<String, Map<String, Map<String, dynamic>>> all = _readLevels();
      final List<Map<String, dynamic>> pending = _readPending();
      all.putIfAbsent(category, () => <String, Map<String, dynamic>>{});
      all[category]![key] = <String, dynamic>{
        'level': level,
        'set_by': actor,
        'set_at': DateTime.now().millisecondsSinceEpoch / 1000.0,
      };
      await _save(all, pending);
      return <String, dynamic>{
        'ok': true,
        'category': category,
        'key': key,
        'level': level,
      };
    });
  }

  Future<Map<String, dynamic>> getPolicy() async {
    return <String, dynamic>{'ok': true, 'levels': _readLevels()};
  }

  Future<Map<String, dynamic>> requestApproval({
    required String category,
    String key = '',
    String subject = '',
    String detail = '',
    String actor = 'system',
  }) {
    return _guard(() async {
      final Map<String, Map<String, Map<String, dynamic>>> all = _readLevels();
      final List<Map<String, dynamic>> pending = _readPending();
      final double createdAt =
          DateTime.now().millisecondsSinceEpoch / 1000.0;
      final Map<String, dynamic> entry = <String, dynamic>{
        'id': _newId(),
        'category': category,
        'key': key,
        'subject': subject,
        'detail': detail.length > 500 ? detail.substring(0, 500) : detail,
        'actor': actor,
        'created_at': createdAt,

        'expires_at': createdAt + approvalTtlMs / 1000.0,
        'status': 'pending',
      };
      _pruneExpired(pending, createdAt);
      pending.add(entry);
      final List<Map<String, dynamic>> kept = pending.length > 200
          ? pending.sublist(pending.length - 200)
          : pending;
      await _save(all, kept);
      return Map<String, dynamic>.from(entry);
    });
  }

  Future<List<Map<String, dynamic>>> listPending() {
    return _guard(() async {
      final Map<String, Map<String, Map<String, dynamic>>> all = _readLevels();
      final List<Map<String, dynamic>> pending = _readPending();
      final double now = DateTime.now().millisecondsSinceEpoch / 1000.0;
      if (_pruneExpired(pending, now) > 0) {
        await _save(all, pending);
      }
      return pending;
    });
  }

  Future<Map<String, dynamic>?> resolveApproval(
    String id,
    bool allow, {
    String actor = 'user',
  }) {
    return _guard(() async {
      final Map<String, Map<String, Map<String, dynamic>>> all = _readLevels();
      final List<Map<String, dynamic>> pending = _readPending();
      final int index = pending.indexWhere((Map<String, dynamic> p) => p['id'] == id);
      if (index < 0) return null;
      final Map<String, dynamic> resolved =
          Map<String, dynamic>.from(pending[index]);
      final double now = DateTime.now().millisecondsSinceEpoch / 1000.0;
      if (_expiresAtOf(resolved) <= now) {
        pending.removeAt(index);
        _pruneExpired(pending, now);
        await _save(all, pending);
        resolved['status'] = 'expired';
        resolved['resolved_at'] = now;
        resolved['resolved_by'] = 'system';
        return resolved;
      }
      resolved['status'] = allow ? 'approved' : 'rejected';
      resolved['resolved_by'] = actor;
      resolved['resolved_at'] = now;
      pending.removeAt(index);
      _pruneExpired(pending, now);
      await _save(all, pending);
      if (allow) {
        _tokens.add(<String, dynamic>{
          'category': resolved['category'],
          'key': resolved['key'],
          'subject': resolved['subject'],
          'approved_at': now,
          'expires_at': now + approvalTtlMs / 1000.0,
        });
      }
      return resolved;
    });
  }

  Future<bool> consumeApproval(
    String category, {
    String key = '',
    String subject = '',
  }) {
    return _guard(() async {
      final double now = DateTime.now().millisecondsSinceEpoch / 1000.0;
      _tokens.removeWhere((Map<String, dynamic> t) {
        final double expires = t['expires_at'] is num
            ? (t['expires_at'] as num).toDouble()
            : 0.0;
        return expires <= now;
      });
      final int index = _tokens.indexWhere((Map<String, dynamic> t) =>
          t['category'] == category &&
          t['key'] == key &&
          t['subject'] == subject);
      if (index < 0) return false;
      _tokens.removeAt(index);
      return true;
    });
  }
}
