import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/download_race_core.dart' as race;

void main() {
  group('下载竞速核心：镜像推导', () {
    test('HuggingFace 主 URL 推导出 hf-mirror 镜像，路径与查询不变', () {
      const String url =
          'https://huggingface.co/org/model/resolve/main/m.gguf?download=true';
      final List<String> mirrors = race.deriveMirrors(url);
      expect(mirrors, hasLength(1));
      expect(mirrors.first, contains('hf-mirror.com'));
      expect(mirrors.first, contains('/org/model/resolve/main/m.gguf'));
      expect(mirrors.first, contains('download=true'));
    });

    test('hf-mirror 主 URL 反向推导官方域名', () {
      const String url = 'https://hf-mirror.com/org/model/resolve/main/m.gguf';
      expect(race.deriveMirrors(url).single, contains('huggingface.co'));
    });

    test('ModelScope www 变体互为镜像', () {
      const String url =
          'https://www.modelscope.cn/models/mp/resolve/master/f.gguf';
      final String mirror = race.deriveMirrors(url).single;
      expect(mirror, contains('modelscope.cn/models/mp/resolve/master/f.gguf'));
      expect(mirror.startsWith('https://www.'), isFalse);
    });

    test('非模型托管域名与非法 URL 不推导镜像', () {
      expect(race.deriveMirrors('https://example.com/a.gguf'), isEmpty);
      expect(race.deriveMirrors('not a url'), isEmpty);
    });
  });

  group('下载竞速核心：按速度加权分片', () {
    test('单通道时所有分片落在同一通道', () {
      final List<int> assigned = race.assignSpeedIndices(<double>[100], 4);
      expect(assigned, hasLength(4));
      expect(assigned.every((int i) => i == 0), isTrue);
    });

    test('快通道获得更多分片，不可达通道不参与分配', () {
      final List<int> assigned =
          race.assignSpeedIndices(<double>[900, 100, 0], 8);
      expect(assigned, hasLength(8));
      expect(assigned.where((int i) => i == 0).length,
          greaterThan(assigned.where((int i) => i == 1).length));
      expect(assigned.where((int i) => i == 2), isEmpty);
    });

    test('全部通道不可达时退回通道 0，保持兼容', () {
      final List<int> assigned = race.assignSpeedIndices(<double>[0, 0], 4);
      expect(assigned, List<int>.filled(4, 0));
    });

    test('空通道列表与零分片返回空分配', () {
      expect(race.assignSpeedIndices(<double>[], 4), isEmpty);
      expect(race.assignSpeedIndices(<double>[100, 200], 0), isEmpty);
    });
  });
}
