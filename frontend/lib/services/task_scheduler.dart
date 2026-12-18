import 'dart:async';

import 'package:flutter/foundation.dart';

import '../bridge/backend_client.dart';
import '../harness/account_ops.dart';
import '../harness/embedded_backend.dart';
import 'persona_store.dart';

class TaskRetryPolicy {
  const TaskRetryPolicy._();

  static const List<int> backoffSeconds = <int>[60, 300, 900];

  static const int maxRunHistory = 100;

  static int? delayForAttempt(int attempt) {
    if (attempt < 1 || attempt > backoffSeconds.length) return null;
    return backoffSeconds[attempt - 1];
  }

  static void appendRunHistory(
    List<Map<String, dynamic>> history,
    Map<String, dynamic> entry,
  ) {
    history.add(entry);
    while (history.length > maxRunHistory) {
      history.removeAt(0);
    }
  }
}

@immutable
class ParsedTask {
  const ParsedTask({
    required this.name,
    required this.hour,
    required this.minute,
    required this.description,
  });

  final String name;
  final int hour;
  final int minute;
  final String description;

  String get timeLabel =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

class TaskScheduler extends ChangeNotifier {
  TaskScheduler({required this.backend, required this.persona});

  final BackendClient backend;
  final PersonaStore persona;

  static const Duration _interval = Duration(seconds: 30);

  static ParsedTask? parseTitle(String title) {
    final List<String> lines = title.split('\n');
    final RegExpMatch? m = RegExp(
      r'^(.*?)\s*@(\d{1,2}):(\d{2})\s*$',
    ).firstMatch(lines.first);
    if (m == null) return null;
    final int hour = int.tryParse(m.group(2) ?? '') ?? -1;
    final int minute = int.tryParse(m.group(3) ?? '') ?? -1;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    final String name = (m.group(1) ?? '').trim();
    if (name.isEmpty) return null;
    final String desc = lines.skip(1).join('\n').trim();
    return ParsedTask(
      name: name,
      hour: hour,
      minute: minute,
      description: desc,
    );
  }

  static String encodeTitle(String name, String timeLabel, String description) {
    final String head = '${name.trim()} @$timeLabel';
    return description.trim().isEmpty ? head : '$head\n${description.trim()}';
  }

  Timer? _timer;
  bool _running = false;

  bool _routineReconciled = false;

  final List<Map<String, dynamic>> _runHistory = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> get runHistory =>
      List<Map<String, dynamic>>.unmodifiable(_runHistory);

  final Map<String, _RetryState> _retries = <String, _RetryState>{};

  static const String _statePath = 'scheduler/state.json';
  Future<void>? _loadFuture;
  Future<void> _persistChain = Future<void>.value();

  String _lastPublishNote = '';
  final List<String> _publishLog = <String>[];

  String get lastPublishNote => _lastPublishNote;
  List<String> get publishLog => List<String>.unmodifiable(_publishLog);

  void start() {
    _timer ??= Timer.periodic(_interval, (_) => checkNow());

    unawaited(_ensureStateLoaded());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  Future<void> checkNow() async {
    if (_running) return;
    _running = true;
    try {
      await _ensureStateLoaded();

      await _processDueRetries();
      final env = await backend.sendControl('proactive_task', <String, dynamic>{
        'action': 'list',
      });
      final dynamic payload = env.payload;
      if (payload is! Map || payload['ok'] != true) return;
      final List<dynamic> rules =
          (payload['rules'] as List?) ?? const <dynamic>[];
      final DateTime now = DateTime.now();
      final String today = _dayKey(now);
      for (final dynamic r in rules) {
        if (r is! Map) continue;
        if (r['enabled'] != true) continue;
        final ParsedTask? task = parseTitle('${r['title'] ?? r['name'] ?? ''}');
        if (task == null) continue;
        final String id = '${r['id'] ?? ''}';
        if (id.isEmpty) continue;

        if (persona.taskLastRun[id] == today) continue;
        final DateTime scheduled = DateTime(
          now.year,
          now.month,
          now.day,
          task.hour,
          task.minute,
        );
        if (now.isBefore(scheduled)) continue;

        final dynamic ts = r['ts'];
        if (ts is num) {
          final DateTime created = DateTime.fromMillisecondsSinceEpoch(
            (ts * 1000).round(),
          );
          if (created.isAfter(scheduled)) continue;
        }
        await _runTask(id: id, task: task, dayKey: today);
      }

      final env2 = await backend.sendControl('workflow', <String, dynamic>{
        'action': 'due',
      });
      final dynamic wp = env2.payload;
      if (wp is Map && wp['ok'] == true) {
        final List<dynamic> due = (wp['due'] as List?) ?? const <dynamic>[];
        for (final dynamic raw in due) {
          if (raw is! Map) continue;
          final String id = '${raw['id'] ?? ''}';
          if (id.isEmpty) continue;
          await backend.sendControl('workflow', <String, dynamic>{
            'action': 'run',
            'id': id,
          });
          notifyListeners();
        }
      }

      try {
        await backend.sendControl('super_agent', <String, dynamic>{
          'action': 'queue',
        });
      } on Object {}

      try {
        final env3 = await backend.sendControl('routine', <String, dynamic>{
          'action': 'due',
        });
        final dynamic rp = env3.payload;
        if (rp is Map && rp['ok'] == true) {
          final List<dynamic> due = (rp['due'] as List?) ?? const <dynamic>[];
          for (final dynamic raw in due) {
            if (raw is! Map) continue;
            final String id = '${raw['id'] ?? ''}';
            if (id.isEmpty) continue;

            unawaited(
              backend.sendControl('routine', <String, dynamic>{
                'action': 'run',
                'id': id,
                'scheduled': true,
              }),
            );
            notifyListeners();
          }
        }
      } on Object {}

      try {
        if (!_routineReconciled) {
          _routineReconciled = true;
          try {
            await backend.sendControl('routine', <String, dynamic>{
              'action': 'reconcile',
            });
          } on Object {
            _routineReconciled = false;
          }
        }
        final env4 = await backend.sendControl('routine', <String, dynamic>{
          'action': 'retry_due',
        });
        final dynamic rp4 = env4.payload;
        if (rp4 is Map && rp4['ok'] == true) {
          final List<dynamic> retries =
              (rp4['retries'] as List?) ?? const <dynamic>[];
          for (final dynamic raw in retries) {
            if (raw is! Map) continue;
            final String runId = '${raw['id'] ?? ''}';
            if (runId.isEmpty) continue;

            unawaited(
              backend.sendControl('routine', <String, dynamic>{
                'action': 'retry',
                'run_id': runId,
              }),
            );
            notifyListeners();
          }
        }
      } on Object {}

      await _publishDueDrafts();
    } on Object {
    } finally {
      _running = false;
    }
  }

  Future<Map<String, dynamic>> feedChangeSnapshot(
    String routineId,
    String snapshot,
  ) async {
    try {
      final env = await backend.sendControl('routine', <String, dynamic>{
        'action': 'check_changes',
        'id': routineId,
        'snapshot': snapshot,
      });
      final dynamic payload = env.payload;
      if (payload is Map) {
        return payload.map((dynamic k, dynamic v) => MapEntry(k.toString(), v));
      }
      return <String, dynamic>{'ok': false, 'error': '后端返回了非预期结构'};
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': '$e'};
    }
  }

  Future<void> _publishDueDrafts() async {
    final EmbeddedBackend? embedded = backend.embeddedBackend;
    if (embedded == null) return;
    try {
      final AccountOps ops = embedded.accountOps();
      final Map<String, dynamic> r = await ops
          .publishDue(limit: 5)
          .timeout(const Duration(seconds: 20));
      if (r['ok'] != true) {
        _recordPublishNote('定时发布失败：${r['error'] ?? 'ok=false'}');
        return;
      }
      final int published = (r['published'] is num)
          ? (r['published'] as num).toInt()
          : 0;
      final int failed = (r['failed'] is num)
          ? (r['failed'] as num).toInt()
          : 0;
      final int skipped = (r['skipped'] is num)
          ? (r['skipped'] as num).toInt()
          : 0;
      if (published == 0 && failed == 0 && skipped == 0) return;
      _recordPublishNote('定时发布：成功 $published，失败 $failed，跳过 $skipped');
    } on Object catch (e) {
      _recordPublishNote('定时发布异常：$e');
    }
  }

  void _recordPublishNote(String note) {
    final String short = note.length > 200
        ? '${note.substring(0, 200)}…'
        : note;
    _lastPublishNote = '${DateTime.now().toIso8601String()} $short';
    _publishLog.add(_lastPublishNote);
    if (_publishLog.length > 20) _publishLog.removeAt(0);
    debugPrint('[TaskScheduler] $short');
    notifyListeners();
  }

  Future<void> _runTask({
    required String id,
    required ParsedTask task,
    required String dayKey,
    int attempt = 0,
  }) async {
    persona.setTaskLastRun(id, dayKey);
    final String prompt = task.description.isEmpty
        ? '【定时任务 · ${task.name}】现在是约定时间 ${task.timeLabel}，'
              '请执行这项任务并把结果如实汇报。'
        : '【定时任务 · ${task.name}】现在是约定时间 ${task.timeLabel}。\n'
              '任务说明：${task.description}\n'
              '请执行这项任务并把结果如实汇报。';
    String error = '';
    bool ok = false;
    try {
      final env = await backend.sendControl('chat', <String, dynamic>{
        'text': prompt,
        'session_id': 'proactive',
      });
      final dynamic payload = env.payload;
      ok = payload is Map && payload['ok'] == true;
      if (!ok) {
        error = payload is Map
            ? '${payload['error'] ?? 'ok=false'}'
            : '后端返回了非预期结构';
      }
    } on Object catch (e) {
      error = '$e';
    }

    if (ok) {
      _retries.removeWhere((String _, _RetryState s) => s.id == id);
      _appendHistory(id, task.name, attempt, true, '', 'success');
      _schedulePersist();
      notifyListeners();
      return;
    }

    _appendHistory(id, task.name, attempt, false, error, 'failure');
    final int? delay = TaskRetryPolicy.delayForAttempt(attempt + 1);
    if (delay == null) {
      _schedulePersist();
      notifyListeners();
      return;
    }

    _retries['$id@$dayKey'] = _RetryState(
      id: id,
      dayKey: dayKey,
      attempt: attempt + 1,
      nextAt: DateTime.now().add(Duration(seconds: delay)),
      task: task,
    );
    _appendHistory(id, task.name, attempt, false, error, 'retry_scheduled');
    _recordPublishNote(
      '定时任务 ${task.name} 第 ${attempt + 1} 次失败，${delay}s 后重试：$error',
    );
    _schedulePersist();
    notifyListeners();
  }

  Future<void> _processDueRetries() async {
    if (_retries.isEmpty) return;
    final DateTime now = DateTime.now();
    final List<_RetryState> due = _retries.values
        .where((_RetryState s) => !s.nextAt.isAfter(now))
        .toList(growable: false);
    for (final _RetryState state in due) {
      _retries.remove(state.key);
      await _runTask(
        id: state.id,
        task: state.task,
        dayKey: state.dayKey,
        attempt: state.attempt,
      );
    }
  }

  void _appendHistory(
    String id,
    String name,
    int attempt,
    bool ok,
    String error,
    String outcome,
  ) {
    TaskRetryPolicy.appendRunHistory(_runHistory, <String, dynamic>{
      'id': id,
      'name': name,
      'attempt': attempt + 1,
      'ok': ok,
      'error': error,
      'ts': DateTime.now().toIso8601String(),
      'outcome': outcome,
    });
  }

  Future<void> _ensureStateLoaded() {
    final EmbeddedBackend? embedded = backend.embeddedBackend;
    if (embedded == null) return Future<void>.value();

    return _loadFuture ??= _loadState(embedded);
  }

  Future<void> _loadState(EmbeddedBackend embedded) async {
    try {
      final Map<String, dynamic> raw = await embedded.store.readJson(
        _statePath,
      );
      final List<dynamic> rawRetries =
          (raw['retries'] as List?) ?? const <dynamic>[];
      for (final dynamic r in rawRetries) {
        final _RetryState? state = _RetryState.fromJson(r);
        if (state != null) _retries[state.key] = state;
      }
      final List<dynamic> rawHistory =
          (raw['history'] as List?) ?? const <dynamic>[];
      for (final dynamic h in rawHistory) {
        if (h is Map) {
          _runHistory.add(
            h.map((dynamic k, dynamic v) => MapEntry(k.toString(), v)),
          );
        }
      }
      while (_runHistory.length > TaskRetryPolicy.maxRunHistory) {
        _runHistory.removeAt(0);
      }
      if (_retries.isNotEmpty || _runHistory.isNotEmpty) notifyListeners();
    } on Object {}
  }

  void _schedulePersist() {
    _persistChain = _persistChain.then((_) => _persistState());
  }

  Future<void> _persistState() async {
    final EmbeddedBackend? embedded = backend.embeddedBackend;
    if (embedded == null) return;
    try {
      await embedded.store.writeJson(_statePath, <String, dynamic>{
        'retries': _retries.values.map((_RetryState s) => s.toJson()).toList(),
        'history': _runHistory,
      });
    } on Object {}
  }

  static String _dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

class _RetryState {
  _RetryState({
    required this.id,
    required this.dayKey,
    required this.attempt,
    required this.nextAt,
    required this.task,
  });

  final String id;
  final String dayKey;

  final int attempt;
  final DateTime nextAt;
  final ParsedTask task;

  String get key => '$id@$dayKey';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'day_key': dayKey,
    'attempt': attempt,
    'next_at': nextAt.toIso8601String(),
    'task': <String, dynamic>{
      'name': task.name,
      'hour': task.hour,
      'minute': task.minute,
      'description': task.description,
    },
  };

  static _RetryState? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final String id = '${raw['id'] ?? ''}';
    final String dayKey = '${raw['day_key'] ?? ''}';
    final dynamic rawAttempt = raw['attempt'];
    final DateTime? nextAt = DateTime.tryParse('${raw['next_at'] ?? ''}');
    final dynamic t = raw['task'];
    if (id.isEmpty || dayKey.isEmpty || rawAttempt is! num || nextAt == null) {
      return null;
    }
    if (t is! Map) return null;
    final String name = '${t['name'] ?? ''}';
    final dynamic rawHour = t['hour'];
    final dynamic rawMinute = t['minute'];
    if (name.isEmpty || rawHour is! num || rawMinute is! num) return null;
    final int attempt = rawAttempt.toInt();
    if (attempt < 1) return null;
    return _RetryState(
      id: id,
      dayKey: dayKey,
      attempt: attempt,
      nextAt: nextAt,
      task: ParsedTask(
        name: name,
        hour: rawHour.toInt(),
        minute: rawMinute.toInt(),
        description: '${t['description'] ?? ''}',
      ),
    );
  }
}
