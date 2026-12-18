library;

class StartupStage {
  const StartupStage({
    required this.name,
    required this.startedAtMs,
    required this.durationMs,
    this.budgetMs = 0,
    this.background = false,
  });

  final String name;
  final int startedAtMs;
  final int durationMs;
  final int budgetMs;
  final bool background;

  bool get overBudget => budgetMs > 0 && durationMs > budgetMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'started_at_ms': startedAtMs,
    'duration_ms': durationMs,
    'budget_ms': budgetMs,
    'background': background,
  };
}

class StartupTimeline {
  StartupTimeline({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static final StartupTimeline global = StartupTimeline();

  final DateTime Function() _clock;
  final List<StartupStage> _stages = <StartupStage>[];
  int? _lastMarkMs;

  void mark(String name, {int budgetMs = 0, bool background = false}) {
    final int nowMs = _clock().millisecondsSinceEpoch;
    final int startedAtMs = _lastMarkMs ?? nowMs;
    final int durationMs = _lastMarkMs == null ? 0 : nowMs - _lastMarkMs!;
    _stages.add(
      StartupStage(
        name: name,
        startedAtMs: startedAtMs,
        durationMs: durationMs,
        budgetMs: budgetMs,
        background: background,
      ),
    );
    _lastMarkMs = nowMs;
  }

  Map<String, dynamic> report() {
    final List<Map<String, dynamic>> stages = _stages
        .map((StartupStage s) => s.toJson())
        .toList();
    int totalMs = 0;
    for (final StartupStage s in _stages) {
      totalMs += s.durationMs;
    }
    final List<String> overBudget = _stages
        .where((StartupStage s) => s.overBudget)
        .map((StartupStage s) => s.name)
        .toList();
    return <String, dynamic>{
      'stages': stages,
      'total_ms': totalMs,
      'over_budget': overBudget,
    };
  }

  void reset() {
    _stages.clear();
    _lastMarkMs = null;
  }
}
