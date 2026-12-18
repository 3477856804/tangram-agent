import 'dart:async';

import 'package:flutter/foundation.dart';

import '../harness/emotion_tone.dart';
import '../harness/store.dart';

enum PresenceMode {
  focus('专注', '少寒暄，直接给结论与下一步'),

  chat('闲聊', '可自然承接情绪，允许适度展开'),

  quiet('安静', '不主动打扰，只在被叫到时回应');

  const PresenceMode(this.label, this.strategy);

  final String label;
  final String strategy;

  static PresenceMode parse(String? raw) {
    for (final PresenceMode m in PresenceMode.values) {
      if (m.name == raw) return m;
    }
    return PresenceMode.chat;
  }
}

enum Mood {
  neutral('平静'),
  focused('专注'),
  tired('疲惫'),
  cheerful('愉快'),
  frustrated('烦躁');

  const Mood(this.label);

  final String label;

  static Mood parse(String? raw) {
    for (final Mood m in Mood.values) {
      if (m.name == raw) return m;
    }
    return Mood.neutral;
  }
}

class RecentInteraction {
  const RecentInteraction({
    required this.text,
    required this.tone,
    required this.ts,
  });

  final String text;
  final String tone;
  final DateTime ts;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'text': text,
    'tone': tone,
    'ts': ts.toIso8601String(),
  };

  static RecentInteraction? fromJson(Map<String, dynamic> m) {
    final String text = (m['text'] ?? '').toString();
    final DateTime? ts = DateTime.tryParse((m['ts'] ?? '').toString());
    if (text.isEmpty || ts == null) return null;
    return RecentInteraction(
      text: text,
      tone: Mood.parse(m['tone']?.toString()).name,
      ts: ts,
    );
  }
}

class PresenceStore extends ChangeNotifier {
  PresenceStore._(this._store);

  final HarnessStore _store;

  static const String fileName = 'presence_state.json';
  static const int maxRecentInteractions = 60;
  static const int _summaryMaxChars = 80;

  PresenceMode mode = PresenceMode.chat;
  Mood mood = Mood.neutral;

  EmotionContinuity emotion = EmotionContinuity();

  double energy = 0.6;

  String lastUserTone = Mood.neutral.name;

  List<RecentInteraction> recentInteractions = <RecentInteraction>[];

  String? interruptedTask;

  DateTime? pausedAt;

  DateTime? forgetBefore;

  DateTime updatedAt = DateTime.now();

  final List<String> pinned = <String>[];

  bool _loaded = false;
  bool get loaded => _loaded;

  Future<void> _pendingSave = Future<void>.value();

  static Future<PresenceStore> load(HarnessStore store) async {
    final PresenceStore s = PresenceStore._(store);
    try {
      final Map<String, dynamic> m = await store.readJson(fileName);
      if (m.isNotEmpty) {
        s.mode = PresenceMode.parse(m['mode']?.toString());
        s.mood = Mood.parse(m['mood']?.toString());
        s.energy = _clamp(_asDouble(m['energy'], s.energy));
        s.lastUserTone = Mood.parse(m['lastUserTone']?.toString()).name;
        final dynamic rawPinned = m['pinned'];
        if (rawPinned is List) {
          for (final dynamic p in rawPinned) {
            final String text = p.toString().trim();
            if (text.isNotEmpty && !s.pinned.contains(text)) s.pinned.add(text);
          }
        }
        final dynamic rawRecent = m['recentInteractions'];
        if (rawRecent is List) {
          for (final dynamic item in rawRecent) {
            if (item is! Map) continue;
            final RecentInteraction? r = RecentInteraction.fromJson(
              item.map((dynamic k, dynamic v) => MapEntry(k.toString(), v)),
            );
            if (r != null) s.recentInteractions.add(r);
          }
          s._trimRecent();
        }
        final String task = (m['interruptedTask'] ?? '').toString().trim();
        s.interruptedTask = task.isEmpty ? null : task;
        s.pausedAt = DateTime.tryParse((m['pausedAt'] ?? '').toString());
        s.forgetBefore = DateTime.tryParse(
          (m['forgetBefore'] ?? '').toString(),
        );
        s.updatedAt =
            DateTime.tryParse((m['updatedAt'] ?? '').toString()) ?? s.updatedAt;
      }
    } on Object {}

    s.emotion = await EmotionContinuity.load(store);
    s._loaded = true;
    return s;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'mode': mode.name,
    'mood': mood.name,
    'energy': energy,
    'lastUserTone': lastUserTone,
    'recentInteractions': recentInteractions
        .map((RecentInteraction r) => r.toJson())
        .toList(),
    'interruptedTask': interruptedTask,
    'pausedAt': pausedAt?.toIso8601String(),
    'forgetBefore': forgetBefore?.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'pinned': List<String>.of(pinned),
  };

  Future<void> _persist() {
    _pendingSave = _pendingSave.then((_) async {
      try {
        await _store.writeJson(fileName, toJson());
      } on Object {}
    });
    return _pendingSave;
  }

  Future<void> flush() async {
    await _pendingSave;
    await emotion.flush();
  }

  void _update(void Function() mutate) {
    mutate();
    updatedAt = DateTime.now();
    notifyListeners();
    unawaited(_persist());
  }

  void setMode(PresenceMode value) {
    if (mode == value) return;
    _update(() => mode = value);
  }

  void setMood(Mood value) {
    if (mood == value) return;
    _update(() => mood = value);
  }

  void setEnergy(double value) {
    final double next = _clamp(value);
    if ((energy - next).abs() < 0.0001) return;
    _update(() => energy = next);
  }

  void interruptTask(String task) {
    final String trimmed = task.trim();
    if (trimmed.isEmpty) return;
    _update(() {
      interruptedTask = trimmed;
      pausedAt = DateTime.now();
    });
  }

  void resumeTask() {
    if (interruptedTask == null && pausedAt == null) return;
    _update(() {
      interruptedTask = null;
      pausedAt = null;
    });
  }

  void clearInterrupted() => resumeTask();

  void recordUserMessage(String text) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final EmotionReading fresh = EmotionLexicon.analyze(trimmed);
    final EmotionReading settled = _tickEmotion(trimmed);
    final Mood tone = _detectTone(trimmed);
    final String summary = _summarize(trimmed);
    _update(() {
      recentInteractions.add(
        RecentInteraction(text: summary, tone: tone.name, ts: DateTime.now()),
      );
      lastUserTone = tone.name;

      if (tone != Mood.neutral) mood = tone;

      final Mood? emotionMood = tone == Mood.neutral && fresh.confidence >= 0.3
          ? _moodForEmotion(settled)
          : null;
      if (emotionMood != null) {
        mood = emotionMood;
      }
      switch (tone) {
        case Mood.frustrated:
          energy = _clamp(energy - 0.05);
        case Mood.tired:
          energy = _clamp(energy - 0.04);
        case Mood.cheerful:
          energy = _clamp(energy + 0.03);
        case Mood.focused:
          energy = _clamp(energy + 0.01);
        case Mood.neutral:
          break;
      }
      _trimRecent();
    });
  }

  void recordAssistantReply(String text) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final int chars = trimmed.runes.length;
    _update(() {
      if (chars > 480) {
        energy = _clamp(energy - 0.03);
      } else if (chars < 40) {
        energy = _clamp(energy + 0.01);
      }
    });
  }

  void forgetOlderThan(int days) {
    final int safeDays = days < 0 ? 0 : days;
    final DateTime cutoff = DateTime.now().subtract(Duration(days: safeDays));
    _update(() {
      forgetBefore = cutoff;
      recentInteractions.removeWhere(
        (RecentInteraction r) => r.ts.isBefore(cutoff) && !isPinned(r.text),
      );
    });
  }

  void pin(String text) {
    final String summary = _summarize(text);
    if (summary.isEmpty || pinned.contains(summary)) return;
    _update(() => pinned.add(summary));
  }

  void unpin(String text) {
    final String summary = _summarize(text);
    if (!pinned.contains(summary)) return;
    _update(() => pinned.remove(summary));
  }

  bool isPinned(String text) {
    for (final String p in pinned) {
      if (p == text || p.contains(text) || text.contains(p)) return true;
    }
    return false;
  }

  void _trimRecent() {
    while (recentInteractions.length > maxRecentInteractions) {
      final int index = recentInteractions.indexWhere(
        (RecentInteraction r) => !isPinned(r.text),
      );
      if (index < 0) break;
      recentInteractions.removeAt(index);
    }
  }

  bool get shouldProactivelySpeak {
    switch (mode) {
      case PresenceMode.quiet:
        return false;
      case PresenceMode.focus:
        return (interruptedTask != null ||
                mood == Mood.frustrated ||
                (mood == Mood.tired && energy < 0.3)) &&
            energy >= 0.15;
      case PresenceMode.chat:
        return true;
    }
  }

  String? get resumeHint {
    final String? task = interruptedTask;
    if (task == null) return null;
    final DateTime? at = pausedAt;
    final String elapsed = at == null ? '' : '（已暂停${_elapsedLabel(at)}）';
    return '上次任务「$task」还没做完$elapsed，可以在合适时机问一句是否继续。';
  }

  String summaryBlock() {
    final StringBuffer b = StringBuffer('【在场状态】\n');
    b.writeln('当前模式：${mode.label}（${mode.strategy}）。');
    b.writeln('情绪：${mood.label}；最近用户语气：${Mood.parse(lastUserTone).label}。');
    b.writeln('能量：${(energy * 100).round()}%。');
    final String? task = interruptedTask;
    if (task != null) {
      b.writeln('有一个被打断的任务：「$task」，可在合适时机询问是否继续。');
    } else {
      b.writeln('当前没有被打断的任务。');
    }
    switch (mode) {
      case PresenceMode.quiet:
        b.writeln('安静模式：除非用户主动开口，否则禁止主动打扰；回复保持简短。');
      case PresenceMode.focus:
        b.writeln('专注模式：少寒暄，优先推进任务，不主动切换话题。');
      case PresenceMode.chat:
        b.writeln('闲聊模式：可自然承接情绪，先回应感受，再给可执行的建议。');
    }
    if (mood == Mood.tired) {
      b.writeln('用户可能疲惫：回复更短、分步给结论，必要时建议先休息。');
    } else if (mood == Mood.frustrated) {
      b.writeln('用户可能烦躁：先承认卡点，再给最小可验证的下一步，不堆解释。');
    }
    b.write('注意：情绪与能量只是交互风格提示，不是心理诊断。');
    return b.toString();
  }

  EmotionReading _tickEmotion(String text) {
    try {
      return emotion.update(EmotionLexicon.analyze(text));
    } on Object {
      return emotion.current;
    }
  }

  static Mood? _moodForEmotion(EmotionReading reading) {
    switch (reading.label) {
      case EmotionLabel.joy:
        return Mood.cheerful;
      case EmotionLabel.angry:
        return Mood.frustrated;
      case EmotionLabel.tired:
        return Mood.tired;
      case EmotionLabel.calm:
      case EmotionLabel.sad:
      case EmotionLabel.anxious:
      case EmotionLabel.neutral:
        return null;
    }
  }

  static Mood _detectTone(String text) {
    final String s = text.toLowerCase();
    const List<String> frustrated = <String>[
      '烦死',
      '烦',
      '崩溃',
      '无语',
      '气死',
      '受不了',
      '搞不定',
      '又错',
      '还是不行',
      '怎么又',
      '为什么还',
      '垃圾',
      '难用',
      '卡住',
      '麻了',
      '服了',
      '绝望',
      'damn',
      'shit',
      'fuck',
    ];
    const List<String> cheerful = <String>[
      '哈哈',
      '开心',
      '太好了',
      '太好',
      '好棒',
      '棒',
      '谢谢',
      '感谢',
      '喜欢',
      '太强',
      '牛',
      '赞',
      '爽',
      '嘿嘿',
      '真好',
      '搞定了',
      '成功了',
      '有了',
      'great',
      'thanks',
      'good',
      '🎉',
      '😀',
      '😄',
      '🥳',
    ];
    const List<String> tired = <String>[
      '好累',
      '累',
      '困',
      '熬夜',
      '撑不住',
      '疲惫',
      '头疼',
      '想睡',
      '休息',
      '明天再说',
      '没力气',
      '不想动',
      '先睡',
    ];
    const List<String> focused = <String>[
      '实现',
      '修复',
      '重构',
      '编译',
      '测试',
      '部署',
      '代码',
      '报错',
      '分析',
      '设计',
      '需求',
      '继续',
      '检查',
      '优化',
      '任务',
      '排查',
      '接入',
      '跑一下',
      '写一个',
      '改一下',
    ];
    if (frustrated.any(s.contains)) return Mood.frustrated;
    if (cheerful.any(s.contains)) return Mood.cheerful;
    if (tired.any(s.contains)) return Mood.tired;
    if (focused.any(s.contains)) return Mood.focused;

    final int questionMarks =
        text.split('?').length - 1 + text.split('？').length - 1;
    if (questionMarks >= 3) return Mood.frustrated;

    final int chars = text.runes.length;
    if (chars > 160) return Mood.focused;
    return Mood.neutral;
  }

  static String _summarize(String text) {
    final String collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final List<int> runes = collapsed.runes.toList();
    if (runes.length <= _summaryMaxChars) return collapsed;
    return '${String.fromCharCodes(runes.take(_summaryMaxChars))}…';
  }

  static String _elapsedLabel(DateTime since) {
    final Duration d = DateTime.now().difference(since);
    if (d.inMinutes < 1) return '不到 1 分钟';
    if (d.inHours < 1) return ' ${d.inMinutes} 分钟';
    if (d.inDays < 1) return ' ${d.inHours} 小时';
    return ' ${d.inDays} 天';
  }

  static double _clamp(double v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v);

  static double _asDouble(dynamic v, double fallback) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? fallback;
    return fallback;
  }
}
