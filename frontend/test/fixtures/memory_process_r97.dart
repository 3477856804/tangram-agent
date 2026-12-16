import 'dart:convert';
import 'dart:io';

import 'package:tangram/harness/memory_store.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('usage: memory_process_r97.dart <root> <write|read|export|import> [snapshot]');
    exit(64);
  }
  final MemoryStore store = MemoryStore(Directory(args[0]));
  if (args[1] == 'export') {
    final Map<String, dynamic> snapshot = await store.exportSnapshot();
    stdout.writeln(jsonEncode(snapshot));
    return;
  }
  if (args[1] == 'import') {
    final Map<String, dynamic> snapshot =
        jsonDecode(File(args[2]).readAsStringSync()) as Map<String, dynamic>;
    final MemoryImportResult result = await store.importSnapshot(snapshot);
    stdout.writeln(jsonEncode(result.toJson()));
    if (!result.ok) exit(3);
    return;
  }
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
  if (args[1] == 'read-any') {
    final List<MemoryFact> facts = await store.listFacts();
    if (facts.isEmpty) {
      stderr.writeln('recall failed: empty memory');
      exit(2);
    }
    for (final MemoryFact fact in facts) {
      stdout.writeln('recalled:${fact.text}');
    }
    return;
  }
  final List<MemoryFact> facts = await store.searchFacts('回答 结论 中文');
  if (facts.isEmpty || !facts.first.text.contains('先给结论')) {
    stderr.writeln('recall failed');
    exit(2);
  }
  stdout.writeln('recalled:${facts.first.text}');
}
