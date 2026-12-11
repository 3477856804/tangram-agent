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

  test('沙箱推理默认单线程且支持显式覆盖', () {
    for (final bad in ['0', '-2', 'abc', '1.5', '2147483648']) {
      expect(ProotSandbox.sandboxThreads({'TANGRAM_SANDBOX_THREADS': bad}, 4), '1');
    }
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 8), '1');
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 1), '1');
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 2), '1');
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 64), '1');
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
      '1',
    );
    expect(
      ProotSandbox.sandboxThreads(<String, String>{
        'TANGRAM_SANDBOX_THREADS': '1',
      }, 2),
      '1',
    );
  });

  test('训练线程与推理线程分开，2 核不再过度并行', () {
    expect(ProotSandbox.trainingThreads(<String, String>{}, 2), '1');
    expect(ProotSandbox.trainingThreads(<String, String>{}, 5), '3');
    expect(ProotSandbox.trainingThreads(<String, String>{}, 64), '4');
    expect(
      ProotSandbox.trainingThreads(<String, String>{
        'TANGRAM_SANDBOX_TRAIN_THREADS': '2',
      }, 8),
      '2',
    );
    expect(ProotSandbox.sandboxThreads(<String, String>{}, 2), '1');
  });

  test('依赖缓存落到持久工作区且可跨 rootfs 重建复用', () {
    final env = ProotSandbox.cacheEnvironment('/workspace/cache/');
    expect(env['PIP_CACHE_DIR'], '/workspace/cache/pip');
    expect(env['UV_CACHE_DIR'], '/workspace/cache/uv');
    expect(env['npm_config_cache'], '/workspace/cache/npm');
    expect(env['CCACHE_DIR'], '/workspace/cache/ccache');
    expect(env.containsKey('CMAKE_CXX_COMPILER_LAUNCHER'), isFalse);
    final availableButOff = ProotSandbox.cacheEnvironment(
      '/workspace/cache',
      ccacheAvailable: true,
    );
    expect(availableButOff.containsKey('CMAKE_C_COMPILER_LAUNCHER'), isFalse);
    final withCcache = ProotSandbox.cacheEnvironment(
      '/workspace/cache',
      ccacheAvailable: true,
      ccacheEnabled: true,
    );
    expect(withCcache['CMAKE_C_COMPILER_LAUNCHER'], 'ccache');
    expect(withCcache['CMAKE_CXX_COMPILER_LAUNCHER'], 'ccache');
  });

  test('proot -l 按真实帮助信息探测，兼容桌面 5.1', () {
    expect(
      ProotSandbox.link2symlinkSupportedInHelp(
        '  -l, --link2symlink\tEnable link2symlink',
      ),
      isTrue,
    );
    expect(
      ProotSandbox.link2symlinkSupportedInHelp(
        '  -0, --root-id\n  -i, --change-id\n  -R *path*\n  -S *path*',
      ),
      isFalse,
    );
  });

  test('代理变量白名单转发，不泄露其他宿主环境变量', () {
    final env = ProotSandbox.proxyEnvironment(<String, String>{
      'HTTPS_PROXY': 'http://proxy.example:8080',
      'NO_PROXY': 'localhost,127.0.0.1',
      'GITEE_TOKEN': 'must-not-pass',
      'PATH': '/host/private/bin',
      'https_proxy': '',
    });
    expect(env['HTTPS_PROXY'], 'http://proxy.example:8080');
    expect(env['NO_PROXY'], 'localhost,127.0.0.1');
    expect(env.containsKey('GITEE_TOKEN'), isFalse);
    expect(env.containsKey('PATH'), isFalse);
    expect(env.containsKey('https_proxy'), isFalse);
  });

  test('额外数据挂载逐项生成 -b，不会被 proot 当成命令', () {
    expect(
      ProotSandbox.extraBindArgs(<String>[
        '/tmp/data:/mnt/tga-data',
        '',
        '/tmp/cache:/mnt/cache',
      ]),
      <String>[
        '-b', '/tmp/data:/mnt/tga-data',
        '-b', '/tmp/cache:/mnt/cache',
      ],
    );
  });

  test('Alpine apk 源默认走清华镜像并跟随版本', () {
    final l = ProotSandbox.alpineRepoLines('v3.20');
    expect(l.length, 2);
    expect(l[0], contains('mirrors.tuna.tsinghua.edu.cn/alpine/v3.20/main'));
    expect(l[1], contains('/community'));
    // 未读到版本时回退到 3.20，仍必须是可用镜像而非官方 dl-cdn。
    final fallback = ProotSandbox.alpineRepoLines(' ');
    expect(
      fallback.singleWhere((s) => s.contains('/main')),
      contains('v3.20/main'),
    );
    expect(fallback.any((s) => s.contains('dl-cdn')), isFalse);
  });

  test('发行版选项仍是 Ubuntu 默认 + Alpine 兼容', () {
    expect(ProotSandbox.normalizeProfile(null), ProotSandbox.kDefaultProfile);
    expect(ProotSandbox.normalizeProfile('alpine'), 'alpine');
    expect(ProotSandbox.normalizeProfile('unknown'), 'ubuntu');
    expect(
      ProotSandbox.rootfsMirrorsFor('alpine').length,
      greaterThanOrEqualTo(1),
    );
    expect(
      ProotSandbox.rootfsMirrorsFor('ubuntu').length,
      greaterThanOrEqualTo(1),
    );
  });
}
