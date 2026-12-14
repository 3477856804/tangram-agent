import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class HarnessStore {
  HarnessStore._(this.root);

  static HarnessStore? _instance;
  static Future<HarnessStore>? _initializing;
  final Directory root;

  static Future<HarnessStore> instance() async {
    final existing = _instance;
    if (existing != null) return existing;
    // 并发调用共享同一次初始化，避免启动期竞态重复建目录。
    final Future<HarnessStore>? pending = _initializing;
    if (pending != null) return pending;
    final Future<HarnessStore> init = _createInstance();
    _initializing = init;
    try {
      return await init;
    } finally {
      _initializing = null;
    }
  }

  static Future<HarnessStore> _createInstance() async {
    Directory base;
    try {
      base = await getApplicationDocumentsDirectory();
    } on Object {
      base = Directory.systemTemp;
    }
    final dir = Directory('${base.path}/tangram_harness');
    if (!await dir.exists()) await dir.create(recursive: true);
    for (final sub in <String>[
      'models',
      'cards',
      'plugins',
      'work',
      'downloads',
      'sandbox',
    ]) {
      final d = Directory('${dir.path}/$sub');
      if (!await d.exists()) await d.create(recursive: true);
    }
    _instance = HarnessStore._(dir);
    return _instance!;
  }

  static void overrideForTest(Directory dir) {
    _initializing = null;
    _instance = HarnessStore._(dir);
  }

  static HarnessStore instanceSyncForTest() {
    final HarnessStore? store = _instance;
    if (store == null) {
      throw StateError('Call HarnessStore.overrideForTest first.');
    }
    return store;
  }

  Directory sub(String name) => Directory('${root.path}/$name');

  File file(String relative) => File('${root.path}/$relative');

  Future<Map<String, dynamic>> readJson(
    String relative, {
    Map<String, dynamic> fallback = const <String, dynamic>{},
  }) async {
    try {
      final f = file(relative);
      if (!await f.exists()) return Map<String, dynamic>.of(fallback);
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is Map) {
        return decoded.map((dynamic k, dynamic v) => MapEntry(k.toString(), v));
      }
    } on Object {}
    return Map<String, dynamic>.of(fallback);
  }

  Future<List<dynamic>> readList(String relative) async {
    try {
      final f = file(relative);
      if (!await f.exists()) return <dynamic>[];
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is List) return decoded;
    } on Object {}
    return <dynamic>[];
  }

  Future<void> writeJson(String relative, Object? value) async {
    final f = file(relative);
    final parent = f.parent;
    if (!await parent.exists()) await parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(value), flush: true);
    await tmp.rename(f.path);
  }

  Future<List<Map<String, dynamic>>> readRecords(String key) async {
    final raw = await readList('$key.json');
    return raw
        .whereType<Map>()
        .map(
          (Map<dynamic, dynamic> m) =>
              m.map((dynamic k, dynamic v) => MapEntry(k.toString(), v)),
        )
        .toList();
  }

  Future<void> writeRecords(
    String key,
    List<Map<String, dynamic>> records,
  ) async {
    await writeJson('$key.json', records);
  }

  Future<int> insert(String key, Map<String, dynamic> record) async {
    final records = await readRecords(key);
    int maxId = 0;
    for (final r in records) {
      final id = r['id'];
      if (id is int && id > maxId) maxId = id;
    }
    final next = maxId + 1;
    records.add(<String, dynamic>{'id': next, ...record});
    await writeRecords(key, records);
    return next;
  }

  Future<bool> update(String key, int id, Map<String, dynamic> changes) async {
    final records = await readRecords(key);
    var changed = false;
    for (var i = 0; i < records.length; i++) {
      if (records[i]['id'] == id) {
        records[i] = <String, dynamic>{...records[i], ...changes};
        changed = true;
        break;
      }
    }
    if (changed) await writeRecords(key, records);
    return changed;
  }

  Future<bool> remove(String key, int id) async {
    final records = await readRecords(key);
    final before = records.length;
    records.removeWhere((Map<String, dynamic> r) => r['id'] == id);
    if (records.length == before) return false;
    await writeRecords(key, records);
    return true;
  }

  List<Map<String, dynamic>> scanFiles(
    String subDir, {
    Set<String> extensions = const <String>{'.gguf', '.json'},
  }) {
    final dir = sub(subDir);
    if (!dir.existsSync()) return <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (extensions.isNotEmpty &&
          !extensions.any((String e) => name.toLowerCase().endsWith(e))) {
        continue;
      }
      final stat = entity.statSync();
      out.add(<String, dynamic>{
        'name': name,
        'path': entity.path,
        'size': stat.size,
        'modified': stat.modified.toIso8601String(),
      });
    }
    out.sort(
      (Map<String, dynamic> a, Map<String, dynamic> b) =>
          (a['name'] as String).compareTo(b['name'] as String),
    );
    return out;
  }

  bool get writable {
    try {
      final probe = File('${root.path}/.write_probe');
      probe.writeAsStringSync('ok');
      probe.deleteSync();
      return true;
    } on Object {
      return false;
    }
  }

  int get totalModelBytes {
    final dir = sub('models');
    if (!dir.existsSync()) return 0;
    var total = 0;
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is File) total += entity.statSync().size;
    }
    return total;
  }
}
