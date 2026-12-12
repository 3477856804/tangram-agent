
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:tangram/harness/secret_patterns.dart';

class AuditEvent {
  AuditEvent({
    required this.id,
    required this.category,
    required this.action,
    this.decision = 'info',
    this.actor = 'system',
    this.detail = '',
    required this.ts,
    this.prevHash = '',
    this.hash = '',
    this.originHash = '',
  });

  final String id;
  final String category;
  final String action;
  final String decision;
  final String actor;
  final String detail;
  final double ts;
  final String prevHash;
  final String hash;

  final String originHash;

  String computeHash() => sha256
      .convert(utf8.encode(
        '$prevHash|$category|$action|$decision|$actor|$detail|${ts.toString()}',
      ))
      .toString();

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'category': category,
        'action': action,
        'decision': decision,
        'actor': actor,
        'detail': detail,
        'ts': ts,
        if (prevHash.isNotEmpty) 'prevHash': prevHash,
        if (hash.isNotEmpty) 'hash': hash,
        if (originHash.isNotEmpty) 'originHash': originHash,
      };

  factory AuditEvent.fromJson(Map<String, dynamic> json) {
    final Object? rawTs = json['ts'];
    double ts = 0;
    if (rawTs is num) {
      ts = rawTs.toDouble();
    } else if (rawTs is String) {
      ts = double.tryParse(rawTs) ?? 0;
    }
    final Object? rawPrevHash = json['prevHash'] ?? json['prev_hash'];
    final Object? rawOriginHash = json['originHash'] ?? json['origin_hash'];
    return AuditEvent(
      id: json['id']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      action: json['action']?.toString() ?? '',
      decision: json['decision']?.toString() ?? 'info',
      actor: json['actor']?.toString() ?? 'system',
      detail: json['detail']?.toString() ?? '',
      ts: ts,
      prevHash: rawPrevHash?.toString() ?? '',
      hash: json['hash']?.toString() ?? '',
      originHash: rawOriginHash?.toString() ?? '',
    );
  }
}

abstract final class SecretRedactor {
  static String redact(String input) => redactSecrets(input);
}

class AuditLog {

  AuditLog({required this.store})
      : _root = _rootOf(store),
        _maxFileBytes = _defaultMaxFileBytes;

  AuditLog.forDirectory(Directory root, {int maxFileBytes = _defaultMaxFileBytes})
      : store = null,
        _root = root,
        _maxFileBytes = maxFileBytes;

  final Object? store;

  final Directory _root;

  final int _maxFileBytes;

  static const int _defaultMaxFileBytes = 512 * 1024;

  static const String _relativePath = 'audit/audit.jsonl';
  static const String _auditDirName = 'audit';
  static const String _currentFileName = 'audit.jsonl';

  static final RegExp _rotatedName =
      RegExp(r'^audit-(\d{8}-\d{6})-(\d+)\.jsonl$');

  static Directory _rootOf(Object? store) {
    final dynamic s = store;
    return s.root as Directory;
  }

  int _seq = 0;

  int _rotateSeq = 0;

  Future<void> _writeChain = Future<void>.value();

  String? _tailHash;
  bool _tailHashLoaded = false;

  File get _file => File('${_root.path}/$_relativePath');

  Directory get _dir => Directory('${_root.path}/$_auditDirName');

  Future<void> flush() => _writeChain;

  Future<void> _ensureDir() async {
    if (!await _dir.exists()) await _dir.create(recursive: true);
  }

  String _nextId() {
    _seq++;
    return 'audit-${DateTime.now().microsecondsSinceEpoch}-$_seq';
  }

  String _rotationStamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  Future<File> _rotateCurrentFile() async {
    final String stamp = _rotationStamp(DateTime.now());
    File target;
    while (true) {
      _rotateSeq++;
      final String name =
          'audit-$stamp-${_rotateSeq.toString().padLeft(3, '0')}.jsonl';
      target = File('${_dir.path}/$name');
      if (!await target.exists()) break;
    }
    await _file.rename(target.path);
    return target;
  }

  Future<String> _writeRotationMarker(String prevHash, String oldName) async {
    final AuditEvent marker = AuditEvent(
      id: _nextId(),
      category: 'audit',
      action: 'rotated',
      decision: 'info',
      actor: 'system',
      detail: SecretRedactor.redact('prev=$prevHash file=$oldName'),
      ts: DateTime.now().microsecondsSinceEpoch / 1000000,
      prevHash: prevHash,
    );
    final Map<String, dynamic> json = marker.toJson()
      ..['hash'] = marker.computeHash();
    final IOSink sink = _file.openWrite(mode: FileMode.append);
    sink.writeln(jsonEncode(json));
    await sink.flush();
    await sink.close();
    return json['hash'] as String;
  }

  Future<String?> _readLastNonEmptyLine(File f) async {
    if (!await f.exists()) return null;
    final int length = await f.length();
    if (length == 0) return null;
    final RandomAccessFile raf = await f.open();
    try {
      const int chunkSize = 8192;
      int end = length;
      String buf = '';
      while (end > 0) {
        final int start = end - chunkSize < 0 ? 0 : end - chunkSize;
        await raf.setPosition(start);
        final List<int> bytes = await raf.read(end - start);
        buf = utf8.decode(bytes, allowMalformed: true) + buf;
        end = start;

        final String trimmedEnd = buf.replaceAll(RegExp(r'\s+$'), '');
        if (trimmedEnd.isEmpty) {
          if (end == 0) return null;
          buf = '';
          continue;
        }
        final int nl = trimmedEnd.lastIndexOf('\n');
        if (nl >= 0) {
          final String last = trimmedEnd.substring(nl + 1).trim();
          if (last.isNotEmpty) return last;
          buf = trimmedEnd.substring(0, nl);
          continue;
        }
        if (end == 0) {
          final String last = trimmedEnd.trim();
          return last.isEmpty ? null : last;
        }

      }
      return null;
    } finally {
      await raf.close();
    }
  }

  static String? _hashOfLine(String line) {
    try {
      final Object? decoded = jsonDecode(line);
      if (decoded is! Map) return null;
      return AuditEvent.fromJson(
        decoded.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
      ).hash;
    } on Object {
      return null;
    }
  }

  Future<String> _fullTailHash(File f) async {
    final List<AuditEvent> events = await _readEventsFromFile(f);
    return events.isEmpty ? '' : events.last.hash;
  }

  Future<String> _rotatedTailHash() async {
    final List<File> rotated = await _rotatedFiles();
    for (final File f in rotated.reversed) {
      final String? lastLine = await _readLastNonEmptyLine(f);
      if (lastLine == null) continue;
      final String? hash = _hashOfLine(lastLine);
      if (hash != null) return hash;
      return _fullTailHash(f);
    }
    return '';
  }

  Future<String> _loadTailHash() async {
    if (_tailHashLoaded) return _tailHash ?? '';
    String tail = '';
    final String? lastLine = await _readLastNonEmptyLine(_file);
    if (lastLine != null) {
      tail = _hashOfLine(lastLine) ?? await _fullTailHash(_file);
    } else {
      tail = await _rotatedTailHash();
    }
    _tailHash = tail;
    _tailHashLoaded = true;
    return tail;
  }

  void _invalidateTailHash() {
    _tailHash = null;
    _tailHashLoaded = false;
  }

  Future<List<File>> _rotatedFiles() async {
    if (!await _dir.exists()) return <File>[];
    final List<File> out = <File>[];
    await for (final FileSystemEntity e in _dir.list(followLinks: false)) {
      if (e is! File) continue;
      final String name = e.path.split('/').last;
      if (name == _currentFileName) continue;
      if (!_rotatedName.hasMatch(name)) continue;
      out.add(e);
    }
    out.sort(_compareRotatedNames);
    return out;
  }

  static int _compareRotatedNames(File a, File b) {
    final String na = a.path.split('/').last;
    final String nb = b.path.split('/').last;
    final RegExpMatch? ma = _rotatedName.firstMatch(na);
    final RegExpMatch? mb = _rotatedName.firstMatch(nb);
    if (ma != null && mb != null) {
      final int byStamp = ma.group(1)!.compareTo(mb.group(1)!);
      if (byStamp != 0) return byStamp;
      final int sa = int.parse(ma.group(2)!);
      final int sb = int.parse(mb.group(2)!);
      if (sa != sb) return sa.compareTo(sb);
    }
    return na.compareTo(nb);
  }

  Future<List<File>> _allLogFiles() async {
    final List<File> files = await _rotatedFiles();
    if (await _file.exists()) files.add(_file);
    return files;
  }

  Future<void> append({
    required String category,
    required String action,
    String decision = 'info',
    String actor = 'system',
    String detail = '',
  }) {
    final AuditEvent draft = AuditEvent(
      id: _nextId(),
      category: category,
      action: action,
      decision: decision,
      actor: actor,
      detail: SecretRedactor.redact(detail),
      ts: DateTime.now().microsecondsSinceEpoch / 1000000,
    );
    return _appendChained(draft);
  }

  Future<void> _appendChained(AuditEvent draft) {
    final Future<void> write = _writeChain.then((_) async {
      try {
        await _ensureDir();

        String prevHash = await _loadTailHash();

        if (await _file.exists() &&
            await _file.length() >= _maxFileBytes) {
          final File rotated = await _rotateCurrentFile();
          final String rotatedName = rotated.path.split('/').last;
          prevHash = await _writeRotationMarker(prevHash, rotatedName);
        }
        final AuditEvent event = AuditEvent(
          id: draft.id,
          category: draft.category,
          action: draft.action,
          decision: draft.decision,
          actor: draft.actor,
          detail: draft.detail,
          ts: draft.ts,
          prevHash: prevHash,
          originHash: draft.originHash,
        );
        final Map<String, dynamic> json = event.toJson()
          ..['hash'] = event.computeHash();
        final IOSink sink = _file.openWrite(mode: FileMode.append);
        sink.writeln(jsonEncode(json));
        await sink.flush();
        await sink.close();
        _tailHash = json['hash'] as String;
        _tailHashLoaded = true;
      } catch (e) {

        _invalidateTailHash();
        rethrow;
      }
    });

    _writeChain = write.catchError((Object _) {});
    return write;
  }

  Future<List<AuditEvent>> _readEvents() async {
    final List<AuditEvent> out = <AuditEvent>[];
    for (final File f in await _allLogFiles()) {
      out.addAll(await _readEventsFromFile(f));
    }
    return out;
  }

  Future<List<AuditEvent>> _readEventsFromFile(File f) async {
    if (!await f.exists()) return <AuditEvent>[];
    final String raw = await f.readAsString();
    final List<AuditEvent> out = <AuditEvent>[];
    for (final String line in const LineSplitter().convert(raw)) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final Object? decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          out.add(AuditEvent.fromJson(
            decoded.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
          ));
        }
      } on Object {

      }
    }
    return out;
  }

  Future<List<AuditEvent>> all() async {
    await _writeChain;
    return _readEvents();
  }

  Future<List<AuditEvent>> query({
    String? category,
    double? since,
    int limit = 200,
  }) async {
    final List<AuditEvent> events = await all();
    final List<AuditEvent> filtered = <AuditEvent>[];
    for (final AuditEvent e in events) {
      if (category != null && category.isNotEmpty && e.category != category) {
        continue;
      }
      if (since != null && e.ts < since) continue;
      filtered.add(e);
    }
    if (limit <= 0) return <AuditEvent>[];
    if (filtered.length <= limit) return filtered;
    return filtered.sublist(filtered.length - limit);
  }

  Future<Map<String, dynamic>> stats() async {
    final List<AuditEvent> events = await all();
    final Map<String, int> byCategory = <String, int>{};
    final Map<String, int> byDecision = <String, int>{};
    for (final AuditEvent e in events) {
      byCategory[e.category] = (byCategory[e.category] ?? 0) + 1;
      byDecision[e.decision] = (byDecision[e.decision] ?? 0) + 1;
    }
    return <String, dynamic>{
      'total': events.length,
      'by_category': byCategory,
      'by_decision': byDecision,
    };
  }

  Future<Map<String, dynamic>> verifyChain() async {
    await _writeChain;
    final List<AuditEvent> events = await _readEvents();
    int legacy = 0;
    String expectedPrev = '';
    for (int i = 0; i < events.length; i++) {
      final AuditEvent e = events[i];
      if (e.hash.isEmpty) {
        legacy++;
        expectedPrev = e.hash;
        continue;
      }
      if (e.prevHash != expectedPrev) {
        return <String, dynamic>{
          'ok': false,
          'total': events.length,
          'broken_at': i,
          'legacy': legacy,
          'reason': '第 ${i + 1} 条事件的 prevHash 与上一条事件的 hash 不一致'
              '（期望 "$expectedPrev"，实际 "${e.prevHash}"）',
        };
      }
      if (e.computeHash() != e.hash) {
        return <String, dynamic>{
          'ok': false,
          'total': events.length,
          'broken_at': i,
          'legacy': legacy,
          'reason': '第 ${i + 1} 条事件内容与存储 hash 不匹配，疑似被篡改',
        };
      }
      expectedPrev = e.hash;
    }
    return <String, dynamic>{
      'ok': true,
      'total': events.length,
      'broken_at': null,
      'legacy': legacy,
      'reason': legacy == 0
          ? '哈希链完整（共 ${events.length} 条）'
          : '哈希链完整（共 ${events.length} 条，其中 $legacy 条旧格式事件无 hash）',
    };
  }

  Future<String> exportJsonl() async {
    await _writeChain;
    final StringBuffer buf = StringBuffer();
    final Set<String> seenIds = <String>{};
    for (final File f in await _allLogFiles()) {
      if (!await f.exists()) continue;
      final String raw = await f.readAsString();
      for (final String line in const LineSplitter().convert(raw)) {
        final String trimmed = line.trim();
        if (trimmed.isEmpty) {
          buf.writeln(line);
          continue;
        }
        String? id;
        try {
          final Object? decoded = jsonDecode(trimmed);
          if (decoded is Map) {
            final Object? rawId = decoded['id'];
            id = rawId?.toString() ?? '';
          }
        } on Object {

          id = null;
        }
        if (id != null && id.isNotEmpty) {
          if (!seenIds.add(id)) continue;
        }
        buf.writeln(line);
      }
    }
    return buf.toString();
  }

  Future<int> importJsonl(String content) async {
    final List<String> lines = const LineSplitter().convert(content);
    int imported = 0;
    await _ensureDir();
    for (final String line in lines) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      AuditEvent event;
      try {
        final Object? decoded = jsonDecode(trimmed);
        if (decoded is! Map) continue;
        event = AuditEvent.fromJson(
          decoded.map((Object? k, Object? v) => MapEntry(k.toString(), v)),
        );
      } on Object {
        continue;
      }
      if (event.id.isEmpty || event.category.isEmpty || event.action.isEmpty) {
        continue;
      }
      final AuditEvent safe = AuditEvent(
        id: event.id,
        category: event.category,
        action: event.action,
        decision: event.decision,
        actor: event.actor,
        detail: SecretRedactor.redact(event.detail),
        ts: event.ts,
        originHash: event.hash,
      );
      await _appendChained(safe);
      imported++;
    }
    return imported;
  }
}
