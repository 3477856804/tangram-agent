import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tangram/harness/core.dart';
import 'package:tangram/harness/plugin_kernel.dart';
import 'package:tangram/harness/skill_recorder.dart';
import 'package:tangram/harness/sun_run.dart';

typedef HostChat =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> p);
typedef HostShell =
    Future<Map<String, dynamic>> Function(String command, String cwd);
typedef HostCube =
    Future<Map<String, dynamic>> Function(
      String cube,
      Map<String, dynamic> args,
    );
typedef HostList = Future<List<Map<String, dynamic>>> Function();
typedef HostRecords = Future<List<Map<String, dynamic>>> Function(String key);
typedef HostInsert =
    Future<int> Function(String key, Map<String, dynamic> record);
typedef HostMcp = Future<Map<String, dynamic>> Function();
typedef HostIm = Map<String, dynamic> Function();
typedef HostPages = List<String> Function();
typedef HostSandboxWrite =
    Future<Map<String, dynamic>> Function(String guestPath, String content);
typedef HostReadJson = Future<Map<String, dynamic>> Function(String file);
typedef HostWriteJson = Future<void> Function(String file, Object? value);

class KernelHost {
  KernelHost({
    required this.tools,
    required this.chat,
    required this.shell,
    required this.cube,
    required this.skills,
    required this.mcpSync,
    required this.imStatus,
    required this.records,
    required this.insertRecord,
    required this.readJson,
    required this.writeJson,
    required this.writable,
    required this.dataDir,
    required this.uiPages,
    required this.sandboxEnvironment,

    this.sandboxWrite,
    this.sandboxDir,
  });

  final ToolRegistry tools;
  final HostChat chat;
  final HostShell shell;
  final HostCube cube;
  final HostList skills;
  final HostMcp mcpSync;
  final HostIm imStatus;
  final HostRecords records;
  final HostInsert insertRecord;
  final HostReadJson readJson;
  final HostWriteJson writeJson;
  final bool Function() writable;
  final String Function() dataDir;
  final HostPages uiPages;
  final Future<String> Function() sandboxEnvironment;

  final HostSandboxWrite? sandboxWrite;

  final String Function()? sandboxDir;
}

typedef PluginBuild = void Function(PluginContext ctx);

class _SeamDependencyMarker {
  const _SeamDependencyMarker(this.seam);
  final String seam;
}

class _CapabilityPlugin extends Plugin {
  _CapabilityPlugin({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.seam,
    required this.definition,
    required this.build,
    this.requires = const <String>[],
    this.consumers = const <String>[],
    this.caps = const <String>[],
  });

  @override
  final String id;
  @override
  final String name;
  @override
  final String version;
  @override
  final String description;
  final String seam;
  final String definition;
  final PluginBuild build;
  @override
  final List<String> requires;
  final List<String> consumers;

  @override
  final List<String> caps;

  @override
  List<String> get providesSeams => <String>[seam];

  @override
  Future<void> apply(PluginContext ctx) async {
    ctx.seam(seam, definition);
    ctx.provideService(seam, _SeamDependencyMarker(seam));
    build(ctx);
    for (final String c in consumers) {
      ctx.consumeSeam(seam, c);
    }
  }
}

Future<Map<String, dynamic>> _unknown(String method) async => <String, dynamic>{
  'ok': false,
  'error': '未知方法：$method',
};

void _migrateSkillLibrary(KernelHost host) {
  try {
    final String Function()? dirFn = host.sandboxDir;
    if (dirFn == null) return;
    final File dst = File('${dirFn()}/skills/skills.json');
    if (dst.existsSync()) return;
    final File src = File('${host.dataDir()}/skills/skills.json');
    if (!src.existsSync()) return;
    dst.parent.createSync(recursive: true);
    src.copySync(dst.path);
  } on Object {}
}

class _MemoryStore {
  final Map<String, Map<String, dynamic>> _docs =
      <String, Map<String, dynamic>>{};
  final Map<String, List<Map<String, dynamic>>> _records =
      <String, List<Map<String, dynamic>>>{};
  int _nextId = 1;

  Future<Map<String, dynamic>> invoke(
    String method,
    Map<String, dynamic> args,
  ) async {
    switch (method) {
      case 'read_json':
        final String file = (args['file'] ?? '').toString();
        return <String, dynamic>{
          'ok': true,
          'data': Map<String, dynamic>.from(_docs[file] ?? <String, dynamic>{}),
        };
      case 'write_json':
        final String file = (args['file'] ?? '').toString();
        final Object? value = args['value'];
        _docs[file] = value is Map
            ? Map<String, dynamic>.from(value)
            : <String, dynamic>{};
        return <String, dynamic>{'ok': true};
      case 'records':
        final String key = (args['key'] ?? '').toString();
        return <String, dynamic>{
          'ok': true,
          'records': List<Map<String, dynamic>>.of(
            _records[key] ?? <Map<String, dynamic>>[],
          ),
        };
      case 'insert':
        final String key = (args['key'] ?? '').toString();
        final Map<String, dynamic> record = args['record'] is Map
            ? Map<String, dynamic>.from(args['record'] as Map)
            : <String, dynamic>{};
        final int id = _nextId++;
        _records.putIfAbsent(key, () => <Map<String, dynamic>>[]).add(
          <String, dynamic>{'id': id, ...record},
        );
        return <String, dynamic>{'ok': true, 'id': id};
      case 'status':
        return <String, dynamic>{
          'ok': true,
          'provider': 'in-memory',
          'docs': _docs.length,
          'record_collections': _records.length,
          'note': '进程内存，重启即失；绝不冒充磁盘持久化',
        };
      default:
        return _unknown(method);
    }
  }
}

class BuiltinPlugins {
  BuiltinPlugins._();

  static const String v = '1.0.0';

  static List<Plugin> build(KernelHost host) {
    final _MemoryStore mem = _MemoryStore();
    return <Plugin>[
      _CapabilityPlugin(
        id: 'core.storage',
        name: '持久化存储',
        version: v,
        description: '真实磁盘 JSON 原子写 / 记录集合；可切到内存实现',
        seam: 'core/storage',
        definition: '读写具名 JSON 文档与记录集合（原子写、可恢复）',
        consumers: const <String>['session', 'trajectory', 'scheduler'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/storage',
            'harness-store',
            'App 私有目录真实磁盘存储',
            (String method, Map<String, dynamic> args) async {
              switch (method) {
                case 'read_json':
                  final Map<String, dynamic> data = await host.readJson(
                    (args['file'] ?? '').toString(),
                  );
                  return <String, dynamic>{'ok': true, 'data': data};
                case 'write_json':
                  await host.writeJson(
                    (args['file'] ?? '').toString(),
                    args['value'],
                  );
                  return <String, dynamic>{'ok': true};
                case 'records':
                  return <String, dynamic>{
                    'ok': true,
                    'records': await host.records(
                      (args['key'] ?? '').toString(),
                    ),
                  };
                case 'insert':
                  final String key = (args['key'] ?? '').toString();
                  final Map<String, dynamic> record = args['record'] is Map
                      ? Map<String, dynamic>.from(args['record'] as Map)
                      : <String, dynamic>{};
                  return <String, dynamic>{
                    'ok': true,
                    'id': await host.insertRecord(key, record),
                  };
                case 'status':
                  return <String, dynamic>{
                    'ok': true,
                    'provider': 'harness-store',
                    'writable': host.writable(),
                    'data_dir': host.dataDir(),
                  };
                default:
                  return _unknown(method);
              }
            },
          );

          ctx.provideSeamProvider(
            'core/storage',
            'in-memory',
            '进程内存实现（creator/测试，重启即失，如实标注）',
            mem.invoke,
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.tools',
        name: '工具注册表',
        version: v,
        description: '三段式 lookup→validate→execute；含 PTC 批量组合调用',
        seam: 'core/tools',
        definition: '工具注册 / 查重 / 参数校验 / 执行 / 程序化批量调用',
        requires: const <String>['core/storage'],
        consumers: const <String>['agent-loop', 'shell', 'ptc'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/tools',
            'tool-registry',
            '真实 ToolRegistry（11 内置 + MCP 动态挂载）',
            (String method, Map<String, dynamic> args) async {
              switch (method) {
                case 'list':
                  return <String, dynamic>{
                    'ok': true,
                    'tools': host.tools.names,
                  };
                case 'describe':
                  return <String, dynamic>{
                    'ok': true,
                    'tools': host.tools.describe(),
                  };
                case 'count':
                  return <String, dynamic>{
                    'ok': true,
                    'count': host.tools.length,
                  };
                case 'run':
                  final ToolResult r = await host.tools.run(
                    (args['name'] ?? '').toString(),
                    args['arguments'] is Map
                        ? Map<String, dynamic>.from(args['arguments'] as Map)
                        : <String, dynamic>{},
                  );
                  return <String, dynamic>{'ok': r.ok, ...r.toJson()};
                case 'ptc_batch':
                  final List<dynamic> calls = args['calls'] is List
                      ? args['calls'] as List
                      : <dynamic>[];
                  final List<Map<String, dynamic>> results =
                      <Map<String, dynamic>>[];
                  for (final dynamic c in calls) {
                    if (c is! Map) continue;
                    final ToolResult r = await host.tools.run(
                      (c['name'] ?? '').toString(),
                      c['arguments'] is Map
                          ? Map<String, dynamic>.from(c['arguments'] as Map)
                          : <String, dynamic>{},
                    );
                    results.add(<String, dynamic>{
                      'name': (c['name'] ?? '').toString(),
                      ...r.toJson(),
                    });
                  }
                  return <String, dynamic>{
                    'ok': true,
                    'executed': results.length,
                    'results': results,
                  };
                default:
                  return _unknown(method);
              }
            },
          );

          ctx.registerTool(
            AgentTool(
              name: 'kernel.inspect',
              description: '查看当前插件内核的实时状态（挂载数/接缝/模式）',
              tier: ApprovalTier.read,
              execute: (Map<String, dynamic> a, CancelToken? t) async {
                final Map<String, dynamic> s = ctx.kernel.describe();
                return ToolResult.ok(jsonEncodeSafe(s));
              },
            ),
          );
          ctx.registerControlAction(
            'tools.ptc',
            (Map<String, dynamic> p) => ctx.kernel.invoke(
              'core/tools',
              'ptc_batch',
              <String, dynamic>{'calls': p['calls'] ?? <dynamic>[]},
            ),
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.session',
        name: '会话与轨迹日志',
        version: v,
        description: 'append-only 会话事件流：记录推理/工具/子Agent/上下文注入',
        seam: 'core/session',
        definition: '只追加的事件流，支持 replay / search / fork 同一份数据',
        requires: const <String>['core/storage'],
        consumers: const <String>['agent-loop', 'super-agent', 'trajectory'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/session',
            'append-only-log',
            '内核 append-only 事件流（真实落盘 jsonl）',
            (String method, Map<String, dynamic> args) async {
              switch (method) {
                case 'append':
                  ctx.kernel.emit('session.cell', <String, dynamic>{
                    'kind': (args['kind'] ?? 'context').toString(),
                    'text': (args['text'] ?? '').toString(),
                  });
                  return <String, dynamic>{
                    'ok': true,
                    'seq': ctx.kernel.eventSeq,
                  };
                case 'replay':
                  final List<KernelEvent> evs = await ctx.kernel.replay(
                    fromSeq: args['from_seq'] is num
                        ? (args['from_seq'] as num).toInt()
                        : null,
                  );
                  return <String, dynamic>{
                    'ok': true,
                    'events': evs.map((KernelEvent e) => e.toJson()).toList(),
                  };
                case 'search':
                  final List<KernelEvent> evs = await ctx.kernel.search(
                    (args['query'] ?? '').toString(),
                  );
                  return <String, dynamic>{
                    'ok': true,
                    'events': evs.map((KernelEvent e) => e.toJson()).toList(),
                  };
                case 'fork':
                  return <String, dynamic>{
                    'ok': true,
                    'fork_seq': await ctx.kernel.fork(
                      args['from_seq'] is num
                          ? (args['from_seq'] as num).toInt()
                          : 0,
                    ),
                  };
                default:
                  return _unknown(method);
              }
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.system-prompt',
        name: '系统提示词组装',
        version: v,
        description: '提示词按片段插件化：每段可挂可摘，compose 真实拼接',
        seam: 'core/system-prompt',
        definition: '由各插件贡献的提示词片段组装最终 system prompt',
        requires: const <String>['core/tools'],
        consumers: const <String>['agent-loop', 'model'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/system-prompt',
            'composed-sections',
            '片段化组装（可插拔）',
            (String method, Map<String, dynamic> args) async {
              if (method == 'compose') {
                return <String, dynamic>{
                  'ok': true,
                  'prompt': ctx.kernel.composeSystemPrompt(),
                };
              }
              return _unknown(method);
            },
          );

          ctx.registerPromptSection('kernel.capabilities', () {
            final int mounted = ctx.kernel.mountedCount;
            return '[运行内核] 当前为插件化 harness，已挂载 $mounted 个能力插件，'
                '运行模式 ${ctx.kernel.modeLabel}。'
                '能力通过接缝按需替换，工具调用经三段式校验执行。';
          });
        },
      ),

      _CapabilityPlugin(
        id: 'core.model',
        name: '模型推理',
        version: v,
        description: '云端 OpenAI 兼容 / 本地 GGUF / 内置 AgentLoop 三条真实分支',
        seam: 'core/model',
        definition: '接收对话参数，返回真实推理结果（失败如实上报，绝不假绿）',
        requires: const <String>['core/tools', 'core/system-prompt'],
        consumers: const <String>['agent-loop', 'super-agent', 'im'],
        build: (PluginContext ctx) {
          Future<Map<String, dynamic>> chat(
            Map<String, dynamic> args, {
            bool forceBuiltin = false,
          }) async {
            final Map<String, dynamic> p = <String, dynamic>{
              ...args,
              if (forceBuiltin) 'model_kind': 'builtin',
            };
            final Map<String, dynamic> r = await host.chat(p);
            ctx.kernel.emit('model.chat', <String, dynamic>{
              'engine': (r['engine'] ?? '').toString(),
              'ok': r['ok'] == true,
            });
            return r;
          }

          ctx.provideSeamProvider('core/model', 'auto', '真实自动分派（云端→本地→内置）', (
            String method,
            Map<String, dynamic> args,
          ) async {
            if (method == 'chat') return chat(args);
            if (method == 'describe') {
              return <String, dynamic>{
                'ok': true,
                'engines': <String>[
                  'remote-http',
                  'local-gguf',
                  'builtin-agent-loop',
                ],
                'note': '由 _chat 依据真实凭据/权重分派，缺凭据如实 remote-failed',
              };
            }
            return _unknown(method);
          });
          ctx.provideSeamProvider(
            'core/model',
            'builtin-loop',
            '强制内置 AgentLoop（真实工具/记忆/求值，无外部网络）',
            (String method, Map<String, dynamic> args) async {
              if (method == 'chat') return chat(args, forceBuiltin: true);
              if (method == 'describe') {
                return <String, dynamic>{
                  'ok': true,
                  'engine': 'builtin-agent-loop',
                };
              }
              return _unknown(method);
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.sandbox',
        name: '执行世界（沙箱）',
        version: v,
        description: 'real-shell 与 isolate-cube 两个真实 provider，切换全链路生效',
        seam: 'core/sandbox',
        definition: '命令/代码执行；本地 shell、SSH、proot、Isolate cube 分离',
        requires: const <String>['core/storage'],
        consumers: const <String>[
          'shell',
          'terminal',
          'code-task',
          'super-agent',
        ],

        caps: const <String>['sandbox:exec'],
        build: (PluginContext ctx) {
          final Map<String, dynamic> sandboxParams = <String, dynamic>{
            'env': <String, String>{},
            'timeout_ms': 0,
          };
          Map<String, String> currentEnv() {
            final Object? raw = sandboxParams['env'];
            if (raw is! Map) return <String, String>{};
            return raw.map(
              (dynamic k, dynamic v) =>
                  MapEntry<String, String>(k.toString(), v.toString()),
            );
          }

          String shellEnvPrefix() {
            final StringBuffer buf = StringBuffer();
            currentEnv().forEach((String k, String v) {
              if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(k)) return;
              final String safe = v.replaceAll(r"'", r"'\''");
              buf.write("export $k='$safe'; ");
            });
            return buf.toString();
          }

          Future<Map<String, dynamic>> withTimeout(
            Future<Map<String, dynamic>> Function() work,
          ) async {
            final Object? raw = sandboxParams['timeout_ms'];
            final int ms = raw is num ? raw.toInt() : 0;
            if (ms <= 0) return work();
            try {
              return await work().timeout(Duration(milliseconds: ms));
            } on TimeoutException {
              return <String, dynamic>{
                'ok': false,
                'error': '沙箱执行超时（$ms ms），如实终止等待',
                'timeout_ms': ms,
              };
            }
          }

          Map<String, dynamic> configureSandbox(Map<String, dynamic> args) {
            if (args['env'] is Map) {
              sandboxParams['env'] = Map<String, dynamic>.from(
                args['env'] as Map,
              );
            }
            if (args['timeout_ms'] is num) {
              final int ms = (args['timeout_ms'] as num).toInt();
              if (ms < 0) {
                return <String, dynamic>{
                  'ok': false,
                  'error': 'timeout_ms 不能为负',
                };
              }
              sandboxParams['timeout_ms'] = ms;
            }
            return <String, dynamic>{
              'ok': true,
              'params': Map<String, dynamic>.from(sandboxParams),
            };
          }

          Map<String, dynamic> sandboxConfig() => <String, dynamic>{
            'ok': true,
            'params': Map<String, dynamic>.from(sandboxParams),
          };

          ctx.provideSeamProvider(
            'core/sandbox',
            'real-shell',
            '系统 bash/sh（含 SSH/proot/内置解释器兜底，全部真实）',
            (String method, Map<String, dynamic> args) async {
              if (method == 'configure') return configureSandbox(args);
              if (method == 'config') return sandboxConfig();
              if (method == 'exec') {
                final String prefix = shellEnvPrefix();
                final String command = (args['command'] ?? '').toString();
                final String effective = prefix.isEmpty
                    ? command
                    : prefix + command;
                final Map<String, dynamic> r = await withTimeout(
                  () => host.shell(effective, (args['cwd'] ?? '.').toString()),
                );
                ctx.kernel.emit('sandbox.exec', <String, dynamic>{
                  'provider': 'real-shell',
                  'ok': r['ok'] == true,
                });
                return r;
              }
              if (method == 'describe') {
                return <String, dynamic>{
                  'ok': true,
                  'params': Map<String, dynamic>.from(sandboxParams),
                  'environment': await host.sandboxEnvironment(),
                  'chain': 'bash/sh → SSH → proot → 内置解释器（如实降级）',
                };
              }
              return _unknown(method);
            },
          );
          ctx.provideSeamProvider(
            'core/sandbox',
            'isolate-cube',
            '受限 Isolate + cube 能力契约（缺失能力即 REFUSE，5s 看门狗）',
            (String method, Map<String, dynamic> args) async {
              if (method == 'configure') return configureSandbox(args);
              if (method == 'config') return sandboxConfig();
              if (method == 'exec') {
                final Map<String, dynamic> cubeArgs = args['args'] is Map
                    ? Map<String, dynamic>.from(args['args'] as Map)
                    : <String, dynamic>{};
                final Map<String, String> env = currentEnv();
                if (env.isNotEmpty) cubeArgs['env'] = env;
                final Map<String, dynamic> r = await withTimeout(
                  () => host.cube(
                    (args['cube'] ?? 'eval_expression').toString(),
                    cubeArgs,
                  ),
                );
                ctx.kernel.emit('sandbox.exec', <String, dynamic>{
                  'provider': 'isolate-cube',
                  'ok': r['ok'] == true,
                });
                return r;
              }
              if (method == 'describe') {
                return <String, dynamic>{
                  'ok': true,
                  'params': Map<String, dynamic>.from(sandboxParams),
                  'chain':
                      'SandboxedShell → Isolate → CubeContract.capability 校验',
                };
              }
              return _unknown(method);
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.skills',
        name: '技能池',
        version: v,
        description: 'SKILL.md frontmatter 解析并注入提示词（对齐 Claude Code Skills）',
        seam: 'core/skills',
        definition: '列出/启停按需加载的技能指令包',
        requires: const <String>['core/storage'],
        consumers: const <String>['system-prompt', 'agent-loop'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/skills',
            'markdown-pool',
            '真实扫描 skills/*.md 并按启用状态注入',
            (String method, Map<String, dynamic> args) async {
              if (method == 'list') {
                return <String, dynamic>{
                  'ok': true,
                  'skills': await host.skills(),
                };
              }
              return _unknown(method);
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.recorded-skills',
        name: '录制技能',
        version: v,
        description: '把用户演示一次的操作录成 skill，挂进内核当插件用；回放仅 dry-run，不执行真实操作',
        seam: 'core/skills/recorded',
        definition: '录制/列出/重命名/删除录制 skill；回放只做校验与 dry-run 描述',
        requires: const <String>['core/storage'],
        consumers: const <String>['system-prompt', 'agent-loop'],
        build: (PluginContext ctx) {
          final SkillRecorder recorder = SkillRecorder();

          _migrateSkillLibrary(host);
          final SkillStore store = SkillStore(
            Directory('${(host.sandboxDir ?? host.dataDir)()}/skills'),
            saveViaProvider: host.sandboxWrite,
          );
          Future<Skill?> findSkill(String id) async => store.get(id);
          ctx.provideSeamProvider(
            'core/skills/recorded',
            'skill-recorder',
            '真实 SkillStore 落盘 + SkillRecorder 录制（dry-run 回放）',
            (String method, Map<String, dynamic> args) async {
              switch (method) {
                case 'start':
                  return recorder.startRecording(
                    (args['name'] ?? '').toString(),
                    description: (args['description'] ?? '').toString(),
                  );
                case 'record':
                  final Map<String, String> params = <String, String>{};
                  if (args['params'] is Map) {
                    (args['params'] as Map).forEach(
                      (dynamic k, dynamic v) =>
                          params[k.toString()] = v?.toString() ?? '',
                    );
                  }
                  return recorder.recordStep(
                    (args['action'] ?? '').toString(),
                    (args['target'] ?? '').toString(),
                    params: params,
                  );
                case 'stop':
                  final Map<String, dynamic> r = recorder.stopRecording();
                  if (r['ok'] == true) {
                    final Map<String, dynamic> saved = await store.put(
                      r['skill'] as Skill,
                    );
                    if (saved['ok'] != true) return saved;
                  }
                  return r;
                case 'cancel':
                  return recorder.cancelRecording();
                case 'list':
                  final List<Skill> skills = await store.list();
                  return <String, dynamic>{
                    'ok': true,
                    'skills': skills
                        .map((Skill s) => s.toPluginDescriptor())
                        .toList(),
                  };
                case 'get':
                  final Skill? s = await findSkill(
                    (args['id'] ?? '').toString(),
                  );
                  if (s == null) {
                    return <String, dynamic>{'ok': false, 'error': 'skill 不存在'};
                  }
                  return <String, dynamic>{'ok': true, 'skill': s.toJson()};
                case 'rename':
                  return await store.rename(
                    (args['id'] ?? '').toString(),
                    (args['name'] ?? '').toString(),
                  );
                case 'delete':
                  return await store.delete((args['id'] ?? '').toString());
                case 'replay':
                  final Skill? s = await findSkill(
                    (args['id'] ?? '').toString(),
                  );
                  if (s == null) {
                    return <String, dynamic>{'ok': false, 'error': 'skill 不存在'};
                  }
                  return SkillReplay.dryRun(s);
                case 'status':
                  return <String, dynamic>{
                    'ok': true,
                    'recording': recorder.isRecording,
                    'steps': recorder.currentStepCount,
                    'rejected': recorder.rejectedAudits.length,
                    'stored': (await store.list()).length,
                    if (store.lastWarning.isNotEmpty)
                      'warning': store.lastWarning,
                  };
                default:
                  return _unknown(method);
              }
            },
          );

          ctx.registerControlAction('skill.replay', (
            Map<String, dynamic> p,
          ) async {
            final Skill? s = await findSkill((p['id'] ?? '').toString());
            if (s == null) {
              return <String, dynamic>{'ok': false, 'error': 'skill 不存在'};
            }
            return SkillReplay.dryRun(s);
          });
        },
      ),

      _CapabilityPlugin(
        id: 'core.mcp',
        name: 'MCP 动态挂载',
        version: v,
        description: '可逆动态挂载：全量注销→重连→tools/list 注册（对齐 MCP 标准）',
        seam: 'core/mcp',
        definition: '同步 MCP 服务并注册远端工具',
        requires: const <String>['core/tools'],
        consumers: const <String>['agent-loop'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/mcp',
            'dynamic-mount',
            '真实 _mcpSync：connected/failed/skipped 如实上报',
            (String method, Map<String, dynamic> args) async {
              if (method == 'sync') return await host.mcpSync();
              if (method == 'describe') {
                return <String, dynamic>{
                  'ok': true,
                  'note': 'stdio 传输移动端无法 spawn 进程，如实 skipped',
                };
              }
              return _unknown(method);
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.agent-loop',
        name: 'Agent 循环驱动',
        version: v,
        description: '默认意图路由循环（可替换：对齐 dsh "loop 不是特权代码"）',
        seam: 'core/agent-loop',
        definition: '接收目标，驱动工具/推理回路，产出回复',
        requires: const <String>['core/model', 'core/tools', 'core/sandbox'],
        consumers: const <String>['chat', 'super-agent'],

        caps: const <String>['model:invoke', 'agent:run'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/agent-loop',
            'default-loop',
            '内置意图路由 + 真实工具求值 + 记忆检索',
            (String method, Map<String, dynamic> args) async {
              if (method == 'run') {
                return await ctx.kernel.invoke(
                  'core/model',
                  'chat',
                  <String, dynamic>{'text': (args['text'] ?? '').toString()},
                );
              }
              return _unknown(method);
            },
          );

          ctx.on('plugin.mounted', (KernelEvent e) {
            ctx.kernel.emit('agent-loop.observe', <String, dynamic>{
              'on': 'plugin.mounted',
              'seq': e.seq,
            });
          });
        },
      ),

      _CapabilityPlugin(
        id: 'core.trajectory',
        name: '工作轨迹',
        version: v,
        description: '真实工作轨迹落盘（work_traces）与 append-only 事件流双视图',
        seam: 'core/trajectory',
        definition: '按来源浏览、检索、回放任务轨迹',
        requires: const <String>['core/storage', 'core/session'],
        consumers: const <String>['chat', 'super-agent'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/trajectory',
            'work-traces',
            '真实 work_traces.json 记录 + 内核事件流',
            (String method, Map<String, dynamic> args) async {
              if (method == 'list') {
                return <String, dynamic>{
                  'ok': true,
                  'traces': await host.records('work_traces'),
                };
              }
              if (method == 'replay') {
                return await ctx.kernel.invoke('core/session', 'replay', args);
              }
              return _unknown(method);
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.scheduler',
        name: '调度与主动任务',
        version: v,
        description: 'proactive_rules 真实落盘 + 事件驱动触发',
        seam: 'core/scheduler',
        definition: '增删改查定时/主动任务规则',
        requires: const <String>['core/storage'],
        consumers: const <String>['super-agent'],

        caps: const <String>['scheduler:schedule'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/scheduler',
            'proactive-rules',
            '真实 proactive_rules 集合',
            (String method, Map<String, dynamic> args) async {
              if (method == 'list') {
                return <String, dynamic>{
                  'ok': true,
                  'rules': await host.records('proactive_rules'),
                };
              }
              if (method == 'add') {
                final int id = await host
                    .insertRecord('proactive_rules', <String, dynamic>{
                      'title': (args['title'] ?? '').toString(),
                      'enabled': 1,
                      'ts': DateTime.now().millisecondsSinceEpoch / 1000.0,
                    });
                return <String, dynamic>{'ok': true, 'id': id};
              }
              return _unknown(method);
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'core.im',
        name: 'IM 网关',
        version: v,
        description: '微信 iLink / QQ 官方 / 飞书真实网关状态（绝不假绿）',
        seam: 'core/im',
        definition: '查询各通道真实连接状态',
        consumers: const <String>['super-agent'],

        caps: const <String>['channel:send'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'core/im',
            'agp-gateway',
            '真实 ImService 适配器快照',
            (String method, Map<String, dynamic> args) async {
              if (method == 'status') {
                return <String, dynamic>{'ok': true, ...host.imStatus()};
              }
              return _unknown(method);
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'ext.hooks',
        name: '生命周期钩子',
        version: v,
        description: '监听接缝切换/插件挂载/工具调用，确定性执行（非提示词可绕过）',
        seam: 'ext/hooks',
        definition: '注册事件钩子并统计触发',
        build: (PluginContext ctx) {
          int fired = 0;
          for (final String topic in <String>[
            'seam.provider_changed',
            'seam.invoke',
            'plugin.mounted',
            'plugin.unmounted',
            'kernel.mode_changed',
          ]) {
            ctx.on(topic, (KernelEvent e) => fired++);
          }
          ctx.provideSeamProvider(
            'ext/hooks',
            'lifecycle-hooks',
            '真实事件订阅（卸载即自动退订）',
            (String method, Map<String, dynamic> args) async {
              if (method == 'fired') {
                return <String, dynamic>{'ok': true, 'fired': fired};
              }
              return _unknown(method);
            },
          );
          ctx.registerControlAction(
            'hooks.fired',
            (Map<String, dynamic> p) async => <String, dynamic>{
              'ok': true,
              'fired': fired,
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'ui.pages',
        name: '界面贡献',
        version: v,
        description: '真实导航基线只读 + 内核自定义页面注册表可增删改排序',
        seam: 'ui/pages',
        definition: '列出真实导航基线，并对内核自定义页面注册表增删改排序',
        consumers: const <String>['creator'],

        caps: const <String>['ui:open'],
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'ui/pages',
            'workspace-nav',
            '真实侧边栏导航基线（只读）+ 内核自定义页注册表（可增删改排序）',
            (String method, Map<String, dynamic> args) async {
              switch (method) {
                case 'list':
                  final List<String> nav = host.uiPages();
                  final List<Map<String, dynamic>> custom = ctx.kernel
                      .listPages();
                  final Set<String> seen = nav.toSet();
                  final List<String> merged = <String>[...nav];
                  for (final Map<String, dynamic> p in custom) {
                    final String id = (p['id'] ?? '').toString();
                    if (id.isNotEmpty && !seen.contains(id)) {
                      seen.add(id);
                      merged.add(id);
                    }
                  }
                  return <String, dynamic>{
                    'ok': true,
                    'nav_pages': nav,
                    'pages': custom,
                    'all': merged,
                    'note': 'nav_pages 为只读真实导航基线；pages 为可自定义注册表',
                  };
                case 'add':
                  return ctx.kernel.addPage(
                    (args['id'] ?? '').toString(),
                    args['meta'] is Map
                        ? Map<String, dynamic>.from(args['meta'] as Map)
                        : <String, dynamic>{},
                  );
                case 'remove':
                  return ctx.kernel.removePage((args['id'] ?? '').toString());
                case 'reorder':
                  return ctx.kernel.reorderPages(
                    args['ids'] is List
                        ? (args['ids'] as List)
                              .map((dynamic e) => e.toString())
                              .toList()
                        : <String>[],
                  );
                default:
                  return _unknown(method);
              }
            },
          );
        },
      ),

      _CapabilityPlugin(
        id: 'capability.sunrun',
        name: '爱阳光跑',
        version: v,
        description: 'GPS 轨迹与运动传感器模拟（走/跑/骑行）',
        seam: 'capability/sunrun',
        definition: 'GPS 轨迹与运动传感器模拟（走/跑/骑行）',
        build: (PluginContext ctx) {
          ctx.provideSeamProvider(
            'capability/sunrun',
            'route-simulator',
            '真实轨迹/速度/GNSS 噪声模型',
            (String method, Map<String, dynamic> args) =>
                SunRunRuntime.instance.handle(method, args),
          );
          ctx.registerTool(
            AgentTool(
              name: 'sun_run',
              description:
                  '爱阳光跑：start/pause/resume/stop/status/history，返回真实模拟数据',
              tier: ApprovalTier.write,
              parameters: <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{
                  'action': <String, dynamic>{
                    'type': 'string',
                    'enum': <String>[
                      'start',
                      'pause',
                      'resume',
                      'stop',
                      'status',
                      'history',
                    ],
                  },
                  'mode': <String, dynamic>{
                    'type': 'string',
                    'enum': <String>['walk', 'run', 'ride'],
                  },
                  'targetKm': <String, dynamic>{'type': 'number'},
                  'paceSecPerKm': <String, dynamic>{'type': 'integer'},
                  'seed': <String, dynamic>{'type': 'integer'},
                  'loop': <String, dynamic>{'type': 'boolean'},
                  'realism': <String, dynamic>{'type': 'number'},
                  'weightKg': <String, dynamic>{'type': 'number'},
                },
                'required': <String>['action'],
              },
              execute: (Map<String, dynamic> args, CancelToken? token) async {
                try {
                  final Map<String, dynamic> r = await SunRunRuntime.instance
                      .handle(args['action'], args);
                  if (r['ok'] == true) {
                    return ToolResult.ok(jsonEncodeSafe(r), data: r);
                  }
                  return ToolResult.error(
                    (r['error'] ?? 'sun_run 执行失败').toString(),
                  );
                } on Object catch (e) {
                  return ToolResult.error('sun_run 执行失败：$e');
                }
              },
            ),
          );
          ctx.registerControlAction(
            'sun_run',
            (Map<String, dynamic> p) =>
                SunRunRuntime.instance.handle(p['action'], p),
          );
        },
      ),
    ];
  }

  static RuntimeProfile defaultProfile() => RuntimeProfile(
    'default',
    'Tangram 标准组装',
    RunMode.standard,
    <Bundle>[
      Bundle(
        'core',
        '核心能力',
        <String>[
          'core.storage',
          'core.tools',
          'core.session',
          'core.system-prompt',
          'core.model',
          'core.sandbox',
          'core.skills',
          'core.recorded-skills',
          'core.mcp',
          'core.agent-loop',
          'core.trajectory',
          'core.scheduler',
          'core.im',
        ],
        <String, dynamic>{'runtime': 'tangram-in-process'},
      ),
      Bundle(
        'ext',
        '扩展与界面',
        <String>['ext.hooks', 'ui.pages', 'capability.sunrun'],
        <String, dynamic>{'ui': 'tga'},
      ),
    ],
    <String, dynamic>{'kernel': 'cordis-style'},
  );

  static Map<RunMode, Set<String>?> modePlugins() => <RunMode, Set<String>?>{
    RunMode.standard: null,
    RunMode.ptc: null,
    RunMode.creator: null,
    RunMode.minimal: <String>{
      'core.storage',
      'core.tools',
      'core.session',
      'core.sandbox',
    },
  };
}

String jsonEncodeSafe(Object? value) {
  try {
    return jsonEncode(value);
  } on Object {
    return value.toString();
  }
}
