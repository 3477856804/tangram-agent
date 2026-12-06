import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/proot_sandbox.dart';

/// 内置 Linux 环境的包源选择是纯函数：默认国内镜像加速，宿主可覆盖/关闭。
/// 这里直接跑真实函数，验证 apk/apt/pip/npm 安装时不会误用不可达源。
void main() {
  test('默认使用国内 PyPI 与 npm 镜像', () {
    final m = ProotSandbox.packageMirrors(<String, String>{});
    expect(m.pipIndex, 'https://pypi.tuna.tsinghua.edu.cn/simple');
    expect(m.npmRegistry, 'https://registry.npmmirror.com');
  });

  test('可显式覆盖镜像地址', () {
    final m = ProotSandbox.packageMirrors(<String, String>{
      'TANGRAM_SANDBOX_PIP_INDEX': ' https://mirror.example/simple ',
      'TANGRAM_SANDBOX_NPM_REGISTRY': 'https://npm.example',
    });
    expect(m.pipIndex, 'https://mirror.example/simple');
    expect(m.npmRegistry, 'https://npm.example');
  });

  test('NO_CN_MIRROR=1 恢复官方源', () {
    final m = ProotSandbox.packageMirrors(<String, String>{
      'TANGRAM_SANDBOX_NO_CN_MIRROR': '1',
    });
    expect(m.pipIndex, 'https://pypi.org/simple');
    expect(m.npmRegistry, 'https://registry.npmjs.org');
  });

  test('显式空串表示不注入变量', () {
    final m = ProotSandbox.packageMirrors(<String, String>{
      'TANGRAM_SANDBOX_PIP_INDEX': '',
      'TANGRAM_SANDBOX_NPM_REGISTRY': ' ',
    });
    expect(m.pipIndex, isEmpty);
    expect(m.npmRegistry, isEmpty);
  });

  test('沙箱推理线程数留一核且限制 1–8', () {
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 8), '7');
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 1), '1');
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 64), '8');
    expect(
      ProotSandbox.sandboxThreads(<String, String>{
        'TANGRAM_SANDBOX_THREADS': ' 3 ',
      }, 8),
      '3',
    );
    expect(
      ProotSandbox.sandboxThreads(<String, String>{
        'TANGRAM_SANDBOX_THREADS': ' ',
      }, 4),
      '3',
    );
  });

  test('Alpine apk 源默认走清华镜像并跟随版本', () {
    final l = ProotSandbox.alpineRepoLines('v3.20');
    expect(l.length, 2);
    expect(l[0], contains('mirrors.tuna.tsinghua.edu.cn/alpine/v3.20/main'));
    expect(l[1], contains('/community'));
    // 未读到版本时回退到 3.20，仍必须是可用镜像而非官方 dl-cdn。
    final fallback = ProotSandbox.alpineRepoLines(' ');
    expect(fallback.singleWhere((s) => s.contains('/main')),
        contains('v3.20/main'));
    expect(fallback.any((s) => s.contains('dl-cdn')), isFalse);
  });

  test('发行版选项仍是 Ubuntu 默认 + Alpine 兼容', () {
    expect(ProotSandbox.normalizeProfile(null), ProotSandbox.kDefaultProfile);
    expect(ProotSandbox.normalizeProfile('alpine'), 'alpine');
    expect(ProotSandbox.normalizeProfile('unknown'), 'ubuntu');
    expect(ProotSandbox.rootfsMirrorsFor('alpine').length,
        greaterThanOrEqualTo(1));
    expect(ProotSandbox.rootfsMirrorsFor('ubuntu').length,
        greaterThanOrEqualTo(1));
  });
}
