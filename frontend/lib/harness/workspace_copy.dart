import 'dart:io';

import 'package:path/path.dart' as p;

/// 工作区内置 shell 的安全复制实现。
///
/// 不调用宿主 `cp`，因此在没有真实 shell 的兜底路径上也能复制目录。
/// 符号链接一律拒绝：既避免读到工作区外的文件，也避免链接环导致递归失控。
abstract final class WorkspaceCopy {
  static Future<Map<String, dynamic>> copy({
    required String root,
    required String source,
    required String destination,
  }) async {
    try {
      final Directory rootDir = Directory(root);
      if (!rootDir.existsSync()) {
        return _failure('工作区不存在：$root');
      }
      final String canonicalRoot = rootDir.resolveSymbolicLinksSync();
      final String sourcePath = p.normalize(p.absolute(source));
      final String destinationPath = p.normalize(p.absolute(destination));
      if (!_inside(canonicalRoot, sourcePath) ||
          !_inside(canonicalRoot, destinationPath)) {
        return _failure('cp: 路径越界被拒绝');
      }
      if (sourcePath == destinationPath) {
        return _failure('cp: 源和目标相同');
      }

      final FileSystemEntityType sourceType = FileSystemEntity.typeSync(
        sourcePath,
        followLinks: false,
      );
      if (sourceType == FileSystemEntityType.notFound) {
        return _failure('cp: $source: No such file or directory');
      }
      if (sourceType == FileSystemEntityType.link) {
        return _failure('cp: 拒绝复制符号链接：$source');
      }

      String targetPath = destinationPath;
      final FileSystemEntityType destinationType = FileSystemEntity.typeSync(
        destinationPath,
        followLinks: false,
      );
      if (destinationType == FileSystemEntityType.link) {
        return _failure('cp: 拒绝写入符号链接目标：$destination');
      }
      if (destinationType == FileSystemEntityType.directory) {
        targetPath = p.join(destinationPath, p.basename(sourcePath));
      }
      if (!_inside(canonicalRoot, targetPath)) {
        return _failure('cp: 目标路径越界被拒绝');
      }

      int files = 0;
      int directories = 0;
      int bytes = 0;
      if (sourceType == FileSystemEntityType.directory) {
        final String canonicalSource = Directory(
          sourcePath,
        ).resolveSymbolicLinksSync();
        if (!_inside(canonicalRoot, canonicalSource)) {
          return _failure('cp: 源目录解析后越界');
        }
        if (targetPath == canonicalSource ||
            p.isWithin(canonicalSource, targetPath)) {
          return _failure('cp: 不能把目录复制到自身或其子目录');
        }
      }

      final Directory targetParent = Directory(p.dirname(targetPath));
      if (!targetParent.existsSync()) {
        await targetParent.create(recursive: true);
      }
      final String canonicalParent = targetParent.resolveSymbolicLinksSync();
      if (!_inside(canonicalRoot, canonicalParent)) {
        return _failure('cp: 目标父目录解析后越界');
      }

      if (sourceType == FileSystemEntityType.directory) {
        final FileSystemEntityType existingTarget = FileSystemEntity.typeSync(
          targetPath,
          followLinks: false,
        );
        if (existingTarget == FileSystemEntityType.link) {
          return _failure('cp: 拒绝写入符号链接目标：$targetPath');
        }
        if (existingTarget != FileSystemEntityType.notFound) {
          return _failure('cp: 目标已存在，目录复制拒绝覆盖：$targetPath');
        }
        await Directory(targetPath).create(recursive: true);
        directories++;
        await for (final FileSystemEntity entity
            in Directory(sourcePath).list(
              recursive: true,
              followLinks: false,
            )) {
          final String relative = p.relative(entity.path, from: sourcePath);
          final String output = p.join(targetPath, relative);
          if (entity is Link) {
            return _failure('cp: 源目录包含符号链接，已拒绝：${entity.path}');
          }
          if (entity is Directory) {
            await Directory(output).create(recursive: true);
            directories++;
          } else if (entity is File) {
            await Directory(p.dirname(output)).create(recursive: true);
            await entity.copy(output);
            files++;
            bytes += await entity.length();
          }
        }
      } else if (sourceType == FileSystemEntityType.file) {
        if (targetPath == sourcePath) {
          return _failure('cp: 源和目标相同');
        }
        final File sourceFile = File(sourcePath);
        final String canonicalSource = sourceFile.resolveSymbolicLinksSync();
        if (!_inside(canonicalRoot, canonicalSource)) {
          return _failure('cp: 源文件解析后越界');
        }
        await sourceFile.copy(targetPath);
        files = 1;
        bytes = await File(targetPath).length();
      } else {
        return _failure('cp: 不支持的文件类型：$source');
      }

      return <String, dynamic>{
        'ok': true,
        'source': sourcePath,
        'target': targetPath,
        'files': files,
        'directories': directories,
        'bytes': bytes,
      };
    } on FileSystemException catch (e) {
      return _failure('cp: ${e.message}${e.path == null ? '' : ': ${e.path}'}');
    } on Object catch (e) {
      return _failure('cp: $e');
    }
  }

  static bool _inside(String root, String path) {
    final String normalizedRoot = p.normalize(p.absolute(root));
    final String normalizedPath = p.normalize(p.absolute(path));
    return normalizedPath == normalizedRoot ||
        p.isWithin(normalizedRoot, normalizedPath);
  }

  static Map<String, dynamic> _failure(String error) => <String, dynamic>{
    'ok': false,
    'error': error,
  };
}
