
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'store.dart';

enum VersionStatus { draft, review, final_ }

String _statusName(VersionStatus status) => switch (status) {
      VersionStatus.draft => 'draft',
      VersionStatus.review => 'review',
      VersionStatus.final_ => 'final',
    };

VersionStatus _statusFrom(Object? raw) => switch (raw?.toString()) {
      'review' => VersionStatus.review,
      'final' => VersionStatus.final_,
      _ => VersionStatus.draft,
    };

int _asInt(Object? raw) {
  if (raw is num) return raw.toInt();
  return int.tryParse(raw?.toString() ?? '') ?? 0;
}

class DeliverableVersion {
  DeliverableVersion({
    required this.id,
    required this.name,
    required this.version,
    required this.status,
    required this.filePath,
    required this.sha256,
    required this.note,
    required this.createdAt,
    this.parentVersion,
  });

  final String id;

  final String name;

  final int version;

  final VersionStatus status;

  final String filePath;

  final String sha256;

  final String note;

  final DateTime createdAt;

  final int? parentVersion;

  DeliverableVersion copyWith({VersionStatus? status}) => DeliverableVersion(
        id: id,
        name: name,
        version: version,
        status: status ?? this.status,
        filePath: filePath,
        sha256: sha256,
        note: note,
        createdAt: createdAt,
        parentVersion: parentVersion,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'version': version,
        'status': _statusName(status),
        'file_path': filePath,
        'sha256': sha256,
        'note': note,
        'created_at': createdAt.toIso8601String(),
        'parent_version': parentVersion,
      };

  static DeliverableVersion fromJson(Map<String, dynamic> json) {
    return DeliverableVersion(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      version: _asInt(json['version']),
      status: _statusFrom(json['status']),
      filePath: (json['file_path'] ?? '').toString(),
      sha256: (json['sha256'] ?? '').toString(),
      note: (json['note'] ?? '').toString(),
      createdAt: DateTime.tryParse((json['created_at'] ?? '').toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      parentVersion:
          json['parent_version'] == null ? null : _asInt(json['parent_version']),
    );
  }
}

class DeliveryVersions {
  DeliveryVersions(this.store);

  final HarnessStore store;

  static final RegExp _allowed = RegExp(r'[\u4e00-\u9fa5A-Za-z0-9]');

  static String slug(String name) {
    final StringBuffer out = StringBuffer();
    for (final int rune in name.runes) {
      final String ch = String.fromCharCode(rune);
      out.write(_allowed.hasMatch(ch) ? ch : '-');
    }
    final String result = out.toString();
    return result.isEmpty ? 'untitled' : result;
  }

  static String _extension(String extension) {
    String ext = extension.trim().toLowerCase();
    while (ext.startsWith('.')) {
      ext = ext.substring(1);
    }
    ext = ext.replaceAll(RegExp('[^a-z0-9]'), '');
    return ext.isEmpty ? 'txt' : ext;
  }

  String _dir(String slug) => 'work/deliverables/$slug';

  String _indexPath(String slug) => '${_dir(slug)}/index.json';

  String _versionPath(String slug, int version, String extension) =>
      '${_dir(slug)}/v$version.$extension';

  Future<List<DeliverableVersion>> _read(String slug) async {
    final Map<String, dynamic> index = await store.readJson(_indexPath(slug));
    final Object? raw = index['versions'];
    if (raw is! List) return <DeliverableVersion>[];
    final List<DeliverableVersion> versions = <DeliverableVersion>[];
    for (final Object? item in raw) {
      if (item is Map) {
        versions.add(
          DeliverableVersion.fromJson(Map<String, dynamic>.from(item)),
        );
      }
    }
    versions.sort((DeliverableVersion a, DeliverableVersion b) =>
        a.version.compareTo(b.version));
    return versions;
  }

  Future<void> _write(
    String slug,
    String name,
    List<DeliverableVersion> versions,
  ) async {
    versions.sort((DeliverableVersion a, DeliverableVersion b) =>
        a.version.compareTo(b.version));
    await store.writeJson(_indexPath(slug), <String, dynamic>{
      'name': name,
      'slug': slug,
      'versions':
          versions.map((DeliverableVersion v) => v.toJson()).toList(),
    });
  }

  Future<DeliverableVersion> _createDraft(
    String name,
    List<int> bytes, {
    required String extension,
    required String note,
    required int? parentVersion,
  }) async {
    final String slug = DeliveryVersions.slug(name);
    final List<DeliverableVersion> versions = await _read(slug);
    final int next = versions.isEmpty ? 1 : versions.last.version + 1;
    final String ext = _extension(extension);
    final String relative = _versionPath(slug, next, ext);
    final File target = store.file(relative);

    if (!path.isWithin(store.file(_dir(slug)).absolute.path, target.absolute.path)) {
      throw StateError('非法交付物路径：$relative');
    }

    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes, flush: true);

    final DeliverableVersion version = DeliverableVersion(
      id: '$slug-v$next',
      name: name,
      version: next,
      status: VersionStatus.draft,
      filePath: relative,
      sha256: sha256.convert(bytes).toString(),
      note: note,
      createdAt: DateTime.now(),
      parentVersion: parentVersion,
    );
    versions.add(version);
    await _write(slug, name, versions);
    return version;
  }

  Future<DeliverableVersion> saveDraft(
    String name,
    List<int> bytes, {
    String extension = 'txt',
    String note = '',
  }) {
    return _createDraft(
      name,
      bytes,
      extension: extension,
      note: note,
      parentVersion: null,
    );
  }

  Future<List<DeliverableVersion>> list(String name) {
    return _read(DeliveryVersions.slug(name));
  }

  Future<String> readText(String name, int version) async {
    final DeliverableVersion found = await _find(name, version);
    final File file = store.file(found.filePath);
    if (!await file.exists()) {
      throw StateError('交付物「$name」版本 $version 的文件缺失：${found.filePath}');
    }
    return utf8.decode(await file.readAsBytes());
  }

  Future<DeliverableVersion> submit(String name, int version) {
    return _transition(
      name,
      version,
      from: VersionStatus.draft,
      to: VersionStatus.review,
    );
  }

  Future<DeliverableVersion> finalize(String name, int version) {
    return _transition(
      name,
      version,
      from: VersionStatus.review,
      to: VersionStatus.final_,
    );
  }

  Future<DeliverableVersion> revise(
    String name,
    int fromVersion,
    List<int> bytes, {
    String extension = 'txt',
    String note = '',
  }) async {
    await _find(name, fromVersion);
    return _createDraft(
      name,
      bytes,
      extension: extension,
      note: note,
      parentVersion: fromVersion,
    );
  }

  Future<DeliverableVersion> _find(String name, int version) async {
    final List<DeliverableVersion> versions = await list(name);
    for (final DeliverableVersion v in versions) {
      if (v.version == version) return v;
    }
    throw StateError('交付物「$name」不存在版本 $version');
  }

  Future<DeliverableVersion> _transition(
    String name,
    int version, {
    required VersionStatus from,
    required VersionStatus to,
  }) async {
    final String slug = DeliveryVersions.slug(name);
    final List<DeliverableVersion> versions = await _read(slug);
    int index = -1;
    for (int i = 0; i < versions.length; i++) {
      if (versions[i].version == version) {
        index = i;
        break;
      }
    }
    if (index == -1) {
      throw StateError('交付物「$name」不存在版本 $version');
    }
    final VersionStatus current = versions[index].status;
    if (current != from) {
      throw StateError(
        '非法状态转换：${_statusName(current)} → ${_statusName(to)}'
        '（交付物「$name」版本 $version）',
      );
    }
    final DeliverableVersion updated = versions[index].copyWith(status: to);
    versions[index] = updated;
    await _write(slug, name, versions);
    return updated;
  }
}
