/// GGUF 权重预检（纯 Dart，不依赖 llamadart native）。
///
/// 除文件魔数外，还读取元数据与张量名，区分完整主模型、MTP/DFlash 草稿层、
/// mmproj 投影器和分片权重。下载中断或选错文件时，尽量在启动 llama.cpp 前
/// 给出可操作的原因，而不是把所有失败都笼统归因于“模型太大”。

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// 字节序列是否为合法 GGUF 文件头（'GGUF' = 47 47 55 46）。
bool isGgufMagic(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x47 &&
    bytes[1] == 0x47 &&
    bytes[2] == 0x55 &&
    bytes[3] == 0x46;

/// 读取文件头 4 字节校验 GGUF 魔数；返回 null 表示合法，否则返回可读错误。
Future<String?> checkGgufMagicFile(File f) async {
  try {
    final header = f.openSync(mode: FileMode.read);
    try {
      final magic = header.readSync(4);
      if (!isGgufMagic(magic)) {
        return '权重文件不是合法 GGUF（文件头不是 GGUF 魔数），'
            '通常是下载中断或下载到了错误页面，请删除后重新下载';
      }
    } finally {
      header.closeSync();
    }
  } on Object catch (e) {
    return '读取权重文件头失败：$e';
  }
  return null;
}

enum GgufFileRole { primary, draft, projector, continuation }

extension GgufFileRoleLabel on GgufFileRole {
  bool get canRunAlone =>
      this != GgufFileRole.draft &&
      this != GgufFileRole.projector &&
      this != GgufFileRole.continuation;

  String get roleLabel {
    switch (this) {
      case GgufFileRole.draft:
        return 'MTP/DFlash 辅助草稿 · 不可单独运行';
      case GgufFileRole.projector:
        return '多模态投影器 · 不可单独运行';
      case GgufFileRole.continuation:
        return '主模型后续分片 · 需从第 1 片启动';
      case GgufFileRole.primary:
        return '主模型文件';
    }
  }
}

class GgufPathInfo {
  const GgufPathInfo({
    required this.role,
    this.shardIndex = 0,
    this.shardCount = 0,
  });

  final GgufFileRole role;

  /// 非分片文件为 0；分片文件从 1 开始。
  final int shardIndex;
  final int shardCount;

  bool get isSharded => shardCount > 0;
  bool get isFirstShard => shardIndex == 1;
  bool get canRunAlone =>
      role != GgufFileRole.draft &&
      role != GgufFileRole.projector &&
      role != GgufFileRole.continuation;

  String get roleLabel {
    switch (role) {
      case GgufFileRole.draft:
        return 'MTP/DFlash 辅助草稿 · 不可单独运行';
      case GgufFileRole.projector:
        return '多模态投影器 · 不可单独运行';
      case GgufFileRole.continuation:
        return '主模型分片 $shardIndex/$shardCount · 需全部下载';
      case GgufFileRole.primary:
        return isSharded
            ? '主模型分片 1/$shardCount · 需下载全部分片'
            : '完整主模型';
    }
  }
}

final RegExp _shardPattern = RegExp(
  r'^(.*)-(\d{5})-of-(\d{5})\.gguf$',
  caseSensitive: false,
);

/// 仅根据仓库路径/文件名分类，供在线文件列表在下载前提示。
/// 改名后的辅助权重仍需由 [inspectGgufFile] 做内容级识别。
GgufPathInfo classifyGgufPath(String path) {
  final String normalized = path.replaceAll('\\', '/');
  final String lower = normalized.toLowerCase();
  final String base = lower.split('/').last;
  if (base.contains('mmproj')) {
    return const GgufPathInfo(role: GgufFileRole.projector);
  }
  final RegExpMatch? shard = _shardPattern.firstMatch(base);
  final int shardIndex = shard == null ? 0 : int.parse(shard.group(2)!);
  final int shardCount = shard == null ? 0 : int.parse(shard.group(3)!);
  // mtp 目录段只对仓库相对路径生效；本地绝对路径中名为 mtp 的文件夹
  // 是用户自己的目录组织，不能据此把主模型判成草稿。
  final bool isAbsolutePath =
      normalized.startsWith('/') ||
      RegExp(r'^[a-zA-Z]:/').hasMatch(normalized);
  final bool inDraftDirectory =
      !isAbsolutePath &&
      normalized
          .split('/')
          .any((String part) => part.toLowerCase() == 'mtp');
  final bool draftName = RegExp(
    r'(^|[-_.])(mtp|dflash)([-_.]|$)',
  ).hasMatch(base);
  if (inDraftDirectory || draftName) {
    return GgufPathInfo(
      role: GgufFileRole.draft,
      shardIndex: shardIndex,
      shardCount: shardCount,
    );
  }
  // 编号不合法（0 号、超总数、总数为 0）同样不可单独运行。
  if (shard != null && (shardIndex != 1 || shardCount < 1)) {
    return GgufPathInfo(
      role: GgufFileRole.continuation,
      shardIndex: shardIndex,
      shardCount: shardCount,
    );
  }
  return GgufPathInfo(
    role: GgufFileRole.primary,
    shardIndex: shardIndex,
    shardCount: shardCount,
  );
}

class GgufInspection {
  const GgufInspection({
    required this.version,
    required this.tensorCount,
    required this.metadataCount,
    required this.architecture,
    required this.name,
    required this.blockCount,
    required this.nextnPredictLayers,
    required this.tensorNames,
  });

  final int version;
  final int tensorCount;
  final int metadataCount;
  final String architecture;
  final String name;
  final int blockCount;
  final int nextnPredictLayers;

  /// 仅当张量数不超过 128 时读取；大模型不需要枚举全部张量即可排除草稿。
  final List<String> tensorNames;

  bool get hasNextnTensor => tensorNames.any(
    (String n) => n.contains('nextn.') || n.contains('.nextn_'),
  );
}

/// 读取 GGUF v2/v3 的元数据和少量张量名。大数组只跳过、不分配内存。
Future<GgufInspection> inspectGgufFile(File file) async {
  final _GgufReader reader = await _GgufReader.open(file);
  try {
    if (reader.u32() != 0x46554747) {
      throw const FormatException('不是 GGUF 文件');
    }
    final int version = reader.u32();
    final int tensorCount = reader.u64();
    final int metadataCount = reader.u64();
    String architecture = '';
    String name = '';
    int blockCount = 0;
    int nextnPredictLayers = 0;

    for (int i = 0; i < metadataCount; i++) {
      final String key = reader.string(maxLength: 4096);
      final int type = reader.u32();
      final bool selected =
          key == 'general.architecture' ||
          key == 'general.name' ||
          key.endsWith('.block_count') ||
          key.endsWith('.nextn_predict_layers');
      final Object? value = reader.readValue(type, decodeScalar: selected);
      if (value is! num && value is! String) continue;
      if (key == 'general.architecture' && value is String) {
        architecture = value;
      } else if (key == 'general.name' && value is String) {
        name = value;
      } else if (key.endsWith('.block_count') && value is num) {
        blockCount = value.toInt();
      } else if (key.endsWith('.nextn_predict_layers') && value is num) {
        nextnPredictLayers = value.toInt();
      }
    }

    final List<String> names = <String>[];
    if (tensorCount > 0 && tensorCount <= 128) {
      for (int i = 0; i < tensorCount; i++) {
        names.add(reader.string(maxLength: 1024));
        final int dimensions = reader.u32();
        reader.skip(dimensions * 8);
        reader.u32(); // tensor type
        reader.u64(); // data offset
      }
    }
    return GgufInspection(
      version: version,
      tensorCount: tensorCount,
      metadataCount: metadataCount,
      architecture: architecture,
      name: name,
      blockCount: blockCount,
      nextnPredictLayers: nextnPredictLayers,
      tensorNames: names,
    );
  } finally {
    reader.close();
  }
}

/// 加载主模型前的完整预检。返回 null 表示可以交给 llama.cpp；
/// 返回非空字符串时应直接展示给用户，不再进行无意义的 batch 降级。
Future<String?> validateMainGguf(File file) async {
  final String? magicError = await checkGgufMagicFile(file);
  if (magicError != null) return magicError;

  final GgufPathInfo pathInfo = classifyGgufPath(file.path);
  final String originalName = file.path
      .replaceAll('\\', '/')
      .split('/')
      .last;
  final RegExpMatch? match = _shardPattern.firstMatch(originalName);
  if (match != null) {
    final int index = int.parse(match.group(2)!);
    final int count = int.parse(match.group(3)!);
    if (index < 1 || count < 1 || index > count) {
      return '分片编号不合法（$index/$count），请核对文件名应为 '
          '-00001-of-XXXXX.gguf 形式，并确认全部分片已下载到同一目录。';
    }
  }
  if (pathInfo.role == GgufFileRole.projector) {
    return '这是 mmproj 多模态投影器，不是独立的聊天主模型。'
        '请下载同仓库的主 GGUF；需要看图时再把 mmproj 放在主模型同一目录。';
  }
  if (pathInfo.role == GgufFileRole.continuation) {
    return '当前选择的是主模型的第 ${pathInfo.shardIndex}/'
        '${pathInfo.shardCount} 个分片，不能从中间分片启动。'
        '请选择 -00001-of-${pathInfo.shardCount.toString().padLeft(5, '0')}.gguf，'
        '并确认全部 ${pathInfo.shardCount} 个分片已下载到同一目录。';
  }

  if (match != null) {
    final String prefix = match.group(1)!;
    final int count = int.parse(match.group(3)!);
    final Directory dir = file.parent;
    final List<File> siblings;
    try {
      siblings = dir.listSync().whereType<File>().toList();
    } on Object catch (e) {
      return '读取分片目录失败，无法核对 $count 个分片是否齐全：$e。'
          '请确认分片目录可读，并把全部 $count 个分片放在同一目录后再运行。';
    }
    final Map<String, File> lowerNames = <String, File>{
      for (final File f in siblings)
        f.path.replaceAll('\\', '/').split('/').last.toLowerCase(): f,
    };
    final List<String> missing = <String>[];
    for (int i = 1; i <= count; i++) {
      final String name =
          '$prefix-${i.toString().padLeft(5, '0')}-of-'
          '${count.toString().padLeft(5, '0')}.gguf';
      final File? part = lowerNames[name.toLowerCase()];
      if (part == null || !part.existsSync() || part.lengthSync() == 0) {
        missing.add(name);
      }
    }
    if (missing.isNotEmpty) {
      final String shown = missing.take(3).join('、');
      return '这是 $count 分片主模型的第 1 片，但分片不完整：'
          '缺少或为空 $shown${missing.length > 3 ? ' 等 ${missing.length} 个文件' : ''}。'
          '请把所有分片下载到同一目录后再运行，不能只加载第 1 片。';
    }
  }

  GgufInspection info;
  try {
    info = await inspectGgufFile(file);
  } on Object catch (e) {
    return 'GGUF 元数据读取失败，文件可能已截断或损坏：$e。'
        '请重新下载并核对文件大小/SHA-256；不要继续调整 batch 或上下文。';
  }

  if (info.version != 2 && info.version != 3) {
    return 'GGUF 版本 v${info.version} 不受支持（仅 v2/v3），'
        '请换用当前运行时支持的权重。';
  }
  if (info.tensorCount <= 0) {
    return 'GGUF 张量数为 ${info.tensorCount}，文件为空壳或已损坏，请重新下载。';
  }
  if (info.metadataCount < 0) {
    return 'GGUF 元数据数为 ${info.metadataCount}，文件已损坏，请重新下载。';
  }
  if (info.architecture.isEmpty) {
    return '缺少 general.architecture 元数据，文件可能已损坏，请重新下载。';
  }
  if (info.architecture == 'clip') {
    return '这是 mmproj 多模态投影器，不是独立的聊天主模型。'
        '请下载同仓库的主 GGUF；需要看图时再把 mmproj 放在主模型同一目录。';
  }

  // 路径已经明确是 MTP/DFlash 时直接拦截；改名文件则用张量结构复核。
  // 完整主模型即使带 nextn 层，张量数通常远超 128，不会因此被误判。
  bool contentDraft = false;
  if (info.tensorCount > 0 && info.tensorCount <= 128) {
    final bool onlySingleBlock =
        info.blockCount > 1 &&
        info.tensorNames.isNotEmpty &&
        info.tensorNames.every(
          (String n) =>
              n == 'output.weight' ||
              n == 'output_norm.weight' ||
              n == 'token_embd.weight' ||
              n == 'rope_freqs.weight' ||
              n.startsWith('blk.${info.blockCount - 1}.'),
        );
    contentDraft =
        (info.hasNextnTensor || info.nextnPredictLayers > 0) &&
        onlySingleBlock;
  }
  if (pathInfo.role == GgufFileRole.draft || contentDraft) {
    return '这是 MTP/DFlash 辅助草稿权重'
        '（架构 ${info.architecture.isEmpty ? '未知' : info.architecture}，'
        '${info.tensorCount} 个张量），不是完整主模型，不能单独聊天。'
        '请下载仓库根目录或量化目录中的主 GGUF；'
        '若主文件名带 -00001-of-00002，还需下载全部分片。';
  }
  return null;
}

/// 设备内存不足时提前给出的提示。只在权重文件本身超过可见总内存时阻止
/// 长时间反复加载；不根据“可用内存较少”武断阻止 mmap 可尝试的模型。
String? oversizedModelError({
  required int modelBytes,
  required int? totalMemoryBytes,
}) {
  if (totalMemoryBytes == null || totalMemoryBytes <= 0) return null;
  if (modelBytes <= totalMemoryBytes) return null;
  return '权重文件 ${_humanBytes(modelBytes)} 超过设备/沙箱可见内存 '
      '${_humanBytes(totalMemoryBytes)}，无法可靠加载。'
      '请选择更小的量化模型（或把大模型放到电脑端运行），'
      '不要只降低 batch/上下文；那不能消除权重本身的内存占用。';
}

String _humanBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
  return '$bytes B';
}

class _GgufReader {
  _GgufReader(this.file, this.length);

  static const int _bufferSize = 1024 * 1024;
  final RandomAccessFile file;
  final int length;
  final ByteData _scratch = ByteData(8);
  Uint8List _buffer = Uint8List(0);
  int _bufferOffset = 0;
  int _filePosition = 0;
  int position = 0;

  static Future<_GgufReader> open(File file) async {
    final RandomAccessFile raf = await file.open(mode: FileMode.read);
    return _GgufReader(raf, await raf.length());
  }

  void close() => file.closeSync();

  void _ensure(int bytes) {
    if (bytes < 0 || position + bytes > length) {
      throw FormatException('GGUF 内容在偏移 $position 处截断');
    }
  }

  void _refill() {
    _buffer = file.readSync(_bufferSize);
    _filePosition += _buffer.length;
    _bufferOffset = 0;
    if (_buffer.isEmpty) {
      throw FormatException('GGUF 读取在偏移 $position 处提前结束');
    }
  }

  Uint8List read(int bytes) {
    _ensure(bytes);
    final Uint8List result = Uint8List(bytes);
    int written = 0;
    while (written < bytes) {
      if (_bufferOffset >= _buffer.length) _refill();
      final int available = _buffer.length - _bufferOffset;
      final int count = math.min(bytes - written, available);
      result.setRange(
        written,
        written + count,
        _buffer,
        _bufferOffset,
      );
      written += count;
      _bufferOffset += count;
    }
    position += bytes;
    return result;
  }

  void skip(int bytes) {
    _ensure(bytes);
    int remaining = bytes;
    while (remaining > 0) {
      final int available = _buffer.length - _bufferOffset;
      if (available > 0) {
        final int count = math.min(remaining, available);
        _bufferOffset += count;
        remaining -= count;
      } else if (remaining >= _bufferSize) {
        // 大数组直接调整文件位置，不为 tokenizer 每个字符串分配/等待。
        file.setPositionSync(_filePosition + remaining);
        _filePosition += remaining;
        _buffer = Uint8List(0);
        _bufferOffset = 0;
        remaining = 0;
      } else {
        _refill();
      }
    }
    position += bytes;
  }

  int u32() {
    final Uint8List bytes = read(4);
    _scratch.buffer.asUint8List().setRange(0, 4, bytes);
    return _scratch.getUint32(0, Endian.little);
  }

  int u64() {
    final Uint8List bytes = read(8);
    _scratch.buffer.asUint8List().setRange(0, 8, bytes);
    return _scratch.getUint64(0, Endian.little);
  }

  String string({int maxLength = 1024 * 1024}) {
    final int count = u64();
    if (count > length - position) {
      throw const FormatException('GGUF 字符串长度越界');
    }
    if (count > maxLength) {
      skip(count);
      return '';
    }
    return utf8.decode(read(count), allowMalformed: true);
  }

  Object? readValue(int type, {required bool decodeScalar}) {
    const Map<int, int> sizes = <int, int>{
      0: 1,
      1: 1,
      2: 2,
      3: 2,
      4: 4,
      5: 4,
      6: 4,
      7: 1,
      10: 8,
      11: 8,
      12: 8,
    };
    if (type == 8) {
      return string(maxLength: decodeScalar ? 1024 * 1024 : 0);
    }
    if (type == 9) {
      final int elementType = u32();
      final int count = u64();
      if (elementType == 8) {
        // 字符串数组仍需逐项读取长度以跳过内容，但不再做异步文件 I/O。
        for (int i = 0; i < count; i++) {
          string(maxLength: 0);
        }
        return null;
      }
      final int? size = sizes[elementType];
      if (size == null) {
        throw FormatException('GGUF 数组元素类型未知：$elementType');
      }
      skip(count * size);
      return null;
    }
    final int? size = sizes[type];
    if (size == null) {
      throw FormatException('GGUF 元数据类型未知：$type');
    }
    if (!decodeScalar) {
      skip(size);
      return null;
    }
    final Uint8List bytes = read(size);
    final ByteData data = ByteData.sublistView(bytes);
    switch (type) {
      case 0:
        return data.getUint8(0);
      case 1:
        return data.getInt8(0);
      case 2:
        return data.getUint16(0, Endian.little);
      case 3:
        return data.getInt16(0, Endian.little);
      case 4:
        return data.getUint32(0, Endian.little);
      case 5:
        return data.getInt32(0, Endian.little);
      case 6:
        return data.getFloat32(0, Endian.little);
      case 7:
        return data.getUint8(0) != 0;
      case 10:
        return data.getUint64(0, Endian.little);
      case 11:
        return data.getInt64(0, Endian.little);
      case 12:
        return data.getFloat64(0, Endian.little);
    }
    return null;
  }
}
