import 'package:flutter/foundation.dart';

import '../harness/store.dart';

/// 一次多模型群聊会话的持久化描述。
///
/// 群聊正文沿用后端 `model_group` 的一次性裁决结果（不逐轮落库），
/// 这里只持久化会话元信息：参与模型、标题、最近一次提问与更新时间，
/// 使群聊会话能像普通会话一样出现在侧边栏并可恢复参与模型。
class GroupChatSession {
  final String id;
  final String title;
  final List<String> modelIds;
  final List<String> modelNames;
  final DateTime updatedAt;
  final String preview;

  const GroupChatSession({
    required this.id,
    required this.title,
    this.modelIds = const <String>[],
    this.modelNames = const <String>[],
    required this.updatedAt,
    this.preview = '',
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'modelIds': modelIds,
    'modelNames': modelNames,
    'updatedAt': updatedAt.toIso8601String(),
    'preview': preview,
  };

  static GroupChatSession fromJson(Map<String, dynamic> m) {
    DateTime ts;
    try {
      ts = DateTime.parse(m['updatedAt'] as String? ?? '');
    } on Object {
      ts = DateTime.now();
    }
    List<String> stringList(Object? v) {
      if (v is! List) return <String>[];
      return v.map((dynamic e) => e.toString()).toList();
    }
    return GroupChatSession(
      id: (m['id'] ?? '').toString(),
      title: (m['title'] ?? '群聊').toString(),
      modelIds: stringList(m['modelIds']),
      modelNames: stringList(m['modelNames']),
      updatedAt: ts,
      preview: (m['preview'] ?? '').toString(),
    );
  }
}

/// 群聊会话列表状态，落在 HarnessStore 的 group_chats.json。
class GroupChatStore extends ChangeNotifier {
  GroupChatStore(this._harness);

  final HarnessStore _harness;
  static const String _key = 'group_chats';

  List<GroupChatSession> _sessions = <GroupChatSession>[];
  List<GroupChatSession> get sessions =>
      List<GroupChatSession>.unmodifiable(_sessions);

  static Future<GroupChatStore> load(HarnessStore harness) async {
    final GroupChatStore store = GroupChatStore(harness);
    await store._load();
    return store;
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> records = await _harness.readRecords(_key);
    _sessions = records
        .map(GroupChatSession.fromJson)
        .toList()
      ..sort((GroupChatSession a, GroupChatSession b) =>
          b.updatedAt.compareTo(a.updatedAt));
  }

  Future<void> reload() async {
    await _load();
    notifyListeners();
  }

  Future<GroupChatSession> create({
    required String title,
    List<String> modelIds = const <String>[],
    List<String> modelNames = const <String>[],
  }) async {
    final GroupChatSession session = GroupChatSession(
      id: 'g_${DateTime.now().microsecondsSinceEpoch}',
      title: title.trim().isEmpty ? '新群聊' : title.trim(),
      modelIds: List<String>.of(modelIds),
      modelNames: List<String>.of(modelNames),
      updatedAt: DateTime.now(),
    );
    _sessions.insert(0, session);
    await _persist();
    notifyListeners();
    return session;
  }

  Future<void> updateSession(
    GroupChatSession session, {
    String? title,
    List<String>? modelIds,
    List<String>? modelNames,
    String? preview,
  }) async {
    final int idx = _sessions.indexWhere((GroupChatSession s) => s.id == session.id);
    if (idx < 0) return;
    final GroupChatSession old = _sessions[idx];
    _sessions[idx] = GroupChatSession(
      id: old.id,
      title: title ?? old.title,
      modelIds: modelIds ?? old.modelIds,
      modelNames: modelNames ?? old.modelNames,
      updatedAt: DateTime.now(),
      preview: preview ?? old.preview,
    );
    _sessions.sort((GroupChatSession a, GroupChatSession b) =>
        b.updatedAt.compareTo(a.updatedAt));
    await _persist();
    notifyListeners();
  }

  Future<void> remove(String id) async {
    _sessions.removeWhere((GroupChatSession s) => s.id == id);
    await _persist();
    notifyListeners();
  }

  GroupChatSession? find(String id) {
    for (final GroupChatSession s in _sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<void> _persist() async {
    await _harness.writeRecords(
      _key,
      _sessions.map((GroupChatSession s) => s.toJson()).toList(),
    );
  }
}
