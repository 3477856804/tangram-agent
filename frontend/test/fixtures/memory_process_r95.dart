import 'dart:io';

import 'package:tangram/harness/memory_store.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln('usage: memory_process_r95.dart <root> <write|read>');
    exit(64);
  }
  final MemoryStore store = MemoryStore(Directory(args[0]));
  if (args[1] == 'write') {
    final MemorySaveResult saved = await store.saveFact(
      '以后回答先给结论，使用简短中文',
      source: 'process-restart-test',
      tags: const <String>['preference'],
    );
    stdout.writeln('${saved.ok}:${saved.reason}:${saved.fact?.id ?? ''}');
    if (!saved.ok) exit(1);
    return;
  }
  final List<MemoryFact> facts = await store.searchFacts('回答 结论 中文');
  if (facts.isEmpty || !facts.first.text.contains('先给结论')) {
    stderr.writeln('recall failed');
    exit(2);
  }
  stdout.writeln('recalled:${facts.first.text}');
}
