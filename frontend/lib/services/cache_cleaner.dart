import 'dart:io';

import 'package:path_provider/path_provider.dart';

class CacheCleanResult {
  const CacheCleanResult(this.freedBytes, this.fileCount);
  final int freedBytes;
  final int fileCount;
  String get freedText {
    if (freedBytes < 1024) return '$freedBytes B';
    if (freedBytes < 1024 * 1024) {
      return '${(freedBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(freedBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class CacheCleaner {
  CacheCleaner._();

  static bool _isTempName(String name) {
    final String l = name.toLowerCase();
    return l.contains('.part') ||
        l.endsWith('.tmp') ||
        l.endsWith('.download') ||
        l.endsWith('.crdownload');
  }

  static Future<CacheCleanResult> clean() async {
    int freed = 0;
    int count = 0;
    final List<Directory> roots = <Directory>[];

    try {
      roots.add(await getTemporaryDirectory());
    } on Object {}

    Directory? ext;
    if (Platform.isAndroid) {
      try {
        ext = await getExternalStorageDirectory();
      } on Object {
        ext = null;
      }
    }
    Directory docs;
    try {
      docs = await getApplicationDocumentsDirectory();
    } on Object {
      docs = await getTemporaryDirectory();
    }
    for (final Directory? base in <Directory?>[ext, docs]) {
      if (base == null) continue;
      roots.add(Directory('${base.path}/ota'));
      roots.add(Directory('${base.path}/tangram_harness'));
      roots.add(Directory('${base.path}/tmp'));
    }

    for (final Directory root in roots) {
      if (!await root.exists()) continue;
      try {
        if (root.path.endsWith('tangram_harness')) {
          await for (final FileSystemEntity e in root.list(
            recursive: true,
            followLinks: false,
          )) {
            if (e is File && _isTempName(e.uri.pathSegments.last)) {
              final int len = await e.length();
              await e.delete();
              freed += len;
              count++;
            }
          }
        } else if (root.path.endsWith('ota')) {
          final List<File> apks = <File>[];
          await for (final FileSystemEntity e in root.list()) {
            if (e is! File) continue;
            final String name = e.uri.pathSegments.last.toLowerCase();
            if (_isTempName(name)) {
              final int len = await e.length();
              await e.delete();
              freed += len;
              count++;
            } else if (name.endsWith('.apk')) {
              apks.add(e);
            }
          }

          apks.sort(
            (File a, File b) =>
                b.statSync().modified.compareTo(a.statSync().modified),
          );
          for (final File old in apks.skip(1)) {
            try {
              final int len = await old.length();
              await old.delete();
              freed += len;
              count++;
            } on Object {}
          }
        } else {
          await for (final FileSystemEntity e in root.list(
            recursive: true,
            followLinks: false,
          )) {
            try {
              if (e is File) {
                final int len = await e.length();
                await e.delete();
                freed += len;
                count++;
              } else if (e is Directory) {
                await e.delete(recursive: true);
              }
            } on Object {}
          }
        }
      } on Object {}
    }
    return CacheCleanResult(freed, count);
  }
}
