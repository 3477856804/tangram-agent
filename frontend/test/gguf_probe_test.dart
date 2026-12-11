import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/gguf_probe.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tga_gguf_probe_');
  });
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('路径分类识别 MTP、mmproj 与分片用途', () {
    expect(
      classifyGgufPath('MTP/mtp-Qwen4-35B-A3B-Q5_K.gguf').role,
      GgufFileRole.draft,
    );
    expect(
      classifyGgufPath('dflash-Qwen4-Q4_K_M.gguf').role,
      GgufFileRole.draft,
    );
    expect(
      classifyGgufPath('mmproj-Qwen3-VL-F16.gguf').role,
      GgufFileRole.projector,
    );
    final GgufPathInfo second = classifyGgufPath(
      'Q8_0/Qwen4-00002-of-00002.gguf',
    );
    expect(second.role, GgufFileRole.continuation);
    expect(second.shardIndex, 2);
    expect(second.shardCount, 2);
    expect(second.canRunAlone, isFalse);
    expect(
      classifyGgufPath('Q8_0/Qwen4-00001-of-00002.gguf').canRunAlone,
      isTrue,
    );
  });

  test('真实 Qwen4 MTP 文件头被识别，改名也不能绕过', () async {
    const String source = String.fromEnvironment('TGA_TEST_MTP_HEAD');
    if (source.isEmpty || !File(source).existsSync()) {
      // 该 32 MiB 真实样本仅用于本机验证，不进入仓库。
      return;
    }
    final File file = File('${tmp.path}/renamed-main.gguf');
    await File(source).copy(file.path);
    final GgufInspection info = await inspectGgufFile(file);
    expect(info.architecture, 'qwen4exp');
    expect(info.tensorCount, 32);
    expect(info.blockCount, 41);
    expect(info.hasNextnTensor, isTrue);
    final String? error = await validateMainGguf(file);
    expect(error, contains('MTP/DFlash 辅助草稿'));
    expect(error, contains('不是完整主模型'));
  });

  test('合成普通主模型通过，带 nextn 的单层草稿被内容识别', () async {
    final File normal = File('${tmp.path}/Qwen2.5-0.5B.gguf');
    await normal.writeAsBytes(_gguf(<String, Object>{
      'general.architecture': 'qwen2',
      'qwen2.block_count': 24,
    }, <String>['token_embd.weight', 'output.weight', 'blk.0.attn_q.weight']));
    expect(await validateMainGguf(normal), isNull);

    final File draft = File('${tmp.path}/innocent-name.gguf');
    await draft.writeAsBytes(_gguf(<String, Object>{
      'general.architecture': 'qwen4exp',
      'qwen4exp.block_count': 41,
      'qwen4exp.nextn_predict_layers': 1,
    }, <String>[
      'token_embd.weight',
      'output.weight',
      'blk.40.attn_q.weight',
      'blk.40.nextn.eh_proj.weight',
    ]));
    expect(await validateMainGguf(draft), contains('MTP/DFlash'));
  });

  test('元数据截断明确报损坏，而不是交给引擎反复降参', () async {
    final File file = File('${tmp.path}/truncated.gguf');
    final List<int> bytes = _gguf(<String, Object>{
      'general.architecture': 'qwen2',
    }, <String>[]);
    await file.writeAsBytes(bytes.sublist(0, 20));
    expect(await validateMainGguf(file), contains('元数据读取失败'));
  });

  test('mmproj 和中间分片在加载前被拒绝', () async {
    final File projector = File('${tmp.path}/mmproj.gguf');
    await projector.writeAsBytes(_gguf(<String, Object>{}, <String>[]));
    expect(await validateMainGguf(projector), contains('投影器'));

    final File second = File('${tmp.path}/Model-00002-of-00002.gguf');
    await second.writeAsBytes(_gguf(<String, Object>{}, <String>[]));
    expect(await validateMainGguf(second), contains('第 2/2 个分片'));
  });

  test('首片缺少其他分片时拒绝并列出缺口', () async {
    final File first = File('${tmp.path}/Model-00001-of-00003.gguf');
    await first.writeAsBytes(_gguf(<String, Object>{}, <String>[]));
    final String? error = await validateMainGguf(first);
    expect(error, contains('分片不完整'));
    expect(error, contains('Model-00002-of-00003.gguf'));
    expect(error, contains('Model-00003-of-00003.gguf'));

    await File('${tmp.path}/Model-00002-of-00003.gguf').writeAsBytes(<int>[1]);
    await File('${tmp.path}/Model-00003-of-00003.gguf').writeAsBytes(<int>[1]);
    // 合成文件没有张量信息，但三个分片的存在性检查已通过；随后会因
    // 张量区为空而产生元数据/结构错误，不能误报“缺少分片”。
    final String? later = await validateMainGguf(first);
    expect(later, isNot(contains('缺少或为空')));
  });

  test('超过可见内存给出明确建议，未知内存不猜测', () {
    expect(
      oversizedModelError(modelBytes: 21 * 1024 * 1024 * 1024,
          totalMemoryBytes: 8 * 1024 * 1024 * 1024),
      contains('超过设备/沙箱可见内存'),
    );
    expect(
      oversizedModelError(modelBytes: 1024, totalMemoryBytes: null),
      isNull,
    );
    expect(
      oversizedModelError(modelBytes: 1024, totalMemoryBytes: 2048),
      isNull,
    );
  });
}

/// 仅写元数据和张量名；不需要真实权重数据即可测试预检。
List<int> _gguf(Map<String, Object> metadata, List<String> tensors) {
  final BytesBuilder out = BytesBuilder();
  void u32(int v) {
    final ByteData d = ByteData(4)..setUint32(0, v, Endian.little);
    out.add(d.buffer.asUint8List());
  }

  void u64(int v) {
    final ByteData d = ByteData(8)..setUint64(0, v, Endian.little);
    out.add(d.buffer.asUint8List());
  }

  void text(String s) {
    final List<int> bytes = utf8.encode(s);
    u64(bytes.length);
    out.add(bytes);
  }

  out.add(<int>[0x47, 0x47, 0x55, 0x46]);
  u32(3);
  u64(tensors.length);
  u64(metadata.length);
  for (final MapEntry<String, Object> e in metadata.entries) {
    text(e.key);
    final Object value = e.value;
    if (value is String) {
      u32(8);
      text(value);
    } else if (value is int) {
      u32(4);
      u32(value);
    }
  }
  for (final String name in tensors) {
    text(name);
    u32(1); // n_dims
    u64(1); // dim[0]
    u32(0); // F32
    u64(0); // offset
  }
  return out.takeBytes();
}
