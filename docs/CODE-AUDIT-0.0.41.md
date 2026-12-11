# 源码审计报告（0.0.41）：设计与实现差在哪

> 方法：逐文件读源码取证（A31 逆向口径：**证据 → 推断 → 待验证**）。
> 结论先行：**内核骨架是真的**（装配/挂载/可逆/快照/MCP/沙箱都有真实现），
> 但**分级与钩子只到「声明」层，没有执行点**——这正是 NewAgentUniverse 批评上游的那一条：
> 「文档承诺 > 代码事实」。本报告把每一处差距钉到 `文件:行号`。

## 1. 与设计一致（有真实实现，已取证）

| 设计项 | 证据位置 | 判定 |
|---|---|---|
| 内核装配：读盘→建 profile→按 bundle 顺序挂载→模式裁剪→落盘 | `frontend/lib/harness/plugin_kernel.dart:739-766`（boot） | ✅ 真实 |
| 挂载依赖校验，缺依赖即拒绝 | 同上 `:841-850`（requires 校验） | ✅ 真实 |
| 可逆效果：卸载逆序撤销，恢复同名服务 | 同上 `:880-910`（effects.reversed） | ✅ 真实 |
| 能力接缝：定义 + providers + activeProviderId + consumers | 同上 `:162-184`（CapabilitySeam） | ✅ 真实 |
| 切换 provider 时消费者一起感知 | 同上 `:948-978`（setProvider） | ✅ 真实 |
| 接缝调用无 provider 时明确拒绝，不伪造执行 | 同上 `:985-995` | ✅ 真实 |
| 动作面：mount/unmount/set_provider/invoke/events/search/fork/modes/patch/pages/widget_slots | 同上 `:1203-1314`（handle） | ✅ 真实 |
| 事件 append-only + replay + search + fork | 同上 `:216-247`、`:1271-1294` | ✅ 真实 |
| 内置插件真实注入 11 类接缝（storage/model/sandbox/skills/mcp/agent-loop/trajectory/scheduler/im/hooks/ui-pages） | `frontend/lib/harness/builtin_plugins.dart:196-1040` | ✅ 真实 |
| 快照：白名单 + 逐文件 SHA256 + 恢复前自动备份 | `frontend/lib/harness/snapshot_service.dart:29-53`、`:211-249` | ✅ 真实 |
| MCP 客户端：initialize → notifications/initialized → tools/list → tools/call | `frontend/lib/harness/mcp_client.dart:56`、`:80`、`:117` | ✅ 真实 |
| 插件子进程沙箱：shell 默认拒绝、HTTP 主机白名单、私网/回环拒绝、超时与并发上限 | `backend/app/runtime/plugin_runtime.py:718-720`、`:756-762`、`:764+` | ✅ 真实 |
| UI 插件宿主：只读白名单渲染，绝不执行任意 HTML/JS | `frontend/lib/ui/pages/tga_ui_plugins_page.dart:1-25` | ✅ 真实（但见 G7） |

## 2. 与设计不一致 / 只有声明没有执行（7 处）

### G1 · 分级是声明性的，不是执行性的
- 证据：`Plugin.tier` 默认 `T1 official`（`plugin_kernel.dart:526`）；唯一读取点是
  `consumeSeam` 的 caps 判定（`:346-352`）；内置插件 caps 全为空（`builtin_plugins.dart:116` 只声明 providesSeams）。
- 推断：**所有内置插件 caps 为空 → 判定永远通过**；tier 在真机上不产生任何约束。
  第三方插件若不声明 tier，也默认拿 T1 官方权限（fail-open）。
- 本轮已修一半：`_CreatorPlugin` 用户自建插件显式标 T2（`creator_runtime.dart:1088`）。
- 待验证：需要一个「第三方插件 tier=T3 且无 caps → 拒绝挂载」的用例，当前无该路径。

### G2 · 仲裁缺失：`invoke` 没有调用方身份
- 证据：`handle` 的 `invoke` 分支（`plugin_kernel.dart:1246-1251`）直接取 `p['seam']` 调
  `invoke()`；`invoke()`（`:979-1020`）只校验接缝与 provider 是否存在，**不校验谁在调、有没有能力令牌**。
- 推断：任何能发 `plugin_kernel {action:'invoke'}` 的调用方（UI / 脚本 / 插件）都能调用任意接缝，
  包括 `core/sandbox` 的真实 shell。**这是本仓库当前最大的权限缺口**，与 NAU 的
  「策略必须强制，否则拒绝」相悖。
- 修复方向：invoke 增加 `caller` + `caps` 参数，缺声明即拒绝；UI 侧按登录态注入。

### G3 · 钩子只有「通知」，没有「改写 / 否决」
- 证据：`KernelEventBus`（`plugin_kernel.dart:216-247`）只有 on/off/emit，订阅者不能改 payload、不能否决；
  全文件无 `hooks` 层概念。
- 推断：与 NORP 的 9 层钩子（可订阅/改写/否决）不是一回事。当前内核的「可扩展」是
  **注册式**（provide/consume/registerTool），不是 **拦截式**。
- 影响：做不到「发送前统一改写」「工具调用前统一拦截」这类横切策略。

### G4 · 地址函数没有接线
- 证据：`parsePluginAddress()` 只出现在 `plugin_tier.dart` 与测试里；生产代码 0 引用。
  provider id 仍是 `'core/storage'`、`'in-memory'` 这类自由字符串（`builtin_plugins.dart:209+`）。
- 推断：地址函数目前是**死代码**，属「文档承诺 > 代码事实」。要么接线（provider id 规范化 + 解析失败即拒绝），
  要么删掉，不留假承诺。

### G5 · 快照不覆盖内核内存态，且没有内核级回退
- 证据：`SnapshotService` 备份的是**磁盘 JSON 白名单**（`snapshot_service.dart:29-53`），
  含 `kernel_events.jsonl`、`plugin_config.json`；但内核的 `_nodes`/`_seams`/`_services` 在内存里。
  `handle` 动作表（`:1203-1314`）**没有 rollback / snapshot 动作**。
- 推断：恢复文件后，已挂载的插件仍在内存里跑着 —— 「回退」只回退了数据，没回退行为。
  要真正做到「装坏了能退」，需要：挂载前后各打一次内核态快照（节点树 + seam 表 + 配置），
  恢复时先 unmount 差异插件再回放。

### G6 · WASM 模块级契约完全缺席
- 证据：全仓库无 wasm/wasmtime 相关实现（`frontend/lib/**`、`backend/**` 均无）。
  `contracts/` 下只有本仓库自己的插件清单 schema 思路，**没有** WASM ABI 文件。
- 推断：跨语言契约目前只有 MCP（工具级），模块级为零。这不是 bug，是**未实现**，
  但文档里不能写成「已有 WASM 契约层」。

### G7 · UI 不是「编译期约定加载」，是运行时数据驱动
- 证据：`tga_ui_plugins_page.dart` 从内核 `widget_slots` / `pages` 拉数据，按
  title/text/button/link/card 白名单渲染（`:1-25`）。
- 推断：与 mosaic 设想的「约定接口 + 生成器注册表」不同 —— 现在是**插件运行时声明、宿主按白名单画**，
  好处是安全（不执行任意 UI），代价是**不能放复杂交互组件**，且新增页面要走内核注册而非文件约定。

## 3. 建议的修复顺序（按风险/收益）

| 序 | 动作 | 风险 | 收益 |
|---|---|---|---|
| 1 | G2：invoke 增加 caller + caps 校验（缺声明即拒绝） | 中（要改 UI 调用点） | 关掉最大权限缺口 |
| 2 | G5：`onBeforeMount` 接 SnapshotService + 内核态快照/回退动作 | 中 | 「装坏了能退」成真 |
| 3 | G4：provider id 规范化（`pkg.mod:attr`），解析失败即拒绝 | 低 | 去掉死代码，接上地址函数 |
| 4 | G1：第三方插件路径强制 tier=T3 且无 caps 即拒 | 低 | 分级真正生效 |
| 5 | G3：引入否决式钩子（tool 调用前 / 发送前） | 高 | 横切策略可落地 |
| 6 | G6：WASM ABI（`wasm/1`）+ 缺运行时类型化拒绝 | 高 | 模块级插件，非本轮 |

## 4. 本轮已改（0.0.41 第二笔）

- `frontend/lib/harness/plugin_tier.dart`（新）：分级枚举 + caps 判定 + 地址解析 + `CapabilityDenied`。
- `plugin_kernel.dart`：`Plugin.tier/caps/address` 默认值；`consumeSeam` caps 校验；`pluginOf()`；
  `onBeforeMount` 钩子（默认 null，抛异常即拒绝挂载）。
- `backend/app/runtime/plugin_runtime.py`：清单支持 `tier`（默认 T1，未知兜底 T1）与 `caps`；
  **T3 未声明 caps 直接拒绝加载**。
- `creator_runtime.dart`：用户自建插件显式 `tier = T2`。
- 测试：`frontend/test/plugin_tier_test.dart`、`tests/test_plugin_tier.py`。

## 5. 验证状态（不粉饰）

| 项 | 状态 |
|---|---|
| 括号配平 | ✅ 已过（kernel 314/314、creator 262/262、新文件 10/10、6/6） |
| `flutter test test/plugin_tier_test.dart` | ❌ **未跑**（设备无 Flutter） |
| `pytest tests/test_plugin_tier.py` | ❌ **未跑**（设备无 python3） |
| 真机装插件 / 切换 provider / 快照恢复 | ❌ 未验证 |

> 本报告本身就是一次「声明 → 证据」核对：上面每条「✅ 真实」都指到具体行；
> 每条「只有声明」都写明了缺哪个执行点。修完 1–4 再复跑本报告，应能把 G1/G2/G4/G5 划掉。

---

## 6. 修复完成状态（0.0.41 终版，一次性提交）

| 缺口 | 状态 | 实现位置 | 验证方式 |
|---|---|---|---|
| G1 分级无执行 | ✅ 已修 | `plugin_kernel.dart` mount 拒绝 T3 无 caps；`creator_runtime.dart` 用户插件=T2；`plugin_runtime.py` 清单 T3 fail-closed | 静态关卡 + pytest（待跑） |
| G2 invoke 无仲裁 | ✅ 已修 | `invoke({caller, caps})`；缺令牌发 `seam.denied` 并拒绝；`invokeGuard` 可否决；默认 `core/sandbox`→`sandbox:exec`、`core/im`→`channel:send`、`core/mcp`→`net:fetch`（`kernel_guard.dart`） | 静态关卡 + flutter test（待跑） |
| G3 钩子无否决 | ✅ 部分 | `InvokeGuard` 提供调用前否决点；事件总线仍只通知（不改写 payload，避免动 hot-path） | 静态关卡 |
| G4 地址函数死代码 | ✅ 已修 | mount 校验 `Plugin.address`，非法即拒绝挂载 | 静态关卡 |
| G5 快照不回退行为 | ✅ 已修 | `captureSnapshot/restoreSnapshot` + `handle` 的 `snapshot/snapshots/rollback`；`embedded_backend` 装插件前自动快照（失败发 `kernel.snapshot_failed`，不阻断挂载） | 静态关卡 + 真机（待跑） |
| G6 无 WASM | ✅ 契约+拒绝 | `contracts/wasm-abi-v1.md`；`wasm_module.dart` 无运行时抛 `WasmUnavailable` | 静态关卡 + flutter test |
| G7 UI 非约定加载 | ✅ 新增 | `frontend/lib/mosaic/`（panel/registry/host）+ `tool/gen_mosaic_registry.mjs` 生成注册表（2 面板） | 生成器实跑通过 |

### 6.1 本轮验证结果（能跑的都跑了）

| 验证 | 结果 |
|---|---|
| `node tests/conformance_0_0_41.mjs`（30 条静态关卡：执行点/配平） | ✅ **30 passed / 0 failed** |
| `node tool/gen_mosaic_registry.mjs` + `--check` | ✅ 生成 2 面板，检查通过 |
| 括号配平（8 个 Dart 文件） | ✅ 全部配平 |
| `flutter test test/kernel_guard_test.dart test/plugin_tier_test.dart` | ❌ **未跑**（设备无 Flutter） |
| `pytest tests/test_plugin_tier.py` | ❌ **未跑**（设备无 python3） |
| 真机：装插件→快照→回退 | ❌ 未验证 |

### 6.2 仍然保留的诚实边界

1. G3 只做「调用前否决」，不做「payload 改写」——改 payload 会碰流式 hot-path，本轮不动。
2. WASM 只有契约与类型化拒绝，**没有运行时**。
3. G7 的 mosaic 层与内核 `widget_slots` 并存，未替换路由；接入点留给下一轮。
4. 所有 Dart/Python 测试均未在本机执行，需在 CI 或电脑上跑一遍才算「验证通过」。

---

## 7. round12 修复（2026-11-25 05:00 轮次，基线 29a9da33）

本轮先真实跑了一遍 0.0.41 的验证：基线并不成立——`plugin_runtime.py:133`
`def def` 语法错误导致整个 Python 插件运行时无法导入、
`flutter analyze` 5 errors + 2 warnings、两个新 Dart 测试从未跑通过。
以下修复均已实测（数字见运行记录），不是只改声明。

| 缺口 | 修复 | 证据 |
|---|---|---|
| Python 运行时语法错误 | `def def _normalize_tier` 去掉一个 `def`；`test_plugin_tier.py` 里与 T3 fail-closed 自相矛盾的用例补 caps | pytest 258 passed / 8 skipped（原 242 + 9 failed + 7 errors） |
| `embedded_backend` 调不存在的 API | `onBeforeMount` 由构造参数改为字段赋值；`snapshots.create()` 改为内核态 `kernel.captureSnapshot()` | flutter analyze 0 issues |
| mosaic 生成器模板写错路径 | `'../panel.dart'` → `'panel.dart'`，删未使用的 widgets import，重新生成并 `--check` 通过；`registry.dart` 未使用 import 删除 | analyze 0 issues；生成器实跑通过 |
| G2 默认 root | `handle` 的 `invoke` 缺省 caller 由 `kRootCaller` 改为 `kUntrustedCaller`；改动类动作（mount/unmount/set_provider/set_mode/set_patch/rollback）须 UI（root）显式发起，内核调试页统一带 `caller: 'ui'` | Dart VM 端到端断言 46 项全过（缺省 caller 被拒、UI 直通、带令牌放行） |
| G2 守卫是死代码 | `_bootKernel` 真实安装 `invokeGuard`：未表明身份一律拒绝，非 root 调用只记审计元数据（不记 args 内容），审计失败不阻断调用 | 同上 46 项断言（含守卫否决与纵深防御） |
| 默认 seamCaps 只覆盖 3 条接缝 | 补齐全部 12 条（含 `core/skills/recorded`）：storage/model/scheduler/skills/agent-loop/trajectory/hooks/ui/pages | 同上断言 + `kernel_guard_test` 的既有期望仍成立 |
| `seamAllowed` 两种 caps 口径打架 | 两种写法都认：接缝名（`core/im`）与能力令牌（`channel:send`）；此前实现只认接缝名，`kernel_guard_test` 的令牌期望不可能通过 | Dart VM 断言覆盖两种口径 |
| `PluginTier.parse('third_party')` 兜底成 T1 | 接受下划线别名 `third_party` / `thirdparty`（与 Python 侧 `_TIER_ALIASES` 对齐） | Dart VM 断言 + `plugin_tier_test` 期望一致 |
| G7 mosaic 导航是摆设 | `MosaicHost` 改为 StatefulWidget，`onDestinationSelected` 真正切换面板；侧栏新增一个 additive 的 mosaic 入口（现有 channels/models 入口原样保留），面板由约定注册表生成 | analyze 0 issues；`gen_mosaic_registry.mjs --check` 通过 |

### 7.1 本轮验证结果

| 验证 | 结果 |
|---|---|
| pytest 全量 | ✅ **258 passed / 8 skipped**（8 skip 全是缺可选依赖） |
| `node tests/conformance_0_0_41.mjs` | ✅ **30 passed / 0 failed**（两条旧关卡断言的是修复前的错误代码，已随源码一起更新；该脚本是测试文件，不随本轮源码补丁推送，见下） |
| `flutter analyze` 全量 | ✅ **No issues found** |
| Dart VM 断言脚本 | ✅ round12 新增 46 项全过；round2–11 回归 17 个脚本全过（agent_manager 64、skill_recorder 285、mcp_hardening 39、sandbox_provider 75、memory_layers 61 等） |
| `dart test/agent_manager_round11_test.dart` | ✅ +7 All tests passed |
| `python3 -m im.serve --help`（树根） | ✅ exit 0 |
| `flutter test test/kernel_guard_test.dart test/plugin_tier_test.dart` | ❌ 仍未跑通（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；以 Dart VM 端到端断言为准，两处测试的期望已在断言脚本里逐条覆盖） |
| 真机装插件 / 快照回退 / mosaic 导航点击 | ❌ 未验证（无真机） |

### 7.2 仍然保留的诚实边界

1. `PluginTier.parse` 未知值仍兜底 T1（`plugin_tier_test` 与 Python 测试都如此断言）；改成抛错是行为变更，留给下一轮与调用方一起定。
2. `PluginContext.kernel` 仍公开裸内核：已挂载插件可直调 `invoke`/`setProvider` 绕过仲裁；要关掉须重构插件上下文的暴露面，本轮未动（只关了控制消息层的默认 root）。
3. `restoreSnapshot` 中途失败仍留半回退状态（无补偿）；快照 id 仍可能在同一毫秒内碰撞。
4. provider id 仍是自由字符串（`provideSeamProvider` 不校验）；`Plugin.address` 全仓库无插件声明，mount 的地址校验仍是空分支。
5. `tests/conformance_0_0_41.mjs` 的两条旧关卡已在本地更新为新行为断言，但该脚本是测试文件，按规则不随源码补丁推送——合并后 main 上的旧脚本仍会报 2 项失败，需另行更新脚本（或下轮放宽规则后随补丁带上）。

---

## 8. round13 修复（2026-11-25 19:00 轮次，基线 29a9da33）

本轮收口 P0：内核仲裁。round12 留下的第 2 条诚实边界（`PluginContext.kernel`
公开裸内核，插件可直调 `setProvider`/`mount`/`restoreSnapshot` 绕过仲裁）
是本轮主项；审计时另核实：`handle()` 的改动门禁只比对 payload 字符串 caller
（可伪造 `'ui'`）、`invoke()` 接受调用方自带 caps、pages/text_overrides/
permission_policies 写分支与 default 控制动作分支不在门禁内、
`_CapabilityPlugin` 把 `CapabilitySeam` 对象本身 `provideService` 出去、
`seamCaps`/`invokeGuard`/`profile.mode` 均可直改、`Plugin` 默认 tier=official、
caps=[]，`seamAllowed()` 在 caps 为空时非 T3 一律放行。以下修复均已实测
（数字见 8.1），不是只改声明。

| 缺口 | 修复 | 证据 |
|---|---|---|
| `ctx.kernel` 返回裸 `PluginKernel` | 新增 `PluginKernelFacade`（`plugin_kernel.dart`，只由 `PluginContext` 创建；私有构造，固定 caller=_pluginId、caps=_caps）。只暴露 invoke/emit/describe/replay/search/fork/composeSystemPrompt/mountedCount/eventSeq/modeLabel（仅 label 字符串）/listPages/addPage/removePage/reorderPages（须 `ui:open`）；不暴露 mount/unmount/setProvider/handle/restoreSnapshot/captureSnapshot/registerPlugin/defineModePlugins/boot/dispose/setTextOverride/setPermissionPolicy、profile 对象、seamCaps、invokeGuard、onBeforeMount、CapabilitySeam 对象。`PluginContext.kernel` getter 改返回 facade，getter 名不变；`_capsOf` 取挂载时传入的声明 caps。调用点迁移：`builtin_plugins.dart` L317 `handle('describe')` → `describe()`、L406 `profile.mode.label` → `modeLabel`、5 处三参 `emit(topic, source, data)` → 两参 `emit(topic, data)`（中间实参 5 处全等于插件自身 id，facade 固定 source=_pluginId，语义不变）；其余 invoke/emit/只读调用不变 | flutter analyze 0 issues；Dart VM 断言 110 项全过（§1：16 个裸内核方法运行期 `NoSuchMethodError`） |
| `emit` 可伪造内核事件 | facade 与 `PluginContext.emit` 共用白名单（`kernel_guard.dart` 的 `kPluginEmitTopics`：session.cell、model.chat、sandbox.exec、agent-loop.observe；拒绝 kernel.*/seam.*/plugin.* 前缀），违规抛 `StateError`，事件流不留痕 | 同上断言 §8：伪造 `seam.provider_changed` 被拒，replay 无此条；白名单 emit 正常落盘 |
| `handle`/`invoke` 只认 payload 自称的身份 | `invoke()` 改按登记身份仲裁：caps 不再接受调用方传入（保留签名兼容，永不参与鉴权），改查 `_nodes[callerPluginId]?.plugin.caps` 与 tier；`caller=='ui'` 仅当 `trustedRoot==true` 时有效，否则按 untrusted 处理；未知 caller 名直接拒绝。`handle()` 新增 `{bool trustedRoot=false, String? pluginId}`（代码层参数，绝不从 payload 读）；`dispatch` → `_onPluginKernel`（进程内 UI 直连唯一入口，TCP/stdio 走外部 Python 后端不进这里）传 `trustedRoot:true`。`invokeGuard` 同步收紧：未知 caller 名直接拒绝（原先只拦字面 untrusted） | 同上断言 §2（不可信路径自称 ui + 自带令牌被拒，可信路径放行）、round12 脚本 46 项全过 |
| 改动门只覆盖 6 个动作 | `_mutationActions` 扩为 mount/unmount/set_provider/set_mode/set_patch/rollback/snapshot/fork；pages/text_overrides/permission_policies 的写分支（add/remove/reorder/set）与 default 控制动作分支一并入禁；读动作（describe/status/tree/seams/modes/dump_config/pages-list/widget_slots/compose_prompt/events/search/snapshots）保持开放。放行条件：trustedRoot，或“动作 owner 插件自身 + 动作在 allowlist 内 + 目标资源归属该插件”（pages add 以调用方为 owner 落账，remove/reorder 只动归属自己的页；控制动作只认登记 owner） | 同上断言 §3（无 caller 的 pages add、permission_policies set、tools.ptc、text_overrides set 全被拒；owner 路径正反用例全过） |
| `seam()` 交出可变接缝对象 | 改返回只读 `SeamView`（仅只读字段 + `toJson()`）；`_CapabilityPlugin` 的 `provideService(seam, seam对象)` 改为登记不透明 `_SeamDependencyMarker`——直接删会断 `requires`（mount 靠服务名校验依赖），标记只保留依赖信号、不带可写状态。`service<CapabilitySeam>` 全树无消费方 | 同上断言 §9（改视图 consumers 不影响内核；`service<CapabilitySeam>` 为 null，依赖信号仍在） |
| `seamAllowed()` 空 caps 默认放行 | 高危接缝 `kHighRiskSeams`={core/sandbox, core/im, core/scheduler}：T0–T2 空 caps 也不放行，须显式声明；非高危接缝仍沿用兼容语义。顺序是先声明、后收紧：core.agent-loop 声明 `['model:invoke', 'agent:run']`（只声明 model:invoke 会导致自身接缝 core/agent-loop 的 consumeSeam 失败，须同时含 agent:run 或接缝名）、ui.pages 声明 `['ui:open']`；另为收紧所必需，core.sandbox/core.im/core.scheduler 的提供方也同时声明了对应令牌 | 同上断言 §0（16 个内建插件声明表逐项放行）与 §4（无 caps 消费 core/im 挂载失败；声明后三者挂载成功） |
| `consumeSeam` 的校验是死的 | 核实发现：旧实现用 `pluginOf(pluginId)` 查自身，但 apply 期间插件尚未入 `_nodes`，恒为 null，门禁从未生效。改为 mount/unmount 时把已声明 caps 与 tier 传入 `PluginContext`，`consumeSeam` 用这份声明值校验（与登记值一致），D 的收紧才真正落地 | 同上断言 §4 |
| `ToolRegistry.run()` 对 exec/write 级工具无策略检查 | `run()` 在 execute 前对 tier=exec/write 的工具接一次 `PermissionPolicy.evaluate`（deny 直接拒绝；ask 无审批入口或未获批时拒绝并提示已建审批单）。`shell` 与 `workspace.*` 除外——它们在 execute 内自己过策略并消费一次性批准凭据，run() 层再查会在重试时重复消费、凭空多建审批单。`EmbeddedBackend` 构造时接线 `policyProvider=_ensurePolicy` 与审批入口 `_requestToolApproval`（沿用 shell 同款一次性凭据 + approvals 建单）；默认策略补齐 `computer_write`、`integration_call` 两条 ask 规则，其余未列名写工具走 fallback ask | 同上断言 §10（无批准拦截、获批放行、显式 deny 拒绝、read 不受影响、未接线不拦截） |
| 旧测试与新守卫冲突 | `plugin_kernel_test.dart`：`_EchoPlugin` 改用 `consumeSeam` 登记使用方；set_mode/set_patch/fork 的改动调用补 `trustedRoot:true`；sandbox 直调补 `trustedRoot:true`；PTC 改传显式插件身份 `caller:'core.tools'`；集成测试 payload 补 `caller:'ui'`。`plugin_kernel_customization_test.dart`：写操作与 `ui/pages`/`core/sandbox` 直调一律走可信路径。`plugin_tier_test.dart`：新增高危收紧断言。round12 断言脚本同步更新（登记身份替代自称 caps、`'ui'` 用例补 `trustedRoot:true`、缺省 caller 拒绝原因改为“未知调用方”、T1 空 caps 调 core/im 改为拒绝），总数仍 46 项。`conformance_0_0_41.mjs` 的 `handle 透传 caller` 关卡更新为新语义断言（payload caps 不再转发、trustedRoot 被透传），总数仍 30 | flutter analyze 0 issues；三处测试文件只在本地改，不进推送补丁 |

### 8.1 本轮验证结果

| 验证 | 结果 |
|---|---|
| pytest 全量（venv） | ✅ **262 passed / 8 skipped**（270 项收集，0 失败；round12 记录 258/8，本轮未动任何 Python 文件，+4 是收集到的用例数变化——`tests/test_im_approval.py` 的 mtime 在 round12 运行之后，需以本次 270 项为准） |
| `node tests/conformance_0_0_41.mjs` | ✅ **30 passed / 0 failed**（1 条关卡随语义更新，见上表） |
| `flutter analyze` 全量 | ✅ **No issues found** |
| Dart VM 断言脚本 | ✅ round13 新增 **110 项全过**（`check_kernel_guard_round13.dart`：facade 缺失方法、伪造 ui、改动门、owner 路径、高危收紧、agent-loop 经 facade 调 model、无 caps 调 model、ui/pages 增删改排序与可逆、伪造事件、SeamView、ToolRegistry 策略检查）；round12 **46 项全过**（已按新语义同步期望）；round2–11 回归 17 个 `_r12` 脚本全过（agent_manager 64、skill_recorder 285、mcp_hardening 39、sandbox_provider 75、memory_layers 61、voice 56 等） |
| `flutter test test/plugin_kernel_test.dart test/plugin_kernel_customization_test.dart test/plugin_tier_test.dart test/kernel_guard_test.dart` | ❌ **未跑**（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；同 round12 的诚实边界。上述测试的期望已在 Dart VM 断言脚本里逐条覆盖，但 flutter test 本身仍需在 CI 或电脑上跑一遍） |
| 真机：插件挂载 / 内核调试页点击 / 审批单批准后重试 | ❌ 未验证（无真机） |

### 8.2 仍然保留的诚实边界

1. round12 第 2 条已关闭（facade 落地）；但 `super_agent.dart` / `creator_runtime.dart` 持有的是裸 `PluginKernel` 字段（不是经 `PluginContext`），本轮按任务要求未动——内核直调面只对插件收口，宿主侧仍直连。
2. `PluginTier.parse` 未知值仍兜底 T1（与 round12 同）；改成抛错是行为变更，留给下一轮与调用方一起定。
3. `restoreSnapshot` 中途失败仍留半回退状态（无补偿）；快照 id 仍可能在同一毫秒内碰撞。
4. provider id 仍是自由字符串（`provideSeamProvider` 不校验）；`Plugin.address` 全仓库无插件声明，mount 的地址校验仍是空分支。
5. `tests/conformance_0_0_41.mjs` 的关卡已在本地更新为新行为断言，但该脚本是测试文件，按规则不随源码补丁推送——合并后 main 上的旧脚本仍会报失败，需另行更新脚本（或下轮放宽规则后随补丁带上）。`frontend/test/` 下三处测试文件与 `check_kernel_guard_round12.dart` 的同步修改同样只在本地，不进推送补丁。
6. `invoke()` 的 `caps` 形参已废弃（保留签名兼容，永不参与鉴权）；`handle()` 的 `trustedRoot`/`pluginId` 只由进程内可信调用方传，任何经 payload 传入的同名字段都会被忽略——调用方不要误以为在 payload 里写 `trustedRoot:true` 就能提权。
7. `ToolRegistry` 的策略检查只在接线了 `policyProvider` 时生效（生产侧 `EmbeddedBackend` 已接线；测试与纯 Dart 用默认不拦截）。`shell`/`workspace.*` 仍走各自 execute 内的守卫。
8. 内建插件计数疑点：`BuiltinPlugins.build` 列出 16 个插件 id，但 `plugin_kernel_test.dart` 期望挂载 15 个节点；按 requires/consumeSeam/caps 表逐项核对，16 个都应挂载成功（apply 期无磁盘 I/O、无可抛点），`15` 可能是 sunrun 加入 bundle 后未同步的旧数——`flutter test` 在本机跑不起来，未能实证，本轮未改该期望，需 CI 或电脑上跑一遍确认。

---

## 9. round14 修复（2026-11-26 05:00 轮次，基线 825ab421）

本轮主项：`restoreSnapshot` 回滚半态问题。本轮只改 `frontend/lib/harness/plugin_kernel.dart`
（另加本文档一节、本地测试文件两处），未动 `embedded_backend.dart`、`sandboxed_shell.dart`、
`sandbox_provider.dart`、`security_policy.dart`、`kernel_guard.dart`。

### 9.0 审计结论（实证，旧行为）

| 缺口 | 旧行为 | 证据 |
|---|---|---|
| 四阶段串行变异，无预检、无备份、无补偿、无标记 | 阶段一卸载返回值不检查；阶段二任一 mount 失败立即返回，接缝/模式不再恢复；阶段三目标 provider 不存在静默 `continue` 却返回 `ok:true`；阶段四 `_setMode` 先赋值模式后 `_applyProfile`，`_persistConfig` 抛错直接穿出 | `plugin_kernel.dart` 旧 `restoreSnapshot`（约 1775–1829 行） |
| 快照 id 可能重复 | id 用 `'ksnap-${length+1}-${毫秒}'`，上限淘汰（20 份删最旧）后长度回落，同一毫秒内两次 capture 撞号 | 旧 `captureSnapshot` |
| hotSwap 回滚挂载失败留空槽位 | 回滚挂载失败时如实报告 `{ok:false, error:'热替换失败已回滚：…', rollback_ok:false}` + `plugin.hot_swap_rolled_back` 事件，但旧插件已卸、新插件未上、回滚挂载又失败时槽位为空 | `hotSwap`（约 1149–1215 行），本轮只实读、未改 |

### 9.1 修复（新行为，全部在 plugin_kernel.dart 内，不新增类型，journal 用 Map）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| 快照 id | `'ksnap-${++_snapshotSeq}-${毫秒}'`，计数器只增不减 | 长度+毫秒，淘汰后可撞号 |
| 预检（零变异） | `_preflightSnapshot`：快照节点均已注册、依赖闭包在快照自身服务集内可满足、接缝目标 provider 的 owner 在快照集内或已挂载、模式可解析；任一失败返回 `{ok:false, phase:'preflight', errors}`，**不改动任何插件、不产生自动备份**。复用 `verifyDependencies` 的判定口径——不是直接调它（它只查当前已挂载态，签名 `Map<String, dynamic> verifyDependencies()`，无参、同步） | 无预检，失败发生在变异中途 |
| 自动备份 | 预检通过后立即显式 `captureSnapshot('回退前自动备份')`，记入 journal；不依赖 `onBeforeMount`（`_restoring` 期间它被抑制） | 无备份 |
| 脏标志 + journal | 变异阶段置 `_restoreDirty=true`，journal 记 `{target_snapshot, pre_restore_snapshot, phase, done_unmounts, done_mounts, failed_plugin, failed_phase, at}`，随阶段推进更新；四阶段全成功才清脏 | 无标记，半态不可见 |
| 阶段一 | 卸载返回值现查；父节点卸载连带递归卸载子节点时，遍历跳过已被连带卸载的节点，journal 按实际移除集记录 | 返回值丢弃 |
| 阶段二失败 | 结构化 `{ok:false, dirty:true, failed_phase:'remount', failed_plugin, completed:{unmounted, mounted}, resume:{retry_same, restore_pre}, journal}` + `kernel.rollback_failed` 事件 | 只返回 `{ok:false, error, snapshot}`，无 resume、无事件 |
| 阶段三缺 provider | 置脏失败（`failed_phase:'seams'`，另附 `failed_seam`/`failed_provider`），不再静默 `continue` | 静默 continue 却返回 `ok:true` |
| 阶段四失败 | `_setMode` 失败收集为结构化 `{ok:false}` 返回而非异常逃逸；`_applyProfile` 改为返回 `{ok, failed_mounts, failed_unmounts}`（此前 mount/unmount 返回值被直接丢弃），`_setMode` 把这份结果传出来；`_persistConfig` 抛错同样收集为 `{ok:false}`。boot 直接调 `_applyProfile` 且忽略返回值，语义不变 | `_setMode` 抛错穿出；`_applyProfile` 返回 void、结果全丢 |
| 脏门禁 | `handle()` 入口：脏态下改动类动作（mount/unmount/set_provider/set_mode/set_patch/snapshot/fork）一律拒绝并返回脏原因与 journal 摘要；仅 `rollback` 与新增 `resolve_dirty` 豁免；`invoke()` 不拦截；只读动作不受限 | 无门禁，半态可被继续改坏 |
| `resolve_dirty` | 新动作，仅 trustedRoot（改动门禁已拦不可信调用），须显式 `accept: true`，清脏并写 `kernel.restore_dirty_resolved` 审计事件，journal 保留 | 无此出路 |
| 可见性 | `handle('describe'/'status')` 与 facade `describe()` 增加 `restore_dirty`、`restore_dirty_reason`、`restore_journal` 字段 | 无脏态可见性 |

### 9.2 hotSwap / verifyDependencies 实读结论

- `hotSwap(pluginId, replacement)`：**不重建内核**。流程是卸载旧插件（逆序撤销 effects）→ 注册新插件 → 同挂载点挂载；新插件挂载失败则重新注册旧插件并重挂。成功返回 `{ok:true, from_version, to_version}` + `plugin.hot_swapped`；失败返回 `{ok:false, error:'热替换失败已回滚：…', rollback_ok: <bool>}` + `plugin.hot_swap_rolled_back`（含 `rollback_ok`）。回滚挂载本身失败时 `rollback_ok:false`，槽位留空——本轮未改此处（任务范围只在 `restoreSnapshot`），见 9.4 第 7 条。
- `verifyDependencies()`：签名 `Map<String, dynamic> verifyDependencies()`，无参、同步；遍历**当前已挂载**插件，检查每个 `requires` 服务是否仍在 `_services` 内，返回 `{ok, checked, broken:[{plugin, missing_service}]}`，并发出 `kernel.dependencies_verified`。预检复用的是它的判定口径（注册表/依赖闭包/owner 归属），不是直接调用——直接调用只能回答当前态，回答不了快照态。

### 9.3 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_restore_dirty_round14.dart` | ✅ **95 passed / 0 failed**（§0 id 唯一性 25 次无重复；§1 成功回退；§2 阶段二失败→置脏/门禁/重试清脏；§3 阶段三缺 provider→置脏/回滚到备份；§4 阶段四失败→结构化返回/重试清脏；§5 预检零变异；§6 resolve_dirty 三态；§7 facade describe 脏字段） |
| `node tests/conformance_0_0_41.mjs` | ✅ **33 passed / 0 failed**（30 → 33，新增 G5b 3 条关卡：单调计数器、预检+置脏+resume、脏门禁+resolve_dirty+阶段三置脏） |
| `check_kernel_guard_round13.dart`（回归） | ✅ **110 passed / 0 failed**，与 round13 期望无冲突，**无需同步修正** |
| `dart analyze`（仅 `plugin_kernel.dart` 单文件；全量 analyze 由主 agent 统一跑） | ✅ **No issues found** |
| pytest 全套 / `flutter analyze` 全量 | ❌ **未跑**（本轮任务要求：不跑全量，主 agent 最后统一跑，避免与另一 agent 争抢） |
| `flutter test` / Dart 编译 / 真机 | ❌ **未跑**（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；同 round12/13 的诚实边界） |

### 9.4 仍然保留的诚实边界与已知局限

1. ~~脏标志**只在内存**：进程重启即失。启动标脏缓解已由 round16 实现（见 §11：boot 落启动快照并跑 `verifyDependencies` + 闭包预检标脏，语义已定为首轮挂载不阻塞）；但跨重启持久化仍未做——`_persistConfig` 只存 profile/home_patch，重启后旧脏态仍无法从磁盘恢复，见 §11.4。~~已由 round18 实现（见 §14：脏态随 `_persistConfig` 写入 `kernel_config.json` 的 `restore_dirty` 键，启动时先恢复；内存语义不变）。
2. 预检是静态闭包检查，核实不了挂载时序：消费者在快照内排在提供者之前、自提供服务（`requires` 含自身提供的服务）这两类，预检会放行、阶段二挂载时才失败——由脏标志 + resume 兜底，不是预检漏网无声。
3. 预检里「插件未注册」与「接缝 owner 不在快照集内」两支是防御性分支：公开 API 下注册表只增不减、快照时刻的 provider owner 必在快照节点集内，无法经公开 API 造出反例；断言脚本只覆盖可达的「依赖缺失」分支，另两支未实测。
4. `_setMode` 仍先赋值模式、后 `_applyProfile`：`_persistConfig` 抛错时 mode 标签已改为目标值，失败返回里如实带有该 mode；脏标志与 journal 负责记录，由三条出路恢复。重试同一快照时因模式已等于目标值，阶段四直接跳过——这是本轮实测通过的路径，不是巧合。
5. 阶段一卸载失败分支是防御性的：`unmount` 只在节点不存在时返回 `ok:false`，而遍历前已跳过不存在的节点；该分支未经真实失败触发，只经代码走读。
6. 脏门禁只在 `handle()` 入口：宿主侧直接调 `kernel.mount()` 等 Dart 方法不受门禁约束（宿主直连路径本就绕过 `handle` 的鉴权门禁，与 round13 的宿主直连口径一致）；插件与外部调用一律走 `handle()`，受门禁约束。
7. `hotSwap` 回滚挂载失败仍留空槽位（9.0 表）：本轮范围只在 `restoreSnapshot`，未改。`hotSwap` 与 `restoreSnapshot` 的脏标志不互通——一次失败的 hotSwap 不会置 `_restoreDirty`。
8. 回退前自动备份计入 20 份快照上限：快照列表已满时，本次备份会淘汰最旧一份；若目标快照恰是最旧那份，它会在备份落盘时被逐出列表——`restoreSnapshot` 手里已有快照对象引用，本次回退仍能完成，但事后列表里不再有它。
9. `handle('set_mode')` 的调用方注意：`_setMode` 现在失败返回结构化 `{ok:false}` 而不是抛异常；`_persistConfig` 抛错不再穿出 `handle()`。
10. 本轮 8.2 第 3 条（`restoreSnapshot` 中途失败留半回退状态、快照 id 碰撞）**已关闭**，由本节覆盖；其余 8.2 条目维持原状。

## 10. round15 修复（2026-11-26 19:00 轮次，基线 825ab421）

本轮主项：沙箱审计第二阶段（9.4 遗留第 ③ 项）。HEAD 未变（仍为
825ab421），直接在 round14 融合树上做；不含 round12/13 重基。本轮只改
`frontend/lib/harness/{core,sandbox_proot_provider,sandbox_provider,audit_log}.dart`、
`frontend/lib/agent/sandbox/sandboxed_shell.dart`、
`frontend/lib/harness/embedded_backend.dart`（另加本文档一节、conformance
G5c 7 条关卡、本地断言脚本两处），未动 `plugin_kernel.dart`、
`kernel_guard.dart`、`approval_gate.dart`、`security_policy.dart`、
`builtin_plugins.dart`、`im/*`。

### 10.0 审计结论（实证，旧行为）

| 缺口 | 旧行为 | 证据 |
|---|---|---|
| dispatch 层 deny/ask 无审计 | `ToolRegistry._policyCheck` 的 deny 决定只以 error 字符串回给调用方，不留审计；ask 获批（一次性凭据已消费）同样无记录；hook 为空时 ask 按拒绝处理完全无声 | 旧 `core.dart` `_policyCheck`（约 305–360 行）；`_requestToolApproval` 只在建单时记一条 approval 审计 |
| cube ask 缺口 | `SandboxedShell.denyCheck` 只查 deny；策略判 ask 的表达式直接执行，不建单、不消费一次性凭据 | `embedded_backend.dart` 构造注释“只查 deny：ask/auto 不建单、不消费一次性凭据（第二阶段再补 ask）” |
| proot 后端无 deny/审计 | `ProotSandboxProvider.exec` 不调 `checkDeny`、不 `fireAudit`；同接口的 Local 后端 round14 已接 | 旧 `sandbox_proot_provider.dart` `exec`（约 68–130 行） |
| 审计日志 append O(n) 且无轮转 | 每次 append 全量 `_readEvents()` 取尾 hash；`audit.jsonl` 只增不减 | 旧 `audit_log.dart` `append` |
| `SandboxAuditEvent` 两份同形实现 | `sandbox_provider.dart` 与 `sandboxed_shell.dart` 各一份，字段顺序靠人工保持一致 | round14 本文档 9.4 遗留；round14 断言脚本 §4 逐行比对两份 detail |

### 10.1 修复（新行为）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| dispatch 审计 | `ToolRegistry` 新增 `ToolPolicyAuditEvent{tool, decision, rule, detail}` + `ToolPolicyAuditCallback`；`_policyCheck` 在 deny / ask 获批 / ask 被拒时发事件（decision `'deny'`/`'ask_approved'`/`'ask_denied'`，rule 取 `matchedRuleId`，detail 为 `tool=… rule=… args=<前 160 字符>`）；allow、无 ask、read 级、自带守卫工具（shell/workspace.*，已有各自审计）、未接线时不发，避免日志洪水；回调包 try/catch，抛错不改变 `run()` 行为 | 无记录 |
| dispatch 审计接线 | `EmbeddedBackend` 构造：`tools.onPolicyDecision` 落盘 `category 'security'`、`action 'tool_dispatch_<decision>'`，ask_approved 记 decision `allowed`、其余记 `denied` | 未接线 |
| cube ask | `SandboxedShell` 新增 `SandboxAskCheck`（返 ask 规则 id 或 null）/`SandboxAskApproval`（返 bool）+ `askCheck`/`onAskApproval` 字段；`exec` 在 deny 预检之后、`_env!.exec` 之前插入 ask 流程：askCheck 抛错 fail-closed 记 `denied` 审计；命中 ask 时调 onAskApproval，hook 为空或返回 false 记 `denied` 审计并拒绝（无审批入口与已建单两种文案区分），返回 true 继续执行；askCheck 为空时行为与之前完全一致 | ask 直接执行 |
| cube ask 接线 | `EmbeddedBackend` 构造：`askCheck` 复评策略（仅 ask 时返 `matchedRuleId`）；`onAskApproval` → 新增 `_requestCubeApproval`（照抄 `_requestToolApproval`：grantKey `'cube|<表达式截 160>'`，先消费一次性凭据，否则建单 action `'执行表达式: $cube <前 80 字符>'` 并记 `cube_approval_required` 审计）；旧“第二阶段再补 ask”注释已更新 | 未接线 |
| proot 钩子 | `ProotSandboxProvider.exec` 照抄 Local 顺序：takeoverRefusal 之后、installed 检查之前加 Stopwatch + `checkDeny`，命中直接返回；尾部成功/失败收尾处加一条 `fireAudit`（fromCommand，tool `'shell'`，decision 按 ok 取 allowed/failed，exit 用真实 exitCode）；not-installed / `proot.run` 返回 null 的 early return 在执行体启动前，不记执行审计 | 无 deny、无审计 |
| 审计轮转 | `AuditLog` 新增 `AuditLog.forDirectory(Directory root, {maxFileBytes = 512KB})`；当前文件达到阈值时在串行链内轮转为 `audit-<yyyyMMdd-HHmmss>-<seq>.jsonl`，新文件先写轮转标记事件（category `'audit'`、action `'rotated'`、decision `'info'`、detail `'prev=<旧尾 hash> file=<旧文件名>'`、prevHash=旧尾 hash），哈希链跨文件不断；`all()`/`query()`/`stats()`/`verifyChain()`/`exportJsonl()` 按时间顺序读全部轮转文件 + 当前文件；`exportJsonl()` 改为导出全部文件拼接（旧版只导出当前文件） | 无轮转；导出只含当前文件 |
| append 去 O(n) | 尾 hash 缓存：懒加载时 RandomAccessFile 从尾部倒读最后一行非空行（单行超长/尾行损坏时全量读兜底）；append 成功更新缓存；importJsonl 每写一条后置空，写失败也置空 | 每次全量读文件取尾 hash |
| `SandboxAuditEvent` 单一真源 | canonical 类新增 `fromExpression` 工厂（shell 版语义逐字移植：tool `'cube'`、cwd `'.'`、provider `'isolate-cube'`、空表达式回落、首词截断 40）；删除 `sandboxed_shell.dart` 里的重复类与重复静态 helper；shell 侧加 `import` + `export … show SandboxAuditEvent`（export 本身不把名字带入本文件名字空间，只加 export 时 analyze 曾报 9 个错，补 import 后清零），`cube_shell.SandboxAuditEvent`（`embedded_backend.dart` 在用）继续解析；`fromCommand` 行为与 detail 格式逐字未动 | 两份同形实现，靠人工同步 |
| AuditLog 可测试性 | `audit_log.dart` 不再 import `store.dart`（后者经 path_provider 牵出 `dart:ui`，纯 Dart VM 无法加载）：旧构造 `AuditLog(store: store)` 保留、调用点不变，内部只取 `store.root`（`final Object? store` + dynamic 访问，刻意为之，见文件头注释）；轮转断言脚本因此可在纯 Dart VM 跑 | import store.dart，VM 无法加载 |

### 10.2 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_sandbox_audit_phase2_round15.dart` | ✅ **76 passed / 0 failed**（dispatch 审计：deny/ask 获批/ask 被拒/hook 为空/allow 不发/回调抛错不影响 run/未接线旧行为；proot 与 cube 链路因 import Flutter 只做结构断言） |
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_audit_rotation_round15.dart` | ✅ **167 passed / 0 failed**（无轮转一致性、多次轮转跨文件读取与标记核对、轮转后继续追加、import 后追加、fromCommand/fromExpression detail 逐字比对、结构断言） |
| `check_sandbox_audit_round14.dart`（已更新两处过时断言以反映统一后的状态：`_fireAudit` 出现 6→8 次；“两份 detail 行一致”改为唯一真源断言） | ✅ **118 passed / 0 failed**（原 116 + 新增 2） |
| `check_restore_dirty_round14.dart` / `check_kernel_guard_round13.dart` / `check_kernel_guard_round12.dart` | ✅ **95 / 110 / 46 passed，0 failed** |
| round2–11 回归 17 个 `_r12` 脚本 | ✅ **全部通过** |
| `node tests/conformance_0_0_41.mjs` | ✅ **40 passed / 0 failed**（33 → 40，新增 G5c 7 条关卡：dispatch 审计、接线、cube ask 钩子顺序与接线、proot 钩子、轮转、唯一真源） |
| `node frontend/tool/gen_mosaic_registry.mjs --check` | ✅ 通过（2 面板） |
| pytest 全套 | ✅ **262 passed / 8 skipped**（与 round14 基线逐项持平） |
| `flutter analyze`（全量） | ✅ **No issues found**（0 issues） |
| `flutter test` / Dart 编译 / 真机 | ❌ **未跑**（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；`flutter test` 尝试 1 次即在构建 native assets 阶段失败，未再反复试） |
| cube ask / proot exec 的**行为** | ❌ **未在 VM/真机跑到**（两文件 import Flutter，纯 Dart VM 无法加载；只做了源码结构断言 + analyze + 代码复核） |

### 10.3 仍然保留的诚实边界与已知局限

1. 尾 hash 缓存假设同一目录只有一个 `AuditLog` 实例；外部进程直接改写 audit 文件时缓存可能过期（写失败与 import 时会置空自愈，多实例并发不在契约内）。
2. ~~`importJsonl` 导入的事件仍不进哈希链（旧行为未变）：导入后下一 append 重新从磁盘读尾，链尾接在最后一条导入事件上，导入事件自身的 prevHash 不与链衔接，`verifyChain` 会在导入事件处按 legacy/断裂口径报告——与 round14 之前一致，未在本轮扩大范围。~~已由 round17 修复（见 §12；Dart 侧导入现重接链 + `originHash` 溯源。另：round16 运行记录称“importJsonl 实际经 append() 重新接链”只对 Python 侧成立，Dart 侧当时仍是直接写原始行，round17 核实后纠正于此）。
3. ~~dispatch 审计只覆盖 `run()` 层的策略决定：`run()` 捕获的工具执行异常仍只以 error 结果回给调用方，不另记审计（轨迹层记录结果）；`shell`/`workspace.*` 的 allow 决定不记（各自守卫只记 ask/deny，见 `_workspaceGuard` 与 `_shellExec`）。~~已由 round17 部分修复（见 §12：执行异常现记 `error` 审计；allow 决定现按抽样记。`shell`/`workspace.*` 自带守卫的 allow 仍不记，见 §12.4）。
4. cube ask 的 fail-closed 与 `onAskApproval` 抛错按 false 计，均经代码走读，未经真实表达式触发。
5. 脏标志启动标脏缓解（9.4 遗留）已由 round16 实现，见 §11；Pages 审批卡（语义待定夺）仍未做，见 10.4。
6. ~~`SandboxAuditEvent` 两份同形实现已合并，但三份 deny 正则的漂移点仍在（见 8.2 遗留）。~~已由 round17 收敛（见 §12：`PermissionPolicy.destructiveShellArgsPattern` 为唯一真源，Dart 两处直接引用、Python 侧同值，共享向量断言三处一致）。
7. `exportJsonl()` 改为全量拼接是行为变化：调用方原先只拿到当前文件，现拿到全部轮转文件 + 当前文件；备份/导出场景更完整。round17 已补按 id 去重约定（见 §12）：同一份导出重复导入再导出，结果不变（幂等）；增量同步场景仍需调用方按 id 去重（导出本身已去重一次）。

### 10.4 下一轮可做的

1. ~~脏标志启动标脏缓解（9.4 遗留第 ⑤ 项；需先定“启动即脏是否阻塞首轮挂载”语义）~~已由 round16 实现（见 §11；语义已定：首轮挂载不阻塞）。
2. Pages 审批卡 + `unapprove()`（需先定“批准是否等于置顶”语义）。
3. ~~沙箱审计第三阶段：dispatch 路径 ask 的 allow 决定抽样审计、proot 之外后端的审计覆盖核查、审计导出去重约定。~~已由 round17 实现抽样审计与导出去重（见 §12）；proot 之外后端的审计覆盖核查已由 round18 完成（见 §13）。
4. `PluginTier.parse` 未知值兜底 T1 的收紧（见 8.2 遗留）。

## 11. round16 修复（2026-11-27 05:00 轮次，基线 f1e5f6a6）

本轮主项：脏标志启动标脏缓解（9.4 遗留第 1 条、10.4 第 1 条；语义已定，
见 11.0）。HEAD 未变（仍为 f1e5f6a6），直接在新 main 融合树上做。本轮只改
`frontend/lib/harness/plugin_kernel.dart`（另加本文档一节、conformance
G5d 6 条关卡、本地断言脚本一处），未动其他文件（语音/Kokoro 文件与两个死
import 由另一并行 agent 处理）。

### 11.0 语义决策（已定，直接执行）

| 决策 | 内容 |
|---|---|
| 预检对象 | 快照只在内存、`_persistConfig` 只存 profile/home_patch，重启后磁盘上没有可恢复的“最新快照”——boot 的“最新快照”就是本次装配结果本身：`_applyProfile` 之后立即 `captureSnapshot('启动快照')`，再对它跑 `verifyDependencies()`（活态依赖核查）+ `_preflightSnapshot`（闭包预检，复用 round14 判定口径）。磁盘 profile 是启动目标态的唯一持久化形态；未注册插件的信号经 `_applyProfile` 返回值的 failedMounts 捕获（mount 本就报“未注册到内核目录”）。 |
| 首轮挂载不阻塞 | 预检在 `_applyProfile` 之后跑；脏门禁只在 `handle()` 入口；boot 直调 `_applyProfile` 不走 `handle()`，故脏态不可能卡住启动流程、不会死锁。脏门禁只拦 `handle()` 改动类动作，与 round14 §9 第 6 条宿主直连口径一致（宿主直调 `kernel.mount()` 等不受限）。 |
| 失败挂载可见 | 消费 `_applyProfile` 返回值：failedMounts/failedUnmounts 写入 journal + 发 `kernel.boot_mount_failed` 事件，不再丢弃；同时标脏（与 round14“任一变异阶段失败即置脏”同哲学：启动挂载失败留下的就是半态）。 |
| 出路 | 复用既有 `rollback`（回滚到启动快照）/ `resolve_dirty`；不新增出路。 |
| 不做跨重启持久化 | ~~`_persistConfig` 只存 profile/home_patch，扩展持久化超出本轮范围；文档诚实边界写明“重启仍失”（见 11.4）。~~已由 round18 实现（见 §14）；本轮范围当时未含持久化，语义仍按本节执行。 |

### 11.1 修复（新行为，全部在 plugin_kernel.dart 内）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| 启动快照 | `boot()` 在 `_applyProfile(reset: true)` 之后立即 `captureSnapshot('启动快照')`（约 977 行）；每次启动消耗 1 份快照 slot（上限 20 份），并发出 `kernel.snapshot` 事件 | 启动不留快照；启动后快照列表为空 |
| 启动预检 | 对启动快照跑 `verifyDependencies()`（约 980 行，发出 `kernel.dependencies_verified`）+ `_preflightSnapshot(KernelSnapshot.fromJson(bootSnapJson))`（约 981–982 行，复用 round14 判定口径；用 `fromJson` 重建对象，避免 `_kernelSnapshots.last` 在 `onHotEvent` 重入 capture 时错位） | 无预检 |
| 失败挂载消费 | `_markBootDirtyIfNeeded`（约 994–1092 行）：`_applyProfile` 返回的 failedMounts/failedUnmounts 不再丢弃，写入 journal、发 `kernel.boot_mount_failed` 事件（含 `failed_mounts`/`failed_unmounts`/`snapshot`/`dirty:true`）、标脏 | boot 直接 `await _applyProfile(reset: true)`，返回值丢弃，启动挂载失败静默 |
| 预检失败标脏 | 同一收口：verify/preflight 任一失败 → `_restoreDirty=true`、journal phase `'boot_dirty'`（failed_phase `'boot_verify'`）、发 `kernel.boot_dirty` 事件（含 `phase:'boot_verify'`/`errors`/`snapshot`/`dirty:true`） | 无 |
| journal 摘要扩展 | `_restoreJournalSummary()` 新增 `failed_mounts`/`failed_unmounts`/`boot_errors` 三键，缺省为空列表（旧调用方按 key 访问，不破坏；摘要仍是复制品，调用方改不动内账） | 摘要无这三键 |
| 脏原因 | `_restoreDirtyReason` 拼装失败明细（挂载失败列插件与错误、卸载失败同理、预检失败列 errors），`describe()`/`status`/facade `describe()` 原有 `restore_dirty`/`restore_dirty_reason`/`restore_journal` 字段直接复用，无需新增字段 | 无启动脏原因 |
| 脏门禁覆盖 | 启动脏态走同一 `handle()` 脏门禁：改动类动作被拒，仅 `rollback` 与 `resolve_dirty` 豁免；只读动作与 `invoke` 不拦截；宿主直调不受限 | 门禁只覆盖回退脏态 |
| 其余行为不变 | `_applyProfile` 逻辑未动（只改了文档注释：boot 不再忽略返回值）；`_setMode`/restoreSnapshot 未动 | — |

### 11.2 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_boot_dirty_round16.dart` | ✅ **95 passed / 0 failed**（§0 干净启动；§1 bundle 引用未注册插件→失败挂载可见+不阻塞；§2 apply 抛错→同上+resolve 清脏；§3 启动预检接线与灵敏度+模式裁剪场景真实行为；§4 脏门禁；§5 回滚到启动快照清脏；§6 resolve_dirty 清脏；§7 facade describe 脏字段；§8 journal 摘要新键结构） |
| `check_restore_dirty_round14.dart`（回归） | ✅ **95 passed / 0 failed**，与 round14 期望无冲突，**无需同步修正** |
| `check_kernel_guard_round13.dart` / `check_kernel_guard_round12.dart`（回归） | ✅ **110 / 46 passed，0 failed** |
| `check_sandbox_audit_phase2_round15.dart` / `check_audit_rotation_round15.dart` / `check_sandbox_audit_round14.dart`（回归） | ✅ **76 / 167 / 118 passed，0 failed** |
| round2–11 回归 17 个 `_r12` 脚本 | ✅ **全部通过** |
| `node tests/conformance_0_0_41.mjs` | ✅ **46 passed / 0 failed**（40 → 46，新增 G5d 6 条关卡：boot 消费 `_applyProfile` 返回值、启动快照预检接线顺序、预检失败发 `kernel.boot_dirty`、失败挂载发事件并写 journal、boot 内 `_restoreDirty = true`、journal 摘要新键；判定一律按调用点切片，不命中字段声明） |
| pytest 全套 | ✅ **262 passed / 8 skipped**（与基线逐项持平） |
| `flutter analyze`（全量） | ✅ **0 issues**（以最终整合为准；本轮改动文件不引入新问题） |
| `flutter test` / Dart 编译 / 真机 | ❌ **未跑**（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；同 round12/13/15 的诚实边界） |
| 启动预检失败分支（`kernel.boot_dirty` / failed_phase `'boot_verify'`）的行为 | ❌ **未在 VM 跑到**（经公开 API 在首轮启动不可达，见 11.4 第 1 条；只做了调用点结构断言 + `_preflightSnapshot` 本身由 round14 §5 覆盖） |

### 11.3 本轮实测的关键发现（模式裁剪在启动时不制造断裂）

断言脚本 §3 的原始设想是：bundle 同时含提供方与依赖方、模式只允许依赖方 → 提供方被模式裁剪卸载 → 依赖方断裂 → `kernel.boot_dirty`。实测推翻了该设想：`_applyProfile` 的 bundle 循环在挂载前就跳过未授权插件（`if (allowed != null && !allowed.contains(pid)) continue;`），提供方从未挂载；依赖方挂载时依赖校验失败，走失败挂载（`boot_apply`）而非预检失败。启动时 trim 循环无操作对象（`_nodes` 在首轮挂载前为空、bundle 循环又已跳过未授权插件），挂载时依赖校验保证已挂载集自洽。因此模式裁剪导致的依赖断裂在首轮启动是**结构上不可达**的，断言脚本改为断言真实行为（§3c），不伪造反例。

### 11.4 仍然保留的诚实边界与已知局限

1. 启动预检失败分支（`kernel.boot_dirty` 事件、journal failed_phase `'boot_verify'`、`boot_errors` 非空）**经公开 API 在首轮启动目前不可达**：bundle 跳过未授权插件 + trim 在启动时无操作对象 + 挂载时依赖校验保证已挂载集自洽，`verifyDependencies()` 与 `_preflightSnapshot(启动快照)` 在首轮启动恒通过（防御性纵深）。一旦未来出现启动后卸载/服务移除路径（例如插件在 apply 中卸载他方、trim 语义变化），该分支即生效，无需再改接线。`_preflightSnapshot` 本身的失败逻辑由 round14 §5（依赖缺失的快照被预检拒绝）覆盖；`verifyDependencies` 的灵敏度由本轮脚本 §3b（启动后卸载提供方→同一核查报断裂）覆盖；调用点由 conformance G5d 按顺序切片断言。
2. ~~跨重启持久化仍未做：脏标志只在内存，`_persistConfig` 只存 profile/home_patch；进程重启后旧脏态仍失，启动标脏只能发现**本次**启动的问题，不能恢复上次的脏态。~~已由 round18 实现（见 §14：脏态随 `_persistConfig` 落盘，启动时先恢复；快照本身仍只在内存）。
3. `failed_unmounts` 在首轮启动同样不可达：启动时 `_nodes` 为空，`_applyProfile(reset: true)` 的卸载循环不执行；journal 摘要含该键且恒为空列表（不编造）。`_applyProfile` 的 reset 循环另有一处潜伏问题未修（本轮范围外，见第 5 条）。
4. 预检是启动后快照的静态闭包检查，核实不了挂载时序：消费者在 bundle 内排在提供者之前时，消费者挂载失败走 `boot_apply`（失败挂载可见），不是 `boot_verify`——两条路径互补，不是漏网无声。
5. `_applyProfile(reset: true)` 的卸载循环未跳过已被父节点连带卸载的子节点（restoreSnapshot 阶段一有此跳过，`_applyProfile` 没有）：父子插件树 + reset 时，子节点卸载会返回 `ok:false`（“未挂载”）并记入 failedUnmounts。首轮启动 `_nodes` 为空，该循环不执行，故本轮未修；若未来出现二次 boot 或 reset 时已有节点，此处会误报启动卸载失败。
6. 每次启动固定消耗 1 份快照 slot 并发出 `kernel.snapshot` + `kernel.dependencies_verified` 事件：快照列表已满时启动快照会淘汰最旧一份；事件回放里每轮启动多两条记录。行为变化已如实记于此，调用方按 label `'启动快照'` 识别。
7. 回滚到预检失败的启动快照会被预检拒绝（fail-closed，不静默）：启动快照本身是破态时，rollback 不是出路，`resolve_dirty` 才是；回滚出路只对 `boot_apply` 脏态（失败挂载场景）有效。见断言脚本 §5/§6。
8. boot 只置脏、不清脏：干净启动不碰既有脏标志（新进程内初始即 false）；二次 boot 不在契约内，未测。

## 12. round17 修复（2026-11-27 19:00 轮次，基线 f1e5f6a6）

本轮主项：沙箱审计第三阶段（10.4 第 3 条）。HEAD 未变（仍为
f1e5f6a6），直接在 round16 融合树上做；两路并行 agent 实施、主 agent 整
合验证。本轮改 `frontend/lib/harness/{core,embedded_backend,
security_policy,approval_gate,audit_log}.dart`、`im/{approval,audit}.py`
（另加本文档一节、conformance G5e 7 条关卡、本地断言脚本两处，更新
`check_audit_rotation_round15.dart` §3 与
`check_sandbox_audit_phase2_round15.dart` §10 两处过时断言），未动
`plugin_kernel.dart`、`kernel_guard.dart`、`sandbox_provider.dart`、
`sandboxed_shell.dart`、`sandbox_proot_provider.dart`。

### 12.0 审计结论（实证，旧行为）

| 缺口 | 旧行为 | 证据 |
|---|---|---|
| dispatch allow 决定无审计 | `_policyCheck` 的 allow 决定直接 `return null`，不留事件；round15 以“避免日志洪水”为由不记 | 旧 `core.dart` `_policyCheck` 末尾；10.3 第 3 条 |
| 工具执行异常无审计 | `run()` 的 catch 只把异常转成 error 结果回给调用方，不另记审计 | 旧 `core.dart` `run()`（约 318–335 行）；10.3 第 3 条 |
| 导入事件不进链（Dart 侧） | `importJsonl` 直接写原始行，保留原 hash/prevHash；导入后 `verifyChain` 在导入事件处按断裂口径报告 | 旧 `audit_log.dart` `importJsonl`（约 640–690 行）；10.3 第 2 条原文 |
| 导入丢溯源（Python 侧） | `import_jsonl` 走 `append()` 重接链（新 id、新 hash），但丢弃原 hash，无法再溯源到导出方 | 旧 `im/audit.py` `import_jsonl` docstring“不保留原 hash” |
| 导出无去重约定 | `exportJsonl()` 全量拼接；同一份导出重复导入再导出会重复出现 | 旧 `audit_log.dart` `exportJsonl`；10.3 第 7 条 |
| deny 正则三处漂移 | `security_policy.dart` 的 default-deny-destructive-shell 用 `\bmkfs`（无尾边界，会拦 `mkfsfoo`）；`approval_gate.dart` 与 `im/approval.py` 用 `\bmkfs\b`（不拦 `mkfsfoo`）；同一条命令在三处判定不一致 | 三文件实测比对（见 12.3） |

### 12.1 修复（新行为）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| allow 抽样审计 | `ToolRegistry` 新增可调字段 `allowSampleEvery`（默认 100；`<=0` 关闭抽样；1 为每条 allow 都记）与计数器 `_allowSampleCount`；`_policyCheck` 末尾策略求值确为 allow 时计数，每 `allowSampleEvery` 条发一条 `ToolPolicyAuditEvent(decision: 'allow', rule: matchedRuleId, detail: canonical 形 + note `'sample=1/<n> #<count>'`)；ask 获批不计入分母；read 级、自带守卫工具、未接线不经过这里 | allow 无记录 |
| 执行异常审计 | `run()` 只把 `tool.execute(...)` 包一层 try/catch：执行抛错时先发 `ToolPolicyAuditEvent(decision: 'error', rule: '', detail 含工具名 + 异常 runtimeType + 异常文本前 120 字符）`，再 rethrow（外层 catch 仍转 `ToolResult.error`，行为不变）；lookup/参数校验/策略阶段的异常不发 error 事件 | 异常只转 error 结果 |
| dispatch 审计接线映射 | `EmbeddedBackend` 的 `onPolicyDecision` 回调由二元三元式改为 switch：`'error'` → action `tool_dispatch_error`、decision `failed`；`'allow'` → action `tool_dispatch_allow`、decision `allowed`；`'ask_approved'` → `allowed`；其余（deny / ask_denied）→ `denied`；action 保持 `tool_dispatch_<decision>` 原形 | ask_approved 记 allowed、其余记 denied；无 allow/error 映射 |
| 导入重接链 + 溯源（Dart） | `AuditEvent` 新增 `originHash` 字段（不参与 hash 计算与链校验；toJson 非空时写出，fromJson 读 `originHash`/`origin_hash`）；`append()` 的链逻辑抽为私有 `_appendChained(AuditEvent draft)`（串行链内取尾 hash → 轮转检查 → 写行 → 更新尾缓存 → 失败置空并 rethrow；`append()` 改为构造 draft 后调它，语义逐字不变）；`importJsonl` 改走 `_appendChained`：保留原 id/category/action/decision/actor/detail（仍先脱敏）/ts，`originHash` 记原 hash（原行无 hash 则 `''`），prevHash 取本地链尾、hash 重算；导入同样受轮转约束，量大触发轮转时链也不断 | 直接写原始行，不进链；导入后链断裂 |
| 导入溯源（Python） | `AuditEvent` 新增 `origin_hash`；`append()` 增加可选关键字参数 `event_id`/`origin_hash`（默认时行为与旧版逐字一致）；`import_jsonl` 透传原事件的 id 与原 hash（`event_id=event.id, origin_hash=event.hash`），docstring 更新为“重新接入本链（新 hash，保留原 id；原 hash 存入 originHash 溯源）”；注：Python 导入 ts 取追加时刻，不沿用原行 ts（与 Dart 保留原 ts 不同，两侧文档均已写明） | 新 id、新 hash，原 hash 丢弃 |
| 导出幂等约定 | 两侧 `exportJsonl()`/`export_jsonl()` 按 id 去重（首次出现为准）；不可解析行与 id 为空的行原样保留；文件不存在仍返回空串。约定写进方法注释与文件头：“同一份导出重复导入再导出，结果不变（幂等）” | 全量拼接，无去重 |
| deny 正则收敛 | `PermissionPolicy` 上加 `static const String destructiveShellArgsPattern`（三处共享唯一真源，注明 Dart 两处直接引用、Python 侧同值）；default-deny-destructive-shell 规则与 `approval_gate.dart` 的 `_forcedDenyCommand`（`RegExp(PermissionPolicy.destructiveShellArgsPattern)`）直接引用该常量；`im/approval.py` 的 `_FORCED_DENY_COMMAND` 同值编译 + 注释指明真源。模式取三处已有的严格形式 `\bmkfs\b`（`security_policy.dart` 原 `\bmkfs` 会误拦 `mkfsfoo`，现修正）；共享向量 12 条命令在 Dart VM 脚本与 Python 测试里逐字相同，三处判定一致 | 三份字面量各自维护，`\bmkfs` 有无尾边界不一致 |

### 12.2 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_sandbox_audit_phase3_dispatch_round17.dart` | ✅ **143 passed / 0 failed**（§1 allow 抽样：`allowSampleEvery=3` 时第 3/6 条 allow 发事件、其余不发、`<=0` 关闭、回调抛错不影响 run；§2 error 审计：execute 抛错发 error 事件且 run 仍返回 error 结果、lookup 失败不发；§3 deny 共享向量 Dart 两处一致；§4 结构断言：embedded_backend 新映射 + 三处引用；§5 旧行为回归 deny/ask_approved/ask_denied 不变） |
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_sandbox_audit_phase3_auditlog_round17.dart` | ✅ **63 passed / 0 failed**（§1 导入重接链与溯源：prevHash/originHash/id/ts/脱敏/其后 append；§2 导出→导入→导出幂等与坏行跳过；§3 大导入触发轮转后链仍完整；§4 originHash 序列化往返） |
| `check_audit_rotation_round15.dart`（已更新 §3 过时断言以反映重接链：legacy 1→0、其后追加 prevHash 为空串→等于导入事件 hash、新增带 hash 导入行 originHash 例） | ✅ **178 passed / 0 failed**（原 167 + 新增 11） |
| `check_sandbox_audit_phase2_round15.dart`（已更新 §10 过时断言以反映新映射：switch 映射三行存在；三处硬编码旧树路径指到当前树） | ✅ **76 passed / 0 failed** |
| `check_sandbox_audit_round14.dart`（回归） | ✅ **118 passed / 0 failed** |
| `check_restore_dirty_round14.dart` / `check_kernel_guard_round13.dart` / `check_kernel_guard_round12.dart`（回归） | ✅ **95 / 110 / 46 passed，0 failed** |
| round2–11 回归 17 个 `_r12` 脚本 | ✅ **全部通过**（见整合验证） |
| `node tests/conformance_0_0_41.mjs` | ✅ **53 passed / 0 failed**（46 → 53，新增 G5e 7 条关卡：allow 抽样字段与接线、error 审计接线、deny 唯一真源与三处引用、originHash 字段与导入重接链、导出幂等约定、Python 侧溯源字段与去重） |
| `node frontend/tool/gen_mosaic_registry.mjs --check` | ✅ 通过（2 面板） |
| pytest 全套 | ✅ **269 passed / 8 skipped**（262 → 269，新增 `test_im_audit.py` 7 条：导入重接链与 origin_hash、id 保留、无 hash 行、append 显式参数、originHash 序列化往返、导出幂等、导出直接去重；`test_im_approval.py` 共享向量扩展后 23 passed） |
| `flutter analyze`（全量） | ✅ **No issues found**（0 issues，最终整合重跑） |
| `flutter test` / Dart 编译 / 真机 | ❌ **未跑**（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；同 round12/13/15/16 的诚实边界） |
| `embedded_backend.dart` onPolicyDecision 回调**行为** | ❌ **未在 VM 跑到**（该文件 import Flutter，纯 Dart VM 无法加载；只做了源码结构断言 + analyze + 代码复核） |
| cube ask / proot exec 的**行为** | ❌ **未在 VM/真机跑到**（同 round15 的诚实边界） |

### 12.3 本轮实测纠正

1. **round16 运行记录关于 importJsonl 的说法只对 Python 侧成立**：round16 称“importJsonl 实际经 append() 重新接链，真正问题是溯源丢失而非不进链”——Python 侧 `im/audit.py` 的 `import_jsonl` 确实走 `append()`（新 id、新 hash，丢原 hash）；但 Dart 侧 `frontend/lib/harness/audit_log.dart` 的 `importJsonl` 当时是直接写原始行、保留原 hash/prevHash、不进链（本轮核实代码与 §10.3 第 2 条原文双重确认）。本轮真正修的是 Dart 侧的重接链，Python 侧补的是溯源保留（`originHash`），两者缺口不同、不可混为一谈；§10.3 第 2 条已据此划线更新。
2. **deny 正则漂移是实测差异，不是推测**：三处字面量逐字比对，`security_policy.dart` 的 `\bmkfs` 与另两处的 `\bmkfs\b` 在 `mkfsfoo` 上判定相反（前者拦、后者放）；共享向量含 `mkfsfoo → allow` 一条，收敛后三处一致。`echo mkfs` 在三处均为 deny（词边界内的 `mkfs` 本就是规则原意，未改）。
3. **`security_policy_test.dart` 脏行显示问题**：该测试的脏行 detail 在磁盘上实为 `password=p1`，期望 `'password=***'` 与脱敏行为一致；工具输出的显示层会把敏感值转写为 `password=<redacted>`，此前读到的 `password=<redacted>` 是显示层转写、不是文件内容——测试本身无问题，未改。

### 12.4 仍然保留的诚实边界与已知局限

1. allow 抽样只覆盖 `run()` 层策略求值过的 exec/write 级工具；`shell`/`workspace.*` 自带守卫的 allow 仍不记（各自守卫只记 ask/deny）。抽样事件在 `execute` 之前发出：若执行随后抛错，同一调用会同时留一条 allow 抽样事件与一条 error 事件——语义准确（先放行、后执行失败），不是重复记账。
2. error 审计只含异常 runtimeType + 前 120 字符（落盘前仍经 `SecretRedactor` 脱敏）；`CancelToken` 取消同样记 error（执行未完成即失败）。
3. 导入溯源只保留原 hash（`originHash`），不保留原 prevHash 与原文件来源；Dart 侧保留原 ts，Python 侧 ts 取追加时刻——两侧不一致已在各自文档写明，未强行统一（Python `append()` 的 ts 由调用时刻生成，改它牵连网关审计）。
4. 导出幂等只保证“同一份导出重复导入再导出，id 集合不变”；两次导入之间若有新事件追加，导出自然含新事件；轮转后导出仍按时间顺序拼接（轮转文件 + 当前文件）。
5. deny 收敛只覆盖破坏性 shell 三处；`super_agent.dart` 的 destructive 关键词表是风险分级用（非强制拒绝），未动。共享向量在 Dart 脚本与 Python 测试里各一份，需人工保持一致，未抽成单一文件（跨语言无共享常量文件）；改规则文本时三处同步改 + 跑共享向量。
6. ~~proot 之外后端（Local 等）的审计覆盖核查未做（10.4 第 3 条的后半句）；~~已由 round18 完成（见 §13；生产接线缺口已由 round19 实现，见 §15）。Pages 审批卡仍待“批准是否等于置顶”语义；`PluginTier.parse` 未知值兜底 T1 未动。
7. ~~脏标志跨重启持久化仍未做（11.4 第 2 条）；~~已由 round18 实现（见 §14）；`_applyProfile` 卸载循环潜伏问题仍未修（11.4 第 5 条）；~~`sidebar_drawer` 残留 4 个已删 key 的无害死映射仍未清；~~已由 round18 清理（见 §13）；`tga_glass.dart` 仍无引用者（round18 已复核：lib 内无引用者，文件保留、未接线，见 §13）。

## 13. round18 修复（2026-11-28 05:00 轮次，基线 f1e5f6a6）

本轮主项：沙箱审计第三阶段收尾——非 proot 后端审计覆盖核查（10.4 第 3 条后半句、12.4 第 6 条）+ sidebar 死映射清理（12.4 第 7 条前半句）。HEAD 未变（仍为 f1e5f6a6），直接在 round17 融合树上做；两路并行 agent 实施（本 agent 负责非 proot 后端审计覆盖 + sidebar 死映射清理）、主 agent 整合验证。本轮改 `frontend/lib/harness/{sandbox_provider,sandbox_proot_provider}.dart`、`frontend/lib/flai/flows/sidebar/screens/sidebar_drawer.dart`（另加本文档一节、本地断言脚本一处，更新 `check_sandbox_audit_phase2_round15.dart` §11），未动 `plugin_kernel.dart`、`kernel_guard.dart`、`core.dart`、`embedded_backend.dart`、`sandboxed_shell.dart`、`security_policy.dart`、`approval_gate.dart`、`audit_log.dart`。

### 13.0 审计结论（实证，旧行为）

| 缺口 | 旧行为 | 证据 |
|---|---|---|
| provider exec 无 ask | Local/Proot exec 只调 `checkDeny`；策略判 ask 的命令直接执行，不建单、不消费一次性凭据 | `sandbox_provider.dart` 的 `checkDeny` 是唯一预检；`sandbox_proot_provider.dart` exec（round15 只接 deny） |
| provider write 完全无策略检查、无审计 | Local/Proot `writeFile` 只做路径解析 + 写盘；deny/ask 规则对写路径不生效，写动作不留任何审计 | 两文件 `writeFile`（round17 前） |
| provider exec 错误分支无审计 | 平台不支持 / 工作区不可用 / cwd 越界 / shell 起不来 / 未安装 / `proot.run` 返回 null 均静默返回 error 结果，不记审计 | 两文件 exec 的 early return；round15 注释“执行体启动前不记执行审计” |
| 生产四后端已覆盖（核查结论，非缺口） | `_shellExec`：门禁前置 evaluate（deny/ask 记审计并拒绝）+ 6 处收尾 `_auditShellExec`（ssh/proot/real-shell/builtin，含 not-installed/run-null 的 failed、exit -1） | `embedded_backend.dart` `_shellExec`（约 4988–5470 行）；round14 断言 `_auditShellExec` 7 处 |
| cube 已覆盖（核查结论，非缺口） | `SandboxedShell`：deny + ask + 审计三钩子俱全 | `sandboxed_shell.dart` exec；`embedded_backend.dart` 构造接线 |
| ToolRegistry 五态已覆盖（核查结论，非缺口） | deny / ask_approved / ask_denied / allow 抽样 / error | `core.dart`；round17 |
| 注册表生产未接线（缺口，不在本轮文件范围） | `SandboxProviderRegistry` 在 lib/ 内除测试外无调用者；`EmbeddedBackend` 未向注册表注入任何钩子，provider 后端生产不可达 | 全树 grep：lib 内 `SandboxProviderRegistry(` 调用者 0 个（除定义本身） |

### 13.1 修复（新行为）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| provider exec ask | `SandboxProvider` 新增 `askCheck`/`onAskApproval` + `checkAsk()`（cube 同款语义：deny 之后、执行体之前；命中 ask 时调审批入口，入口为空或返回 false 记 denied 审计并拒绝，文案区分无入口/已建单；返回 true 放行；预检抛错 fail-closed）；Local 与 Proot exec 均在 `checkDeny` 之后接入；新增 `SandboxExecResult.askDenied` 工厂（status 仍为 denied） | ask 直接执行 |
| provider write 策略 + 审计 | 新增 `writeDenyCheck`/`writeAskCheck`/`onWriteAskApproval` + `checkWritePolicy()`（deny → ask；预检在路径解析之前）；新增 `SandboxAuditEvent.fromWrite` 工厂（tool `'workspace.write'`，first=文件名≤40，chars=内容长度，cwd=父目录，exit 0=已写/-1=未写，detail 与 `fromCommand` 同形）；Local 与 Proot `writeFile`：拒绝记 denied、成功记 allowed、越界/IO 失败记 failed，每次写恰一条事件；接管门禁不拦写（不变） | 写无检查、无审计 |
| provider exec 错误分支审计 | Local：平台不支持 / 工作区不可用 / cwd 越界 / shell 起不来走 `execFailed` 记 failed、exit -1；Proot：not-installed / `proot.run` 返回 null 走 `execFailed` 记 failed、exit -1；与生产 `_shellExec` 同款。round15“执行体启动前不记执行审计”的旧约定废止；接管拒绝仍不记执行审计（round14 链 C 断言不变），deny/ask 仍记 denied | 错误分支静默 |
| 注册表补齐 | 注册表新增 ask/写钩子持有字段 + setter（后设同步到当前后端，与 denyCheck/onAudit 同款）+ `_injectHooks` 注入；新增 `writeFile` 分发入口（委托当前后端） | 只有 deny/审计钩子、无写入口 |
| sidebar 死映射清理 | `_navGroupByLabelKey` 删 4 条（cognition/creator/customize/uiPlugins，37→33）；`_navFallbackZh` 的 uiPlugins 兜底随之删（表暂空）；其余 33 条不动。删除前提：4 个 key 在 `workspace_sections` 里无任何 NavItem 声明，`visibleNavKeys` 只做过滤（未知 key 跳过），故映射永不可达 | 残留 4 个已删 key 的死映射 |
| tga_glass | 核查：lib 内仍无引用者；文件保留、未接线（cosmo 新加组件，留待以后接线，未删） | 同前 |

### 13.2 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_sandbox_audit_backends_round18.dart` | ✅ **205 passed / 0 failed**（§1 exec ask 行为；§2 错误分支审计；§3 proot/基类/注册表结构；§4 写策略 + 审计行为与 fromWrite 元数据；§5 注册表注入行为；§6 sidebar 33 条 + tga_glass 无引用；§7 覆盖矩阵回归；§8 旧行为回归） |
| `check_sandbox_audit_phase2_round15.dart`（已更新 §11：fireAudit 1→2 处 + checkAsk 顺序断言） | ✅ **80 passed / 0 failed**（原 76 + 新增 4） |
| `check_sandbox_audit_round14.dart`（回归） | ✅ **118 passed / 0 failed** |
| `check_sandbox_audit_phase3_dispatch_round17.dart`（回归） | ✅ **143 passed / 0 failed** |
| `check_sandbox_audit_phase3_auditlog_round17.dart`（回归） | ✅ **63 passed / 0 failed** |
| `check_audit_rotation_round15.dart`（回归） | ✅ **178 passed / 0 failed** |
| `flutter analyze`（全量） | ✅ **No issues found**（0 issues） |
| pytest 全套 | ❌ **未跑**（本机无 pytest/venv；本轮未动任何 Python 文件，Python 行为不受影响；整合时由主 agent 在有 venv 的环境重跑） |
| `flutter test` / Dart 编译 / 真机 | ❌ **未跑**（同 round12/13/15/16/17 的诚实边界） |
| proot exec / cube / `EmbeddedBackend` 的**行为** | ❌ **未在 VM/真机跑到**（import Flutter；只做源码结构断言 + analyze + 代码复核） |

### 13.3 本轮实测纠正

1. **round15 关于 proot early return 的约定已废止**：round15 称 not-installed / `proot.run` 返回 null“在执行体启动前，命令未执行，故不记执行审计”——生产 `_shellExec` 对同一分支记 failed、exit -1，两层口径不一致。本轮统一为记 failed、exit -1（§10.1 的 proot 钩子行“不记执行审计”已过时，以本节为准；phase2 §11 已同步更新）。
2. **allow 抽样口径**：round17 的抽样只在 `ToolRegistry` 层（默认 1/100）。provider/cube/shell 的执行审计按 round14 约定每动作一条（allowed/failed），本轮未给 provider 加抽样——“allow 仍按抽样”指 ToolRegistry 层的抽样保持不变，不是把 provider 的逐条审计改成抽样。逐条审计是三层（shell/cube/provider）共用的执行审计契约，改抽样会改 audit.jsonl 的事件口径，须另议。
3. **sidebar 死映射是 4 个 key、5 行**：分组表 4 条 + 兜底表 uiPlugins 1 条；原分组表共 37 条（此前记录误作 36 条），现剩 33 条。4 个 key 的 NavItem 均不在 `workspace_sections` 声明里（`mosaic`/`sunRun` 是有声明但未进分组表的另一回事，走类型兜底，不动）。

### 13.4 仍然保留的诚实边界与已知局限

1. ~~**生产接线缺口**：provider 层的策略/审计 choke 点已补齐，但 `EmbeddedBackend` 尚未实例化 `SandboxProviderRegistry`、未注入 denyCheck/askCheck/onAskApproval/writeDenyCheck/writeAskCheck/onWriteAskApproval/onAudit——生产 exec 仍走 `_shellExec` 直调 SshSandbox/ProotSandbox/`_realShellExec`/内置解释器，provider 后端在生产上不可达。接线须另改 `embedded_backend.dart`（构造时建注册表、注册 local/proot 后端、注入与 cube 同款的策略回调与 `_auditShellExec`/`_auditCubeEvent` 同款的审计回调），并补 flutter 侧测试；本轮只证明 provider 层本身已就绪。~~已由 round19 实现（见 §15：构造时建注册表、安卓 exec 改走 `registry.exec`、写三钩子与审计过滤回调已注入；exec 三钩子按设计 §2.1 方案 A 保持 null，见 15.3 第 2 条）。
2. allow 抽样事件在 `execute` 之前发出（round17 既有语义）；provider 的 ask 获批后尾部审计仍按 ok 记 allowed/failed，不另记一条 ask_approved 事件——ask 获批在 provider/cube 层不留独立事件，与 cube 同款；五态区分只在 ToolRegistry 层。
3. 写审计的 `chars` 为待写内容长度（UTF-16 代码单元数），`first` 为文件名——内容本身绝不进审计；大文件写仍只记一条元数据事件。
4. （接续 12.4）~~Pages 审批卡仍待“批准是否等于置顶”语义；~~已由 round20 语义锁定并关闭（见 §16：批准只钉选版本，不动页面置顶；若用户另有产品意图，那是产品决策，留待他定夺）；~~`PluginTier.parse` 未知值兜底 T1 未动；~~已由 round20 修（见 §16：比较前统一大小写，与 Python 侧口径对齐）；~~脏标志跨重启持久化仍未做（11.4 第 2 条）；~~已由 round18 实现（见 §14）；~~`_applyProfile` 卸载循环潜伏问题仍未修（11.4 第 5 条）。~~已由 round20 修（见 §16：两处卸载循环加 `containsKey` 跳过，照抄 `restoreSnapshot` 阶段一同款）。

## 14. round18 修复（2026-11-28 05:00 轮次，基线 f1e5f6a6）

本轮主项：脏标志跨重启持久化（9.4 第 1 条、11.4 第 2 条、12.4 第 7 条遗留）。HEAD 未变（仍为 f1e5f6a6），直接在 round17 融合树上做；两路并行 agent 实施（本 agent 负责脏标志持久化；另一 agent 负责沙箱审计收尾 + sidebar 清理，见 §13）、主 agent 整合验证。本轮只改 `frontend/lib/harness/plugin_kernel.dart`（另加本文档一节、本地断言脚本一处），未动 `sandbox_provider.dart` / `sandbox_proot_provider.dart` / `sandbox_takeover.dart` / `sidebar_drawer.dart` / `tga_glass.dart`，未新增任何操作页面（万物皆插件 / Super agent 等核心功能无操作页，见 14.3）。

### 14.0 审计结论（实证，旧行为）

| 缺口 | 旧行为 | 证据 |
|---|---|---|
| 脏态只在内存 | `_restoreDirty` / `_restoreDirtyReason` 是纯内存字段；`_persistConfig` 只写 `profile` / `home_patch` / `updated_at` 三键；进程重启后旧脏态即失，启动标脏只能发现**本次**启动的问题 | `plugin_kernel.dart` 约 859–864 行字段注释“只在内存，进程重启即失——跨重启持久化未做”；`_persistConfig` 约 1174 行 |
| 清脏只清内存 | 三条出路（重试同一快照成功 / 回滚到备份成功 / `resolve_dirty` 显式确认）只把内存字段置回 false；磁盘上本就无脏键，无从谈清盘 | `resolve_dirty` 约 2045 行、`restoreSnapshot` 成功路径约 2377 行 |
| 快照仍只在内存 | 快照列表是进程内 `List<KernelSnapshot>`，不落盘；重启后磁盘上没有可恢复的“最新快照”，boot 的“最新快照”仍是本次装配结果本身 | round16 §11.0 预检对象决策；本轮未改（见 14.4 第 2 条） |

### 14.1 修复（新行为，全部在 plugin_kernel.dart 内，不另起文件，不新增类型）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| 脏态落盘 | `_persistConfig` 脏时多写一个 `restore_dirty` 键：`{dirty: true, reason, at, phase}`（`at` = 置脏时间 ISO 8601，`phase` = 置脏来源 `'boot'` / `'restore'`）；干净时不写该键——干净启动不留脏痕，清脏时同一收口把键清掉。写盘仍是原有 tmp+rename 原子写，失败时旧 `kernel_config.json` 完好，`profile` / `home_patch` 不受损 | 只写 profile/home_patch/updated_at |
| 启动恢复 | `boot()` 在 `readConfig()` 之后、首个 `_persistConfig`（`_applyProfile` 内）之前，先调 `_restorePersistedDirty(saved)` 恢复上轮脏态：`dirty==true` 且 `reason` 为字符串（可空）时恢复脏态、置脏时间与来源，journal phase 记 `'restored_dirty'`；恢复后内核仍脏，仍须 rollback 或 `resolve_dirty` 才能继续；本次装配本身干净时不发新的 boot 脏事件 | 重启后旧脏态即失 |
| 置脏收口落盘 | 启动标脏（`_markBootDirtyIfNeeded`，phase `'boot'`）由 `boot()` 在调用后收口 `if (_restoreDirty) await _persistDirtyState()`；回退失败（`_failRestore`，phase `'restore'`，现为 async、调用点 `return await`）在返回前 `await _persistDirtyState()` | 置脏不同步磁盘 |
| 清脏收口清盘 | `resolve_dirty` 显式确认、重试同一快照成功、回滚到备份成功三条出路，清内存脏态的同时 `await _persistDirtyState()`，把磁盘上的脏键清掉 | 清脏只清内存 |
| 落盘尽力而为 | `_persistDirtyState()` 包一层 try/catch：写盘失败只发 `kernel.dirty_persist_failed` 审计事件（含 error 与当时 dirty 值），不抛错、不回滚内存脏态、不挡启动与出路；调用方一次普通写盘（如 `set_patch`）即可恢复同步 | 无此收口 |
| 损坏脏记录 | `_restorePersistedDirty` 校验：`restore_dirty` 不是 Map、`dirty` 非 bool true、`reason` 非字符串时，按“干净”处理并记一条 `kernel.dirty_record_ignored` 审计事件，不抛错、不挡启动；`dirty==false` 或无该键时静默干净，不发事件。整文件 JSON 损坏时 `FileKernelPersistence.readConfig` 已回退空态（旧行为，本轮未改），只断言干净启动 | 无此校验 |
| 脏态可见 | `handle('describe'/'status')` 与 facade `PluginContext.describe()` 新增 `restore_dirty_at` / `restore_dirty_phase` 两个只读字段（干净时为空串）；原有 `restore_dirty` / `restore_dirty_reason` / `restore_journal` 字段不动 | 无脏时间/来源字段 |

### 14.2 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_dirty_persist_round18.dart` | ✅ **98 passed / 0 failed**（§0 干净启动不留脏痕；§1 置脏后持久化文件含脏标志与 reason/at/phase 且 profile/home_patch 不受损 + facade 字段；§2 新实例加载后脏态恢复端到端：修复 bundle 后仍恢复上轮脏态、脏门禁生效、resolve_dirty 后内存与磁盘同时清脏；§3 回退失败落盘 phase 'restore' → 重试同一快照成功清脏含磁盘、清脏后新实例启动干净；§4 回滚到备份成功清脏含磁盘；§5 损坏脏记录不挡启动：非 Map / dirty 非 true / reason 非字符串 → 干净 + ignored 事件、整文件 JSON 损坏 → 干净启动、dirty:false 显式干净不发事件；§6 失败写入不破坏原有持久化：写失败只记 dirty_persist_failed、内存脏态照常切换、磁盘旧文件完好、恢复写后一次普通写盘即同步；§7 facade describe 脏时间/来源） |
| `check_boot_dirty_round16.dart`（回归） | ✅ **95 passed / 0 failed**，与 round16 期望无冲突，**无需同步修正** |
| `check_restore_dirty_round14.dart`（回归） | ✅ **95 passed / 0 failed** |
| `check_kernel_guard_round13.dart` / `check_kernel_guard_round12.dart`（回归） | ✅ **110 / 46 passed，0 failed** |
| `node tests/conformance_0_0_41.mjs` | ✅ **53 passed / 0 failed**（G5d 6 条关卡仍过：`_markBootDirtyIfNeeded` 保持同步 `void` 签名，conformance 按 `'void _markBootDirtyIfNeeded('` 切片；落盘收口放 `boot()` 里 await，本轮改签名为 `Future<void>` 时 4 条 G5d 关卡曾失败，已改回——见 14.3 末条） |
| pytest 全套 | ✅ **269 passed / 8 skipped**（与 round17 基线逐项持平） |
| `flutter analyze`（全量） | ✅ **No issues found**（0 issues） |
| `flutter test` / Dart 编译 / 真机 | ❌ **未跑**（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；同 round12/13/15/16/17 的诚实边界） |

### 14.3 持久化约定（本节为规范，后续轮次按此执行）

1. **写盘时机**：脏态是 `_persistConfig` 写出的 `kernel_config.json` 里一个普通键，随每一次配置落盘同步写出——置脏收口（boot 标脏、回退失败）与清脏收口（三条出路）都经 `_persistDirtyState()` 落盘；其余写盘点（`_applyProfile`、`_setPatch` 的 bundle/home/profile 层）不感知脏态，只负责把当前内存脏态原样写回。干净时键不存在：磁盘上“无键”即“干净”，不要另写 `dirty:false` 占位。
2. **记录形态**：`restore_dirty = {dirty: true, reason: String, at: String（ISO 8601）, phase: 'boot' | 'restore'}`。`phase` 只记置脏来源，不记出路；`at` 只记置脏时刻，清脏不留痕。journal 不落盘：重启后恢复的脏态只有 reason/at/phase，journal 摘要只给 `phase: 'restored_dirty'` 的最小骨架（`failed_phase` 取回恢复的 phase，其余键为空），不伪造失败插件与目标快照。
3. **清脏收口**：三条出路共用同一约定——内存清脏 + `await _persistDirtyState()`，磁盘键随即消失；任一出路清脏后，再启动的新实例必干净（断言 §3 末条）。`resolve_dirty` 仍须 `trustedRoot` + 显式 `accept: true`；脏门禁仍只拦 `handle()` 改动类动作，宿主直调不受限（round14 §9 第 6 条口径不变）。
4. **损坏处理**：脏记录损坏（非 Map / `dirty` 非 true / `reason` 非字符串）→ 按干净处理 + `kernel.dirty_record_ignored` 审计事件，不抛错、不挡启动；`dirty==false` 显式干净，不发事件；整文件 JSON 损坏 → `readConfig` 回退空态，干净启动（旧行为）。写盘失败（磁盘满、权限等）→ 只记 `kernel.dirty_persist_failed` 审计事件，内存脏态照常切换，旧文件完好（tmp+rename 原子写）；恢复写能力后一次普通写盘即同步。
5. **恢复顺序**：`boot()` 必须在首个 `_persistConfig` 之前恢复脏态，否则装配落盘会把磁盘上的旧脏键冲掉（`_applyProfile` 写盘时内存脏态仍为 false）。恢复后若本次启动又标脏，新 reason/at/phase 覆盖旧值并落盘；本次启动干净时旧脏态原样保留，仍须出路清脏。
6. **不做**：~~快照仍只在内存（不落盘）；~~已由 round21 实现落盘（见 §17）；`restoreSnapshot` 变异开始时的瞬时置脏（“正在回退到快照 …”）不落盘——进程崩溃时它随进程消失，磁盘保留此前已落盘的脏态；不新增操作页面、不新增持久化文件、不新增类型。
7. **实现约束**：`_markBootDirtyIfNeeded` 保持同步 `void` 签名——conformance G5d 按字面 `'void _markBootDirtyIfNeeded('` 切片，改成 `Future<void>` 会使 4 条关卡的切片落到错误位置而失败（本轮实测）；落盘收口放 `boot()` 里 `if (_restoreDirty) await _persistDirtyState()`。`_failRestore` 改为 async 是安全的（无 conformance 切片命中它，调用点 4 处均已 `return await`）。

### 14.4 仍然保留的诚实边界与已知局限

1. ~~快照仍只在内存：重启后磁盘上没有可恢复的快照，恢复的脏态指向的目标快照 id 在新进程里不存在——重启后 `rollback` 不是出路，`resolve_dirty` 才是（与 11.4 第 7 条同理：回滚出路只对同进程内的 `boot_apply` 脏态有效；跨重启恢复的脏态，其 journal 只有最小骨架）。~~已由 round21 实现（见 §17：快照随 `_persistConfig` 落盘、启动时恢复，脏态 resume 的目标/预备份快照 id 一并落盘；重启后 `rollback` 回到出路，journal 恢复完整两 id）。
2. `restoreSnapshot` 变异开始时的瞬时置脏不落盘：进程恰在回退中途崩溃时，磁盘保留此前已落盘的脏态（此前干净则仍干净）；半回退的节点态随进程消失，重启后按磁盘 profile 重新装配——这是快照内存化的既有限制，不是本轮引入的新缺口。
3. 恢复的脏态不重放事件：上轮的 `kernel.boot_dirty` / `kernel.rollback_failed` 事件只在旧进程的事件流里（`kernel_events.jsonl` 会随 `readEvents` 回放进 `_seq`，但事件内容不重放为热事件）；新进程只恢复脏态本身，不补发旧事件。
4. `_applyProfile` 卸载循环潜伏问题仍未修（11.4 第 5 条）；`_setMode` 先赋值模式、后 `_applyProfile` 的顺序未动（9.4 第 4 条）。
5. 本轮未跑 `flutter test` / Dart 编译 / 真机（见 14.2）；断言脚本的临时目录删除需等未 await 的事件落盘（200ms 沉降 + 重试），属测试脚手架约定，不影响内核。

## 15. round19 修复（2026-11-28 19:00 轮次，基线 566d255c）

本轮主项：生产接线缺口修复（13.4 第 1 条遗留；设计见 `~/workspace/tangram-agent-work/round19_wiring_design.md`）。HEAD 已变（PR #7 合并，round16+17+18 已在 main，main 为 566d255c），在新 HEAD 完整下载树 `~/workspace/tangram-agent-566d255c/` 上做；实现分两路并行 agent（本 agent 负责接线实现；另一 agent 负责验证脚本编写与预跑，见 15.2）、主 agent 整合验证。本轮只改 `frontend/lib/harness/embedded_backend.dart`（另加本文档一节、本地断言脚本一处），未动 `sandbox_provider.dart` / `sandbox_proot_provider.dart` / `sandbox_takeover.dart` / `sandboxed_shell.dart` / `core.dart` / `security_policy.dart` / `proot_sandbox.dart`，未新增任何操作页面（万物皆插件 / Super agent 等核心功能无操作页）。

### 15.0 审计结论（实证，旧行为——设计 §1 逐条重核到新树）

| 断言 | 新树核实结果 |
|---|---|
| 注册表零生产调用者 | 属实：`embedded_backend.dart:70` import 了 `sandbox_provider.dart` 但全文件零引用；`frontend/lib` 内无任何 `SandboxProviderRegistry` / `SandboxTakeover(` / `LocalSandboxProvider(` / `ProotSandboxProvider(` 生产构造点；`proot` 仍是裸字段（:351） |
| 复用基础行号 | 与设计一致、未漂移：构造器 :109–167、ToolRegistry 接线 :113–114、cube 接线 :145–163、`_ensurePolicy` :7648、`_consumeGrant` :7669、`_requestToolApproval` :7704、`_requestCubeApproval` :7737、`_workspaceGuard` :7763、`_auditShellExec` :5471、`_auditCubeEvent` :5519 |
| exec/write 分发基线 | 与设计一致：`_shellExec` :4988、安卓 `proot.run(raw, cwd)` :5113、探针 :5743、`_realShellExec` :5855、`startDaemon` :6007；`sandbox_provider.dart` 1387 行、`sandbox_proot_provider.dart` 333 行、`security_policy.dart` 258 行 |
| 设计基线漂移 1：startDaemon | 设计以 f1e5f6a6 树为准称 startDaemon 有 `proot.run` 直接调用；新树里 startDaemon 已改走 `Process.start(proot.prootBin …)`，方法内无 `proot.run(` 调用（只剩 :6018 一条注释提及）。验证脚本 §6 该断言已改为锁定新树基线（方法内无 `proot.run(` 调用）；startDaemon 本轮不动，不得为满足旧断言而恢复调用 |
| 设计基线漂移 2：`proot.run` 的 stderr | 设计 §2.3 称 provider 的 stdout/stderr 是分开的；实测 `proot.run` 返回的 map 根本没有 `stderr` 键，只有合并后的 `stdout`（`proot_sandbox.dart:904`，`out + (stderrAll.isEmpty ? '' : '\n$stderrAll')`），故 provider 的 `stderr` 恒为空，转换时 stdout+stderr 合并与旧返回逐字一致（见 15.1） |

### 15.1 修复（新行为，只改 `embedded_backend.dart`）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| 注册表构造 | `EmbeddedBackend._` 内、紧邻 cube 接线之后：建 `SandboxTakeover`（`onAudit` → 新增 `_auditTakeoverEvent`，category `takeover`）并交给 `SandboxProviderRegistry`；`defaultKind` 按平台显式传入（安卓 proot、桌面 local）；安卓只注册 proot（宿主 toybox 永不参与执行），桌面注册 local（`store.sub('sandbox')` 为工作区）与 proot；工厂懒构造，不启动后端、不触发下载 | 注册表不存在，provider 后端生产不可达 |
| 写钩子注入 | `registry.onAudit = _auditProviderEvent`、`writeDenyCheck` / `writeAskCheck`（`policy.evaluate(tool: 'workspace.write', path: guestPath)`，deny/ask 时返回 `matchedRuleId`，否则 null）、`onWriteAskApproval = _requestWriteApproval`；四处按设计 §3.2 顺序赋值 | 均未接线 |
| exec 三钩子保持 null（方案 A） | `denyCheck` / `askCheck` / `onAskApproval` 本轮不赋值。原因见设计 §2.1：`_shellExec` 顶部已有唯一门禁（deny/ask 求值 + 一次性凭据消费 + 建审批单 + 审计），再接一道会双重门禁——已批准的命令在第二道门被拒、审批单重复创建、审计重复记。代码注释写明原因；验证脚本 §6 有反向断言（三处赋值不存在，全文件零提及） | ——（本轮新增决策，非旧行为） |
| 安卓 exec 改走注册表 | `_shellExec` 安卓分支：`proot.run(raw, cwd)` 改为 `registry.exec(raw, cwd: cwd)`，再经新增 `_providerExecToLegacy` 转回 legacy map；保留 `!proot.installed` 预检与 `_startLinuxInstall()` 分支、顶部策略门禁、`_auditShellExec`（provider 仍为 `proot`，仍是唯一 exec 审计方）；SSH 分支、桌面 `_realShellExec` 分支、内置解释器分支、`startDaemon` 与探针的 `proot.run` 直接调用一律不动 | 安卓分支直调 `proot.run` |
| 结果适配 | `_providerExecToLegacy`：成功/失败补 `cube: 'shell'`、`real: true`、`debian: true`，stdout 与 stderr 按 `proot.run` 同款拼法合并（stderr 为空不补空行）；接管拒绝 / 策略拒绝 / 未安装一律 `exit_code: -1`（与旧 failed、exit -1 同款，无需再传 `exitOverride`）；未安装补 `installing: false`；`proot.run` 返回 null 的旧“启动失败”分支由 status `error` + exit -1 覆盖，完整文案（含“请到「沙箱」页重新安装”）保留 | `proot.run` 的 map 原样返回 |
| 写入口与写审批 | 新增 `sandboxWrite(guestPath, content)`：唯一职责是委托 `registry.writeFile` 并原样返回结果；本轮不接待入调用方（调用方属于后续功能轮次）。新增 `_requestWriteApproval(guestPath)`：照抄 `_requestCubeApproval`，grantKey 用 `workspace|write|<guestPath>`（与 `_workspaceGuard` 同命名空间，互认凭据、不重复建单）；不得直接复用 `_workspaceGuard`（它在 ask 时抛 `WorkspaceGuardDenied` 而非返回 bool，复用会丢审批单） | 无 guest 写入口 |
| 审计映射 | 新增 `_auditProviderEvent`：`shell` 事件直接丢弃（exec 审计归 `_shellExec`），只放行 `workspace.write` 事件（category `security`、action `workspace.write`、decision 取事件 decision、actor `workspace`、detail 取事件 detail）；写盘失败绝不阻断执行（try/catch + 吞错，`fireAudit` 本身已吞回调抛错）。新增 `_auditTakeoverEvent`：租约事件（request/grant/release/expired，只含租约 id、持有人、原因标签、剩余秒数）落盘，category `takeover` | provider 审计无生产出口 |
| 状态透出（§3.6，可选，已做） | `_sandboxPolicy()` 返回值新增 `sandbox_provider` 键：`current_kind` / `available_kinds` / `takeover_active` / `last_switch_error` / `last_fallback_reason`（后两者仅在非空时出现）。只读同步快照，不调 `registry.status()`（后者会构造当前后端并跑自检，不宜放在每次查策略时跑）；不新增操作页面 | 无该键 |
| 已知行为变化 | 安卓分支改走注册表后，超 64K 的输出会被截断（provider 默认 `maxOutputChars` 65536，今天的 `proot.run` 不截断）；超时仍为 60 秒（provider 默认值一致）。桌面 exec 仍走 `_realShellExec`（local 后端与之不等价：无 cwd 追踪 / 环境注入 / Windows 支持 / bash 优先，补齐属后续任务，见 15.4） | 长输出不截断 |

### 15.2 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_sandbox_wiring_round19.dart` | ✅ **289 passed / 0 failed**（§0 前置 9；§1 注册表构造与注册 43；§2 钩子注入语义 17；§3 exec choke 点顺序 51；§4 写策略与写审计 61；§5 审计洁净 27；§6 接线源码结构断言 28；§7 proot 适配器结构 20；§8 默认策略求值 16；§9 脚本内回归 17） |
| 预跑（接线落地前） | ✅ **274 passed / 15 failed，失败全部在 §6**（接线未落地；其中 1 项为 startDaemon 设计基线漂移，见 15.0，已修正断言为新树基线） |
| `flutter analyze`（新树 frontend 全量） | ✅ **No issues found**（0 issues）。注：新树刚下载、`frontend/.dart_tool/package_config.json` 不存在，首次 analyze 报 30519 issues 均为包解析失败；已把旧树 f1e5f6a6 的 package_config.json 拷到新树 `.dart_tool/` 后重跑（两树 `pubspec.yaml` 相同，`tangram` 的 rootUri 为相对路径 `../`，拷后解析正确）。该文件属构建期生成物，不进补丁 |
| 既有回归同步修正 | ✅ **无需修正**：`tests/conformance_0_0_41.mjs` 只引用未改动的 `sandbox_provider.dart`；kokoro 语音脚本（`check_voice_provider_kokoro_round16.dart`）无任何 sandbox/`_shellExec`/`_sandboxPolicy` 引用；无其他既有 Dart 脚本引用已改的 `proot.run(raw, cwd)` 调用点 |
| pytest 全套 / conformance / 既有 VM 回归脚本 | ⏳ **本 agent 未跑，由主 agent 在 sweep 里跑**（设计 §5 §9 同款分工；不谎称跑过） |
| `flutter test` / Dart 编译 / 真机 | ❌ **未跑**（llamadart 的 `.so` 是 arm64、宿主是 x64，原生资产构建失败，环境限制；同 round12/13/15/16/17/18 的诚实边界）。Dart VM 断言只覆盖 `sandbox_provider.dart` 可加载的部分；proot 适配器只做源码结构断言；`EmbeddedBackend` 本身的行为（构造接线、安卓分支转换、写入口）由 §6 结构断言 + analyze + 代码复核覆盖，未在真机上跑过 |

### 15.3 本轮实测纠正

1. **startDaemon 基线漂移**（见 15.0）：设计 §6 的“startDaemon 的 `proot.run` 直接调用仍存在”在新树上不成立（已改走 `Process.start(prootBin)`）。验证脚本该断言已改为锁定新树基线（方法内无 `proot.run(` 调用）+ 仍直连 proot、不走 `registry.exec`；实现未动 startDaemon。
2. **exec 三钩子保持 null 是有意为之，不是漏接**：任务原文的“注入回调”按设计 §2.1 方案 A 执行——只适用于写路径与未来直接调用方，不适用于 exec 路径。机械地把 exec 三钩子也接上会制造双重门禁回归（已批准命令被第二道门拒绝、审批单重复创建）。脚本 §6 的三处反向断言是硬性门禁，后续若改方案 B，必须同步删掉 `_shellExec` 的预检并重做审计归属，不可只改一半。
3. **注册表字段必须叫 `registry`**：验证脚本 §6 按字面断言 `registry.onAudit =` / `registry.exec(` 等赋值与调用形态；字段若叫 `sandboxRegistry`，`sandboxRegistry.onAudit` 含的是大写 `Registry.onAudit`，断言会失败。字段已定名为 `registry`（`EmbeddedBackend` 内无同名成员，不冲突）；三处 exec 钩子的零提及断言要求代码与注释里不得出现 `registry.denyCheck` / `registry.askCheck` / `registry.onAskApproval` 字面串，本轮注释已避开该写法。
4. **审计映射的首现位置**：`_auditProviderEvent` 在文件里的首次出现是构造处的赋值行，脚本 §6 取首次出现后 2000 字符断言 `workspace.write` 分流与 `'shell'` 丢弃；赋值行后紧跟的注释已同时写明这两处分流，断言通过不依赖方法体位置。
5. **格式**：`dart format` 对 `embedded_backend.dart` 全文件本就报 changed（旧树同文件同样报 changed，属既有格式漂移）；本轮新增的 5 处格式点已按 formatter 偏好改过，剩余 diff 均在既有代码里，未做全文件重排（避免无关大 diff）。

### 15.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（见 15.2）；安卓真机行为（proot 安装、rootfs 执行、接管租约的实际触发）仍需真机验证，本文不声称已验证。
2. `sandboxWrite` 本轮只新增方法、不接待入调用方；写钩子的真实效果（deny/ask/审计）在生产上要等第一个调用方接入后才有实际流量；不得为“证明写通”而临时接一个真实写调用方。
3. 桌面 exec 仍走 `_realShellExec`：`LocalSandboxProvider` 与之不等价（无 cwd 追踪、环境注入、Windows 支持、/bin/bash 优先），补齐属后续任务（设计 §7 第 1 条）；local 后端目前仅服务写路径与未来调用方。
4. 超 64K 输出截断是已知行为变化（见 15.1）；实现轮次已确认无既有测试与终端用例依赖超 64K 的 proot 输出（conformance 与既有脚本无相关引用；终端用例未经真机核对）。
5. 方案 B（门禁迁入 provider）与 `SshSandboxProvider`、`sandboxWrite` 第一个真实调用方、`tga_glass.dart` 接线均不属于本轮（设计 §7）。
6. 接管期间的 exec 拒绝是设计目的（租约只在用户主动发起的 QR 登录 / 2FA / 手动调试期间生效）；不需要 exec 的入站回复照常发送，审批只覆盖主动外发（round8 教训的边界未动）。

## 16. round20 修复（2026-11-29 05:00 轮次，基线 b3fb896e）

本轮主项：LocalSandboxProvider 与 `_realShellExec` 的等价性补齐 + 桌面 exec 阶段 1 切换 + `sandboxWrite` 第一个真实调用方 + 顺带小项 A/B/C（设计见 `hidden_files/round20_local_provider_design.md`）。HEAD 在轮内未变（仍为 b3fb896e；round19 内容已由 cosmo 的分支守卫工作流以两提交形式入 main，见设计 §0.1）。本轮只改 5 个源码文件 + 本文档一节，未动 `sandbox_proot_provider.dart`、`sandboxed_shell.dart`、`core.dart`、`security_policy.dart`、`proot_sandbox.dart`、`im_service.dart` 与 Python 侧；不新增任何操作页面。

### 16.0 设计与实现对照（缺口 G1–G15 的落点）

| 缺口 | 本轮落点 |
|---|---|
| G1 bash 优先 | `SandboxProvider.pickHostShell`（纯静态：Windows 恒 cmd.exe、Android `/system/bin/sh`、POSIX bash→sh→null）+ `hostShell()` 薄包装（每次 exec 实时探测）；`EmbeddedBackend._pickShell` 改为委托（行为不变，`startDaemon` 的 shell 选择随之统一） |
| G2 cwd 追踪 | `buildCwdTrackingScript` / `parseCwdTracking`（与 `_realShellExec` 同形）+ `newCwdMarker()`；Local exec 用 marker 脚本执行、解析得新 cwd（相对化到工作区，沙箱外保留绝对路径） |
| G3 环境注入 | `Process.start(environment: {HOME: 工作区, TERM: xterm-256color, LANG: C.UTF-8, PS1: 'tga@sandbox:\w$ '}, includeParentEnvironment: true)`，与 `_realShellExec` 逐字一致 |
| G4 Windows 支持 | `buildWindowsTrackingScript`（候选 A：`call` 重解析）+ Local exec Windows 分支 + `selfCheck`/`status` 改报 picked shell；**只落实现，阶段 1 不切换**（Windows 桌面仍走 `_realShellExec`，阶段 2 条件见 16.4） |
| G5/G9 不可用状态 | 新 status `'unavailable'`（无 shell / 工作区不可用 / cwd 解析失败或不存在 / 启动失败）；`_shellExec` 桌面分支见 `'unavailable'` 即回退内置解释器（与 `_realShellExec` 返回 null 同款）；`_providerExecToLegacy` 不新增 case，走 `default` 分支 |
| G6 64K 截断 | 已知行为变化（同 round19 安卓分支）：桌面 exec 改走注册表后超 64K 输出会被截断；已 grep 确认无桌面测试/终端用例依赖 >64K 输出（见 16.2） |
| G7 输出合并 | `SandboxExecResult` 仍分离返回 stdout/stderr；`_providerExecToLegacy` 按同款拼法合并，终端无感；新脚本 §5 断言合并一致性 |
| G8 cwd 工作区外 | exec 的 cwd 允许绝对路径在工作区之外（`resolveLocalPath(allowOutside: true)`）；文件操作仍保持禁闭（`allowOutside: false`）。**行为变化**：旧回归脚本 `check_sandbox_provider_round10(_r12).dart` 与 `check_sandbox_audit_backends_round18.dart` 的“cwd `../` 拒绝”断言已按新契约更新（见 16.2） |
| G10/G11 超时/退出码/编码 | 不变（60 秒 / sigkill / 124；marker rc；allowMalformed；排空各 3 秒），锁定回归 |
| G12 状态报告 | `status()` 的 `'shell'` 改为 `hostShell()` 实时值（无 shell 时 `'none'`）；`selfCheck()` 先拦 Android（恒 ok:false），再查 picked shell 存在 |
| G13 export 前缀 | 不动：随命令串进入，POSIX 下 shell 原生处理；cmd 下失效是既有行为，不修 |
| G14/G15 审计/门禁 | 不变：exec 审计仍归 `_shellExec`（provider 的 shell 事件由 `_auditProviderEvent` 丢弃）；exec 三钩子保持 null（方案 A），门禁仍在 `_shellExec` 顶部 |
| D1 guest 路径统一 | `resolveLocalPath`（规范形 `'/workspace/<rel>'` 去前缀；相对路径 → 工作区内；`'..'` 穿越 → null）；Local 的 `readFile`/`writeFile`/`listDir` 改用它（`allowOutside: false`）；相对路径的两后端分歧保留现状、文档明示 |
| D2/D3 重复实现去重 | `_pickShell` / `_shellQuote` 委托 `SandboxProvider.pickHostShell` / `SandboxProvider.shellQuote`（逐字一致） |

### 16.1 修复（新行为）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| 桌面 exec 阶段 1 切换 | POSIX 桌面（Linux/macOS）改走 `registry.exec`；Windows 桌面仍走 `_realShellExec`；`'unavailable'` 回退内置解释器；审计 provider 仍记 `'real-shell'` | 桌面 exec 全走 `_realShellExec` |
| `_providerExecToLegacy` 的 `debian` 参数 | 新增可选参数 `bool debian = false`；安卓调用点传 `true`，桌面调用点不传 | 三处分支硬编码 `'debian': true` |
| `sandboxWrite` 第一个真实调用方 | `_deviceFile` 的 `write` 动作接 `sandboxWrite`（guestPath 由 host 路径去 `'$root/'` 前缀推导，规范形 `'/workspace/<rel>'`；grantKey `'workspace\|write\|/workspace/<rel>'`；成功返回保持 `{'path': host 绝对路径, 'written': 字节数}`）。**行为变化**：新增策略门禁（写 `.ssh/`、`.env`、`.pem` 等 deny 路径将被拒绝，今天直接写成功；ask 路径建审批单、批准后重试成功）与写审计（每次写恰一条 `workspace.write` 事件）。**诚实限定**：round19 设计 §2.6 的“批准一次互认”只在调用方传同一 guest 路径时成立——`_workspaceGuard` 的调用方传 host 路径，key 形不同，两者不互认是已知现状，本轮不动（改 `WorkspaceMappingService` 的传参是另一轮次的决定） | 写动作无任何门禁、无审计，直接 `writeAsString` |
| 小项 A：`_applyProfile` 卸载循环 | reset 循环与 mode-trim 循环在 `unmount` 前加 `if (!_nodes.containsKey(id)) continue;`（照抄 `restoreSnapshot` 阶段一同款跳过）：父节点卸载递归连带卸载子节点后，轮到子节点时不再误报“插件 X 未挂载”进 `failedUnmounts` | 首轮启动 `_nodes` 为空故潜伏；模式切换卸载父子插件时误报失败 |
| 小项 B：`PluginTier.parse` | 比较前统一大小写（wire 大写比对、枚举名小写比对），保留 `third_party` 别名；Python 侧不动（`'t0'`/`'SYSTEM'` 等变体不再误落 official，与 Python 侧 `_normalize_tier` 口径对齐） | 大小写敏感：`'t0'` 误落 official（降级、fail-closed，但与 Python 行为不一致） |
| 小项 C：Pages 审批卡语义锁定 | **零行为变化**：`approve()` 注释补一句“批准只钉选版本，不动页面置顶（`pinned`）；列表置顶是独立开关”；语义锁定——`pinned`（列表置顶）与 `pinnedVersion`（分享/默认读版本）是两个正交标志，批准 = 钉选版本是既定语义；§13.4 #4 的此条划线关闭。若用户另有产品意图（批准同时置顶列表），那是产品决策，留待他定夺 | 注释未写明；三轮遗留问题未划线 |

### 16.2 本轮验证结果

| 验证 | 结果 |
|---|---|
| 新 Dart VM 断言脚本 `~/workspace/tangram-agent-work/check_local_provider_round20.dart` | ✅ **302 passed / 0 failed / 5 skipped**（§0 前置 10；§1 shell 选择 22；§2 cwd 追踪 40；§3 环境注入 25；§4 Windows 18；§5 输出/超时/退出码 30；§6 不可用状态 22；§7 guest 路径统一 30；§8 切换与接线 35；§9 默认策略求值 18；§10 小项 35；§11 脚本内回归 17；定稿 302 项 vs 设计约 293 项，+9 为新增的锁定断言——marker 存在性与含引号目录 2 项、§3 环境 1 项、§8 的 `'unavailable'` 独立存在断言 1 项、§10 的 null 允许集对照与 Pages 否定用例 5 项） |
| 预跑（实现落地前） | ✅ **167 passed / 136 failed / 5 skipped**，失败集中在 §1 部分（17）、§2（28）、§3（13）、§4 结构（17）、§6（11）、§7 部分（23）、§8（17）、§10（9：trim 循环误报 + tier 大小写 + Pages 注释）、§11（1：`/workspace/...` 写）；§0、§5、§9 通过。设计称 §2“全部失败”、§10“全部失败”是约数：§2 里 echo/exit 码等既有行为仍通过，§10 里 Pages 锁定行为预跑即通过（行为本就如此，改动只有注释） |
| 预跑后修正的脚本问题（非生产问题） | ① 设计称 trim 断言用 `handle('mount')` 挂 parent+child——实核 `handle('mount')` 不转发 `parentId`，脚本改用 `kernel.mount(..., parentId: ...)` 直接挂载，行为等价；`handle('set_mode')` 须传 `trustedRoot: true`（改动类动作须由 UI 发起），否则门禁先拒、trim 缺陷测不到。② 新 helper 在实现前不存在，直接引用会在预跑时编译失败，故脚本对 8 个新静态方法经 `dart:mirrors` 反射调用，缺失时记为失败断言（实现后同一调用走通） |
| pytest 全套（树根） | ✅ **269 passed / 8 skipped**（与基线持平） |
| `flutter analyze` | ⚠️ **lib 0 issues；frontend 全量 2 issues，均为 main 上已有的远程测试文件过期**：`test/plugin_kernel_test.dart:32` 与 `test/plugin_kernel_hotswap_test.dart:29` 仍写 `final CapabilitySeam s = ctx.seam(...)`，而 round13 已把 `ctx.seam()` 改为只返回只读 `SeamView`（`plugin_kernel.dart:337-340`）；566d255c 树里的本地改版测试文件已修过这两处，故上轮全量 0 issues；新树保留的是远程 pristine 版。本轮未动 `seam()` 与这两个测试文件（测试文件不进源码-only 补丁，修复归属由主 agent 定夺）；本轮改的 5 个源码文件 0 issues |
| conformance（本地新版 53 项） | ✅ **53 passed / 0 failed**（566d255c 树里的本地新版脚本，root 指向新树；临时拷入新树 `tests/` 跑完即删，未写入树内） |
| conformance（远程版 30 项） | ⚠️ **28 passed / 2 failed**，失败的 2 条是远程脚本的过时断言（非回归，见 round20 下载核查）：`handle 透传 caller` 仍期望 `kRootCaller`（现行代码用 `kUntrustedCaller` + `trustedRoot`）、`装插件前自动快照已接线` 仍期望 `snapshots.create`（现行代码用 `onBeforeMount` + `snapshots.handle('create')`） |
| Dart VM 回归 sweep（31 个脚本，真实退出码） | ✅ **全部 rc=0**：新脚本 302/0；round19 接线 289/0；dirty-persist 98/0；backends 210/0（原 205 + 新增 5：root 越界 unavailable 断言，见下）；boot 脏 95/0；Kokoro 55；restore 脏 95/0；审计 round14 118/0；phase2 80/0；轮转 178/0；dispatch round17 143/0；auditlog round17 63/0；kernel guard round13 110/0、round12 46/0；sandbox_provider round10 78/0（+ r12 版 78/0）；round2–11 回归 17 个 `_r12` 脚本全部 rc=0 |
| 既有回归脚本同步修正（G8 契约变更） | ✅ **3 个本地脚本按新契约更新**（生产行为是设计定稿的 G8 修复，不是回归）：`check_sandbox_provider_round10(_r12).dart` 与 `check_sandbox_audit_backends_round18.dart` 的“exec cwd `../` 拒绝”断言改为“`../` 解析到工作区父目录、存在即执行、记 allowed 审计”，并新增“`..` 越过文件系统根 → `'unavailable'` + 恰一条 failed 审计”断言。文件操作（writeFile/readFile/listDir）的 `..` 穿越拒绝断言未动、仍通过 |
| G6（64K 截断）确认 | ✅ **无桌面测试/终端用例依赖 >64K 输出**：grep `65536`/`maxOutputChars`/`truncated` 覆盖 `frontend/lib`、`frontend/test`、`backend/`、`tests/`——相关引用只在 provider/测试与既有上限逻辑（artifacts 列表上限、MCP 分页、local_search limit），无终端用例取 >64K 的 shell 输出；`sandbox_provider_round10` 的 100000 字符截断断言仍通过 |

### 16.3 本轮实测纠正（设计基线漂移，均已核实）

1. **marker 脚本的尾换行**：`buildCwdTrackingScript` 与 `_realShellExec` 同形的 `printf "\n<marker>..."` 会在可见输出后多一个尾换行（`echo hello` → `'hello\n\n'`）——两条路径共有、既有表现，不是 round20 回归；新脚本 §2/§5 按此真实语义断言。后轮若改须两处同改，本轮保持等价。
2. **PS1 注入不可观测**：非交互 bash 启动时会主动 unset PS1（`printenv PS1` 不存在、Python `os.environ` 取不到；dash 可见），故 `echo $PS1` 永远测不到注入值——与 `_realShellExec` 同款不可观测，不是注入缺失；注入本身以源码断言覆盖（环境表与 `_realShellExec` 逐字一致）。
3. **`'..'` 的语义**：`allowOutside: true` 下 `'../'` 只出工作区一级是合法 cwd（与 `cd /tmp` 同款，G8 修复）；解析失败只发生在 `'..'` 越过文件系统根时。设计 §2.2 的“`..` 穿越工作区边界 → `'unavailable'`”按此理解：越界指越过文件系统根，不是越过工作区边界。
4. **`resolveLocalPath` 的实现修正**：初版先剥 `'/workspace/'` 前缀再归一化，`'/workspace//a.txt'`（双斜杠）会误判为宿主绝对路径而返回 null；已改为先归一化、再认规范形（绝对路径归一化后首段为 `workspace` 即工作区映射），新脚本 §7 覆盖。
5. **Windows 分支的 `_deviceFile` 锚定**：全文件第一个 `"case 'write':"` 不一定是 `_deviceFile` 的，§8 断言改为先锚定 `_deviceFile` 方法再取 write case；`'/workspace/'` 字面串断言改为 `'/workspace'`（实现写 `'/workspace/$rel'`，其后无闭合引号）。

### 16.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；Dart VM 断言只覆盖 `sandbox_provider.dart`、`plugin_kernel.dart`、`plugin_tier.dart`、`pages_repository.dart` 可加载的部分；`EmbeddedBackend` 本身的行为（桌面切换、`'unavailable'` 回退、`_deviceFile` 接线）由 §8 源码结构断言 + analyze + 代码复核覆盖，未在真机上跑过。
2. **Windows 阶段 2 未切**：cmd marker 语法（`buildWindowsTrackingScript`，候选 A）未经任何 Windows 宿主验证；阶段 2 须在真实 Windows 宿主或 CI `windows-latest` runner 上实测三条（`cd 子目录` 后 `%CD%` 为新目录；`exit 3` 后 `%ERRORLEVEL%` 为 3；命令输出含 `%` 不被破坏），任一失败 → 阶段 2 推迟，Windows 继续 `_realShellExec`。新脚本 §4 的 5 项 Windows 行为断言记为 skip，不计入通过。
3. 64K 截断是桌面已知行为变化（见 16.0 G6）；终端用例未经真机核对。
4. `flutter analyze` 全量 2 issues（远程测试文件过期，见 16.2）与 conformance 远程版 2 条过时断言（见 16.2）均是 main 上已有的 stale 状态，不是本轮回归；修复归属由主 agent 定夺（测试文件不进源码-only 补丁）。
5. export 前缀在 cmd 下的既有失效（`_realShellExec` 今天亦然），本轮不修。
6. 推送路径：本轮只实现、不写远程（不建分支、不建 PR、不 push、不调合并 API）；cosmo 的 CI 分支守卫（`.github/workflows/auto-merge-branches.yml`）会把非 main 分支自动 squash 合并进 main 并删除分支，推送方式与“提交信息 20 字以内”规则在新路径下的适用性须主 agent 复核（合并提交文案是 CI 固定文案，不由我方控制）。
7. 本轮不做（设计 §4 D–K，同样是审计结论，写在这里免得后轮重复扫）：D allow 抽样口径已定（round17 只在 `ToolRegistry.run()` 层，provider/cube/shell 逐条审计是 round14 契约；统一三层口径会改 `audit.jsonl` 事件口径，须另议）；E `_setMode` 赋值顺序（改顺序需失败回滚语义设计）；F ~~快照落盘（大项）；~~已由 round21 实现（见 §17）；G deny 收敛三处同步（跨语言常量同步，需人工三处同改）；H 导入溯源 `originHash` 不含 prevHash/来源、Python/Dart ts 不一致（已文档写明，未强行统一）；I 方案 B / `SshSandboxProvider` / `tga_glass` 接线（方案 B 仅当出现第二个绕过 `_shellExec` 的 `registry.exec` 调用方时再评估）；J sidebar 死映射（已由 round18 清理）；K error 审计 `CancelToken` 记 error（已定行为）。

## 17. round21 修复（2026-11-29 19:00 轮次，基线 e4a84723dcb1）

本轮主项：内核快照落盘（14.4 第 1 条遗留；设计见 `~/workspace/goals/tangram-agent-optimization-and-testing/hidden_files/round21_audit_design.md`）。HEAD 未变（仍为 e4a84723dcb1，round20 已完整入 main），在树 `~/workspace/tangram-agent-e4a84723/` 上做。本轮只改 `frontend/lib/harness/plugin_kernel.dart`（唯一生产文件）+ 本文档一节（+ 本地断言脚本一处），未动 `kernel_guard.dart` / `security_policy.dart` / `sandbox_provider.dart` / `embedded_backend.dart` / Python 侧，未新增任何操作页面（万物皆插件 / Super agent 等核心功能无操作页），未碰任何测试文件。

### 17.0 审计结论（实证，旧行为——设计 §2.2 逐条重核到新树）

| 断言 | 新树核实结果 |
|---|---|
| `_kernelSnapshots` 纯内存 | 属实：`plugin_kernel.dart:848`，上限 20（`:849`，`snapshotLimit = 20`），`captureSnapshot`（`:2190`）只 `add` 进内存 + 发事件，不写盘 |
| `_persistConfig` 无快照键 | 属实：`:1270–1290` 只写 `profile` / `home_patch` / `updated_at` / 有脏时 `restore_dirty` |
| boot 注释自认快照只在内存 | 属实：`:991`“快照本身仍只在内存” |
| `_snapshotSeq` 重启归零 | 属实：`:857` 进程内计数器，注释自认“快照只在内存”；`'ksnap-${++seq}-${ms}'` 在时钟回拨 + 同毫秒时理论可撞已落盘 id |
| 脏态 resume 的 journal 两 id 不落盘 | 属实：`_restorePersistedDirty`（`:1020` 起）把 `target_snapshot` / `pre_restore_snapshot` 置 `''`；`_persistConfig` 的脏记录只存 dirty/reason/at/phase |
| `KernelSnapshot` 序列化已够用 | 属实：`kernel_guard.dart:30–96`，`toJson()` / `fromJson()` 完备（容错解析：缺字段补空值），落盘无需新类型；`handle('snapshots')`（`:2128`）直接返回内存列表，恢复后自动可见 |

### 17.1 修复（新行为，全部在 `plugin_kernel.dart` 内）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| `_persistConfig` 写快照 | 始终写 `snapshots`（`toJson` 数组）+ `snapshot_seq` 两键；脏记录内另含 `target_snapshot` / `pre_restore_snapshot` 两 id（取自 `_restoreJournal`） | 只写 profile/home_patch/updated_at/脏时 restore_dirty；快照与 seq 不落盘，journal 两 id 重启后为空串 |
| `_restorePersistedSnapshots`（新方法） | boot 内 `_restorePersistedDirty(saved)` 之后、`_profileFromConfig` 之前调用；整键非 List → 按空处理 + `kernel.snapshot_record_ignored` 事件；单条损坏（非 Map / fromJson 抛错 / 无 id）跳过、其余恢复；去重保第一份、按 `snapshotLimit` 截断保最新 20 份；`snapshot_seq` 取落盘值、只增不减；旧文件无两键 → 空列表、seq 为 0，不发事件 | 无此方法；重启后只剩本次 boot 新拍的启动快照 |
| 落盘触发点（3 处，均异步既有 `await` 点） | `handle('snapshot')`：capture 后 `await _persistConfig()`；`boot()`：启动快照后补一次；`restoreSnapshot`：预备份 capture 后、变异开始前补一次 | 三处均不落盘 |
| 落盘失败语义 | 三处共用 `_persistSnapshotsBestEffort()`：写失败只发 `kernel.snapshot_persist_failed` 审计事件、返回 false，不挡主流程；`handle('snapshot')` 落盘失败时返回加 `persisted:false` 字段、仍 `ok:true`（成功时 `persisted:true`）；`_persistConfig` 本身保持“写盘失败抛错”签名，不内藏 try/catch | 无落盘、无此事件 |
| `_restorePersistedDirty` 恢复 journal 两 id | 脏记录的 `target_snapshot` / `pre_restore_snapshot` 为字符串时恢复进 journal；缺失/空串时为空（旧文件兼容）；非字符串时按 `''` 处理并记一条 `kernel.dirty_record_ignored` 审计事件，脏态本身仍恢复（id 只是寻址信息，丢 id 不等于丢脏态——与 reason 损坏整条丢弃不同） | 两 id 恒置 `''`，重启后脏态 resume 的回滚目标悬空 |

**刻意不做的事**：不在同步 `captureSnapshot` 内写盘（`FileKernelPersistence.writeConfig` 用固定 `${config}.tmp` 路径，并发 `unawaited(_persistConfig())` 会交错写同一 tmp 文件、先构造的旧列表可能后 rename 覆盖新列表；全部落盘点均为既有 `await` 点，不新增并发写者）；不改 `KernelSnapshot` 结构、不改 `snapshotLimit`（20）、不改 `SnapshotService`（数据快照早已落盘）、不改脏态机三条出路语义、不持久化 `_restoreJournal` 全量（`done_unmounts`/`done_mounts` 等过程量仍只在内存）；恢复的快照不重新预检（预检只在 `restoreSnapshot` 执行时跑；引用已卸载/未注册插件的快照执行回滚时仍诚实失败，不静默丢弃）。

### 17.2 本轮验证结果

- 新脚本 `~/workspace/tangram-agent-work/check_kernel_snapshot_persist_round21.dart`：**92 passed / 0 failed**（§0 8、§1 14、§2 14、§3 9、§4 14、§5 13、§6 8、§7 12）。预跑（实现落地前）：51 passed / 41 failed，失败集中在 §1–§6 的验收项 + §7 幽灵快照预检 1 项（依赖快照恢复）；§0 全过、§7 其余 11 项全过——与设计 §4.1 的预跑预期一致。
- 全量 VM 回归（`run_vm_regression_r21.sh`，31 脚本）：**全部 rc=0**。其中 round20 新脚本 302/0/5 skip、round19 接线 289/0、round18 脏持久化 98/0、round18 后端审计 210/0、round16 启动脏 95/0、round14 回滚脏 95/0、round14 审计 118/0、round13 110/0、round12 46/0——均与基线一致，无回归。
- pytest 全套（`~/workspace/tangram-agent-work/venv/bin/python -m pytest tests/`）：**269 passed / 8 skipped**，与基线一致。注：工作树内无 venv（`venv` / `venv-fresh` 不在 e4a84723 树内），用的是 tangram-agent-work 下的 venv。
- `flutter analyze` 全量：**2 issues**，均为已知的过期测试文件问题（`test/plugin_kernel_test.dart:32`、`test/plugin_kernel_hotswap_test.dart:29`，仍写 `ctx.seam(...)`），与基线一致；改动的 `plugin_kernel.dart` 0 issues，无新增。
- grep 核查：无 `unawaited(_persistConfig` / `unawaited(_persistSnapshots` / `unawaited(_persistDirtyState`（同步路径无写盘）；同步 `captureSnapshot` 函数体内无 `persist` / `writeConfig` 调用；`Page` 命中只有既有的 `KernelPage` 注册表（`registerPage` / `addPage`，未动），无新增操作页面。

### 17.3 本轮实测纠正（设计基线漂移，均已核实）

1. **设计 §4.1 §5 的“nodes 非 List → 跳过该条”不成立**：`KernelSnapshot.fromJson` 对 nodes 非 List 容错为 `[]`（`kernel_guard.dart` 的既有约定“缺字段补空值”），不抛错，故 §3.5 的恢复循环不会跳过此类条目——它恢复为空 nodes 快照。实现按 §3.5 代码（规范）执行，脚本 §5b 改为断言该真实语义（条目恢复、nodes 为空），缺 id / 非 Map 条目仍跳过。不是实现偏离设计，是设计 §4.1 的 parenthetical 与 §3.5 的 fromJson 口径不一致，以 §3.5 为准。
2. **§3b 截断语义**：手写 25 条去重后恢复截断为 20 份（h5..h24），但 boot 随后拍启动快照又触发 `captureSnapshot` 内的截断、挤掉最旧 1 份——终态为 20 份（h6..h24 + 启动快照），不是设计表写的“恢复 20 份 + 启动快照 = 21”。脚本按此真实语义断言（首条 h6）。
3. **§1 的“同步 capture 不写盘”断言须计入 boot 落盘**：boot 在启动快照后新增一次落盘，故直接 capture 2 份后磁盘已有启动快照 1 条——断言改为“磁盘仍只有启动快照 1 条”，而非设计表字面的“磁盘无 snapshots 键”。
4. **脚本定稿 92 项，非设计约 78 项**：+14 项来自 fixture 搭建步骤计为断言（§4 的挂载/卸载 4 项、§7 的挂载/卸载/不存在快照 4 项、§6 的干净前置与 set_patch 同步 2 项）、防崩溃 guard 断言（§2“找得到快照乙”、§5b“损坏条目仍在列表中”2 项）与 §3a 循环汇总断言（1 项）及 §2 新实例干净断言（1 项）。分节数：§0 8、§1 14、§2 14、§3 9、§4 14、§5 13、§6 8、§7 12。
5. **设计行号漂移 ≤3 行**：`handle 'snapshot'` 实际在 `:2125–2128`（设计称 :2123–2126）、`captureSnapshot` 在 `:2189`（设计称 :2190）、`restoreSnapshot` 预备份在 `:2396–2397`（设计称 :2400 附近）；其余关键行号（`_kernelSnapshots` :848、`_snapshotSeq` :854–860、`boot()` :951、`_restorePersistedDirty` :1020、`_persistConfig` :1270–1290）与设计一致，未漂移。
6. **设计 §3.3 的脏 id 容错口径有自相矛盾处**：§3.3 既写“非字符串按 `''` 处理，不发事件”，又写“仍按干净处理并记 `kernel.dirty_record_ignored`”。按任务书明确的口径执行：非字符串 id 按 `''` 处理**并记** `kernel.dirty_record_ignored` 事件，脏态本身仍恢复（id 只是寻址信息）；reason 损坏整条丢弃的既有口径不变。

### 17.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；Dart VM 断言只覆盖 `plugin_kernel.dart` 可加载的部分；`flutter analyze` + pytest + 全量 sweep 由本轮跑过（见 17.2）。
2. **干净启动多一次写盘**：`boot()` 在启动快照后新增 `await _persistConfig()`，干净启动也会写 `kernel_config.json`（内容变化仅为新增启动快照与 seq）。旧行为“干净启动不留脏痕”不受影响（`restore_dirty` 键仍只在脏时写，脚本 §1/§2 断言），但“干净启动不写盘”不再成立。
3. **快照恢复不预检**：恢复的快照可能引用已卸载/未注册插件——执行回滚时预检仍诚实失败，不静默丢弃；调用方须自行处理（重新挂载或手动清理）。此为有意设计，不是遗漏。
4. **`_snapshotSeq` 的时钟回拨残余风险**：seq 已持久化且只增不减；id 另含毫秒时间戳；两者叠加后碰撞须“时钟大幅回拨 + 同毫秒 + 同 seq”，可忽略，不另做处理。
5. **固定 tmp 路径的并发写**：`FileKernelPersistence.writeConfig` 用固定 `${config}.tmp`；本轮刻意不新增并发写者（§3.4），全部落盘点均为既有 `await` 点。若后轮在同步路径加 `unawaited` 写盘，须先给 `_persistConfig` 加串行化链。
6. **磁盘占用**：快照上限 20 份、单份约 ≤1KB，增量约 ≤20KB；`kernel_config.json` 其余内容不变。无大文件风险。
7. **推送路径**：本轮只实现、不写远程（不建分支、不建 PR、不 push、不调合并 API、不生成补丁）；cosmo 的 CI 分支守卫会把非 main 分支自动 squash 合并进 main 并删除分支，推送方式与“提交信息 20 字以内”规则在新路径下的适用性须主 agent 复核（合并提交文案是 CI 固定文案，不由我方控制）。
8. **次选方向**：`_setMode` 失败回滚（设计 §2.4）留待 round22：须预快照 + 递归防护，与 restore 阶段四交互，依赖本轮的落盘能力。

## 18. round22 修复（2026-11-30 05:00 轮次，基线 649e61814512）

本轮主项：`_setMode` 失败回滚（17.4 第 8 条遗留；设计见 `~/workspace/goals/tangram-agent-optimization-and-testing/hidden_files/round22_setmode_rollback_design.md`）。HEAD 未变（仍为 649e61814512，round21 已完整入 main），在新树 `~/workspace/tangram-agent-649e6181/` 上做。本轮只改 `frontend/lib/harness/plugin_kernel.dart`（唯一生产文件）+ 本文档一节（+ 本地断言脚本一处），未动 `kernel_guard.dart` / `security_policy.dart` / `sandbox_provider.dart` / `embedded_backend.dart` / Python 侧，未新增任何操作页面（万物皆插件 / Super agent 等核心功能无操作页），未碰任何测试文件。

### 18.0 审计结论（实证，旧行为——设计逐条重核到新树）

| 断言 | 新树核实结果 |
|---|---|
| `_setMode` 先赋值、后应用 | 属实：`plugin_kernel.dart:2645–2680`，`_profile.mode = next`（`:2647`）并发 `mode_changed`（`:2648`）在前，`_applyProfile(reset: false)`（`:2656`）在后 |
| 应用失败时三处状态错位 | 属实：`_applyProfile` 返回 `ok:false` 时直接返回（`:2657–2666`），内存 mode 标签已是新模式、实际挂载集合仍是旧模式（甚至新旧混杂的半应用态）；`_applyProfile` 末尾（`:1330`）无条件调 `_persistConfig`，失败的新模式标签已被写进 `kernel_config.json`，重启后 boot 会按新模式装配——一次失败的切换在落盘层面被当成了成功；`mode_changed` 事件已发出，监听方看到的模式与真实装配不符 |
| `_persistConfig` 抛错同样错位 | 属实：`on Object catch`（`:2667–2673`）只收集为结构化返回，mode 标签与落盘配置均未复位 |
| 现有兜底只记录、不恢复 | 属实：round14 注释“脏标志与 journal 负责记录，由三条出路恢复”——只记录“出过错”，没有把 mode 标签、落盘配置、挂载集合三者恢复一致 |
| `restoreSnapshot` 阶段四同样受影响 | 属实：阶段四（`:2611`）调 `_setMode` 失败时 `_failRestore(phase: 'mode')`，回退本身会留下一个错位的 mode 标签 |
| 不改赋值顺序的替代方案不可行 | 属实：`_applyProfile` 按 `_profile.mode` 的当前值决定目标集合（`:1299`），必须先赋值再应用，回滚是唯一正确形态（§4 E 所说的“需失败回滚语义设计”） |

### 18.1 修复（新行为，全部在 `plugin_kernel.dart` 内，只改 `_setMode` 一个函数）

| 项 | 新行为 | 旧行为对照 |
|---|---|---|
| 入口保存旧值 | `final RunMode prev = _profile.mode;` 再赋值并发 `mode_changed`（保持现有事件时序不变，审计可看到切换尝试） | 不保存旧值，失败后无从复位 |
| 应用失败（挂载/卸载失败被收集） | mode 标签复位为 `prev`；尽力重跑一次 `_applyProfile(reset: false)`，把挂载集合收敛回旧模式的允许集（挂回被误卸的旧模式插件、卸掉已挂上的新模式插件；`reset: false`，不做全量卸载）；该次重跑末尾的 `_persistConfig` 把复位后的 mode 写盘，使磁盘配置与内存、挂载集合三者重新一致 | 直接返回 `ok:false`，三处状态错位，只留脏标志记录 |
| 应用抛错（`_persistConfig` 写盘失败等） | 同上走回滚分支；`error` 取抛错原文；`failed_mounts` / `failed_unmounts` 以空列表返回（旧行为该分支无这两键，现补齐为空列表，形状更一致） | 只收集 `error` / `mode`，无 `failed_*` 键 |
| 回滚事件 | 发 `kernel.mode_rollback` 事件 `{attempted: next.label, restored: prev.label, failed_mounts, failed_unmounts, rollback_ok}`，并重发一次 `mode_changed`（label 为旧模式），使只监听 `mode_changed` 的一方也能自我纠正 | 无 `mode_rollback` 事件；`mode_changed` 只发一次（尝试的目标） |
| 返回形状 | 保留现有 `ok:false` / `error` / `mode`（尝试的目标 label）/ `failed_mounts` / `failed_unmounts` 字段，新增 `restored_mode: prev.label` 与 `rollback: {ok: true}`；调用方可区分“失败但已回滚干净”与“失败且回滚也不干净” | 无 `restored_mode` / `rollback` 字段 |
| 回滚重跑本身失败 | try/catch 包住回滚分支，不向外抛：置 `_restoreDirty = true`（reason 记 `set_mode rollback failed：…`，phase 记 `mode`，journal 的 `phase` / `failed_phase` 同记 `mode`），调 `_persistDirtyState()` 尽力落盘，返回里 `rollback: {ok: false, error: ...}`；由现有脏恢复三条出路处理（与 `_failRestore` 同款，不引入新机制） | 无此分支；回滚概念本身不存在 |
| 成功路径 | 零变化：`_applyProfile` 返回 `ok:true` 时仍返回现有 `{ok: true, mode, mounted}`，不发 `mode_rollback`，不重发 `mode_changed` | 同 |
| 事件语义（文档约定） | `mode_changed` 记录“尝试 + 最终状态”，`mode_rollback` 是补偿事件；回滚后的最终状态以最后一次 `mode_changed` 的 label 为准。审计/UI 侧若按 `mode_changed` 计数切换次数会多计一次——这是有意的纠正，不是重复计数 | `mode_changed` 只发一次，失败时其 label 与真实装配不符 |

**刻意不做的事**：不在 `_setMode` 内拍切换前预快照——成功切换也会长一张快照、污染快照列表（上限 20 会挤掉用户快照）；预快照仍走显式 `snapshot` / `restoreSnapshot` 预备份路径（round21 落盘能力已在）。不改 `restoreSnapshot`、`boot`、`_applyProfile`、`_persistConfig` 本身；不碰 `sandbox_provider.dart` / `embedded_backend.dart` / 策略文件；回滚分支只调 `_applyProfile`，不调 `_setMode`、不拍快照，故无递归（`restoreSnapshot` 阶段四调 `_setMode` 时同理，回滚重跑与原调用处于同一 `_restoring` 上下文，无新交互）。

### 18.2 本轮验证结果

- 新脚本 `~/workspace/tangram-agent-work/check_setmode_rollback_round22.dart`：**91 passed / 0 failed**（§0 6、§1 13、§2 21、§3 13、§4 15、§5 14、§6 9；设计约 55–70 项，实为 91 项——+21 项来自 fixture 搭建步骤计为断言、事件字段逐项断言与恢复路径断言）。预跑（实现落地前，在 e4a84723 树上）：57 passed / 34 failed，失败全部集中在 §2–§5 的回滚新断言（`restored_mode`、`rollback`、`mode_rollback` 事件、mode 标签复位、落盘 mode、脏收口），§0/§1/§6 回归项全过——与设计 §4 的预跑预期一致。
- 全量 VM 回归（`run_vm_regression_r22.sh`，31 脚本）：**全部 rc=0**。其中 round22 新脚本 91/0、round21 新脚本 92/0、round20 新脚本 302/0/5 skip、round19 接线 289/0、round18 脏持久化 98/0、round18 后端审计 210/0、round16 启动脏 95/0、round14 回滚脏 95/0、round14 审计 118/0、round13 110/0、round12 46/0——均与基线一致，无回归。
- pytest 全套（`~/workspace/tangram-agent-work/venv/bin/python -m pytest tests/`）：**269 passed / 8 skipped**，与基线一致。
- `flutter analyze` 全量：**2 issues**，均为已知的过期测试文件问题（`test/plugin_kernel_test.dart:32`、`test/plugin_kernel_hotswap_test.dart:29`，仍写 `ctx.seam(...)`），与基线一致；改动的 `plugin_kernel.dart` 0 issues，无新增。
- conformance：本地版 **53 passed / 0 failed**；远程版 28 passed / 2 failed（2 条已知过时断言，非回归），与基线一致。
- grep 核查：diff 内无 `registerPage` / `addPage` 改动（命中均为既有注册表代码，未动），无新增操作页面；无新增 `unawaited(_persistConfig` / `unawaited(_persistSnapshots` / `unawaited(_persistDirtyState`。

### 18.3 本轮实测纠正（设计基线漂移，均已核实）

1. **设计 §4 §3 的“卸载失败回滚”在现有代码中几乎不可达**：`unmount` 对已挂载节点恒返回 `ok:true`（`dispose` 异常与 effects 撤销异常均被吞掉；父子级联有 round20 跳过保护），故 `failed_unmounts` 非空无法通过真实行为触发。脚本 §3 改为覆盖可达的等价行为——裁剪卸载 + 回滚重挂（切 minimal 时新模式插件挂载失败，但裁剪已先卸掉旧模式的 flaky；回滚重跑把它挂回来，节点集与落盘 mode 均回到旧模式）。回滚分支本身对 `failed_mounts` / `failed_unmounts` 一律原样收集并上报，不假装干净。
2. **设计 §4 §4 的“恢复写盘后重切成功”须先过脏门禁**：回滚失败置脏后，`handle()` 入口的脏门禁拦截 `set_mode`（`set_mode` 是改动类动作，仅 `rollback` / `resolve_dirty` 豁免）；脚本按此真实语义走 `resolve_dirty` 显式确认后再重切，不是直接重切。
3. **设计 §4 §5 的失败路径是写盘失败，不是挂载失败**：快照模式为 standard、节点集已在阶段二完整重挂后，阶段四 `_setMode` 只能因 `_persistConfig` 抛错失败（挂载失败会在阶段二先以 `remount` 失败）；脚本 §5 按此真实语义用 `failWrites` 触发阶段四失败，`failed_phase` 仍为 `mode`，`mode_result` 含 `restored_mode` 与 `rollback:{ok:false}`。
4. **脚本定稿 91 项，非设计约 55–70 项**：分节数 §0 6、§1 13、§2 21、§3 13、§4 15、§5 14、§6 9；多出部分为事件字段逐项断言（§2 10 项、`§3` 4 项）、磁盘 mode 逐项断言与恢复路径断言（§4/§5 各 2 项出路断言），非放水。
5. **事件信封**：`onHotEvent` 收到的是 `KernelEvent.toJson()` 信封，真实 payload 在 `['data']['data']` 里（round18 脚本只读 `topic`，未触及此层）；新脚本的 `topicData` 按此真实结构解包。

### 18.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；Dart VM 断言只覆盖 `plugin_kernel.dart` 可加载的部分；`flutter analyze` + pytest + 全量 sweep 由本轮跑过（见 18.2）。
2. **原子写窗口**：失败路径下 `_applyProfile` 末尾的 `_persistConfig` 先把错误的新模式写盘一次，回滚重跑再写回旧模式；两次写盘之间若进程崩溃，磁盘仍是错误的新模式。这是原子写（tmp+rename）下的单点窗口，无法在本轮消除——窗口极小且重启后 boot 会按新模式重装配（自洽，只是与用户意图不符）；如实说明，不粉饰。
3. **回滚重跑的二次失败**：若 `_applyProfile` 在回滚时再次部分失败，挂载集合可能仍与旧模式有差。设计以“脏标志 + journal”收口（与 `restoreSnapshot` 同款），并在返回里明示 `rollback.ok == false`，不假装干净；脚本 §4/§5 断言覆盖该分支。
4. **切换前不拍预快照**：失败切换后只能回到旧模式的“允许集收敛态”，不能回到切换前那一刻的精确节点集（例如切换前手动挂载的、旧模式集之外的插件不会被回滚重挂——它本就不在旧模式允许集内）。这是有意取舍（见 18.1“刻意不做的事”），不是遗漏。
5. **次选方向**：工作区外写纳入 provider（先定命名空间决策，再单切技能文本保存）；`tga_glass` 死代码（删或接线）；Windows 阶段 2（须 CI `windows-latest` 或真实 Windows 宿主实测 cmd marker 三条）；远程两个过期测试文件与远程 conformance 2 条过时断言（测试文件，不进源码补丁）；方案 B（触发条件未满足时不做）；⑦a grantKey 互认、⑦b marker 尾换行三处同修、PLY binary 支持（见 round22 设计 §6）。

## 19. round23 修复（2026-11-30 19:00 轮次，基线 406b7a172341）

### 19.1 marker 尾换行三处同修（⑦b）

**问题**：三条 POSIX marker 脚本的 printf 都是
`printf "\n$marker%s$marker$__rc\n"`——marker 块前固定一个 `\n` 分隔符。
三个解析点都用 `out = stdoutAll.substring(0, first)`，把这个分隔符原样留
在了 `out` 尾部：每条命令的可见输出都比真实输出多一个尾换行
（`echo hello` → `'hello\n\n'`；`printf hi` → `'hi\n'`）。round20 脚本 §2
已把该表现书面记录为既有行为（“后轮若改须两处同改”）；本轮就是那个后轮。

**改动**（3 个生产文件，无新增操作页面）：

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/sandbox_provider.dart` `parseCwdTracking` | 唯一语义改动点：`out` 去掉恰好一个尾换行（`endsWith('\n')` 守卫）。printf 输出恒为 `cmdOut + "\n" + marker + …`，去一个即精确还原命令输出；空输出 `"\n"`→`""`；`\r\n` 结尾去的是分隔符 `\n`，`\r\n` 保留 |
| `frontend/lib/harness/embedded_backend.dart` `_realShellExec` | 内联同形解析改为委托 `SandboxProvider.parseCwdTracking`；`newCwd` 的 root 相对化仍在本处。marker 缺失分支与 `tryParse` 回落语义与内联版逐项等价 |
| `frontend/lib/harness/proot_sandbox.dart` `run` | 同上，委托 `parseCwdTracking`（新增 import `sandbox_provider.dart`，无循环 import：后者只 import `dart:*` 与 `sandbox_takeover.dart`）；`newCwd` 仍取 proot 内绝对路径，不相对化 |

**刻意不做的事**：不改 marker 脚本本身（分隔符 `\n` 仍保证 marker 独占一行，
只修解析侧）；不改 Windows 解析（Windows 脚本 `call echo …` 的 marker 前无
`\n` 分隔符，`out` 本来就是精确值；改 Windows 脚本须真实 Windows 宿主/CI
实测三条，仍是阶段 2 前置条件）；不改 SSH 解析（`services/ssh_sandbox.dart`
同形第四处，须真实 SSH 服务器才能端到端验证，VM 内不可验证，留待有 SSH
测试目标后再同修）。

**影响**：`SandboxExecResult.stdout` 与 `_shellExec` 返回的 `stdout` 更精确；
合并拼法 `'$stdout\n$stderr'` 不变，`echo out; echo err >&2` 的合并值由
`'out\n\n\nerr\n'` 变为 `'out\n\nerr\n'`；截断（G6）按解析后可见输出计，`out`
短 1 字符，方向是更准。`check_local_provider_round20.dart` 的 §2/§5 四条
断言随之更新为新精确值（本地脚本，不进源码补丁）。

### 19.2 本轮验证结果

- 新脚本 `~/workspace/tangram-agent-work/check_marker_newline_round23.dart`：
  **42 passed / 0 failed**（§0 `parseCwdTracking` 纯函数 16、§1 Local 真实
  exec 14、§2 三处同修结构断言 12）。预跑（实现前，在 649e6181 树上）：
  22 passed / 20 failed，失败恰为新行为断言（§0/§1 精确 out 12 项）与委托
  结构断言（§2 8 项），回归项（marker 缺失、退出码、newCwd、cwd 追踪、
  Windows/SSH 锁定）全过。
- round20 脚本（8 处旧断言随新语义更新，本地脚本）：**302 passed / 0 failed /
  5 skipped**，与基线一致；round21 脚本 **92/0**；round22 脚本 **91/0**。
- 全量 VM 回归（`run_vm_regression_r23.sh`，31 脚本）：**全部 rc=0，
  OVERALL fail=0**。
- pytest 全套：**269 passed / 8 skipped**，与基线一致。
- `flutter analyze` 全量：**2 issues**，均为已知的过期测试文件问题
  （`test/plugin_kernel_test.dart:32`、`test/plugin_kernel_hotswap_test.dart:29`），
  与基线一致；改动的 3 个生产文件 0 issues，无新增。
- conformance：本地版 **53 passed / 0 failed**；远程版 28 passed / 2 failed
  （2 条已知过时断言，非回归），与基线一致。
- grep 核查：diff 内无 `registerPage` / `addPage` 改动，无新增操作页面；
  无新增 `unawaited(_persistConfig` / `unawaited(_persistSnapshots`。

### 19.3 本轮实测纠正（设计基线漂移，均已核实）

1. **round20 脚本 §2 parse 输入未按 printf 真实输出拼写**：原输入
   `'hello\n${marker}…'` 只有命令输出自带的 `\n`、没有 printf 分隔符 `\n`，
   按新语义应得 `'hello'` 而非 `'hello\n'`。已把输入补为
   `'hello\n\n${marker}…'`（命令输出 `'hello\n'` + 分隔符），期望保持
   `'hello\n'`——输入与真实 printf 输出一致，断言意图不变。
2. **§5 截断边界随 `out` 短 1 字符而动**：70000 字符命令的尾注由“共 70001
   字符”变为“共 70000 字符”；恰好 65536 不截断的输入由 65535 字符改为
   65536 字符；`'w'*65534` 的标签由“可见输出 65535”改为 65534。均属同一语义
   改动的直接后果，非新增回归；截断本身仍按解析后可见输出计（G6 契约不变）。
3. **脚本定稿 42 项，非设计约数**：§0 16、§1 14、§2 12；§2 的 12 项含
   Windows 脚本锁定 2 项与 SSH 内联锁定 1 项（刻意未动项的锁定断言）。

### 19.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 19.2）。
2. **`_realShellExec` 与 proot 的执行路径未在 VM 内端到端跑过**：
   `_realShellExec` 的 POSIX 分支在 Linux 上已不被 `_shellExec` 调用
   （POSIX 桌面走 registry，只有 Windows 调它），且它是私有方法（import
   Flutter，进不了 Dart VM）；proot 执行须 Android proot 环境。两处的委托
   改动只由源码结构断言（§2）+ 共享的 `parseCwdTracking` 单测（§0）覆盖，
   不谎称端到端跑过。
3. **SSH 解析未动**：`services/ssh_sandbox.dart` 的同形解析仍是内联版，
   须真实 SSH 服务器验证，留待后轮。
4. **次选方向**：工作区外写纳入 provider（先定命名空间决策，再单切技能文本
   保存）；`tga_glass` 死代码（删须 cosmo 本人定，接线是纯 UI 改动、VM 覆盖
   不了）；Windows 阶段 2（须 CI `windows-latest` 或真实 Windows 宿主实测
   cmd marker 三条）；远程两个过期测试文件与远程 conformance 2 条过时断言
   （测试文件，不进源码补丁）；方案 B（触发条件未满足时不做）；⑦a grantKey
   互认（先定守卫路径 host/guest 语义）、PLY binary 支持。

## 20. round24 修复（2026-12-01 05:00 轮次，基线 a4721314ff92）

### 20.1 SSH marker 解析第 4 处同修（⑦b 收尾）

**问题**：round23 修了三处同形 marker 解析，但 §19.4 明确留下的第四处
`frontend/lib/services/ssh_sandbox.dart` 的 `run()` 仍是内联版：脚本
（`:203`）与 POSIX 三处同形，`printf "\n$marker%s$marker$__rc\n"` 在
marker 前固定一个 `\n` 分隔符；内联解析用 `out = stdoutAll.substring(0,
first)`，把分隔符原样留在 `out` 尾部——SSH 后端每条命令输出仍比真实输出
多一个尾换行（`echo hello` → `'hello\n\n'`；`printf hi` → `'hi\n'`），与
Local / proot 后端行为不一致。round23 运行记录 §8 已书面确认“⑦b 实际是
**四处**不是三处”，本轮就是补齐的第四处。

**改动**（1 个生产文件，无新增操作页面）：

| 文件 | 改动 |
|---|---|
| `frontend/lib/services/ssh_sandbox.dart` `run()` | 内联同形解析改为委托 `SandboxProvider.parseCwdTracking`（新增 import `sandbox_provider.dart`，无循环 import：后者只 import `dart:*` 与 `sandbox_takeover.dart`；`services/` 内已有 `../harness/...` 导入先例）。`newCwd` 仍取远端绝对路径，不做工作区相对化；`parsed.newCwd.isNotEmpty` 守卫保证 marker 缺失或 pwd 为空时保留原 cwd；`fallbackExitCode: r.exitCode ?? 1` 与旧代码的退出码回落一致；`out + stderr` 合成行不变。marker 缺失分支与 `tryParse` 回落语义与内联版逐项等价，唯一不等价处正是要修的 bug（`out` 去恰好一个尾换行） |

**刻意不做的事**：不改 SSH 脚本本身（分隔符 `\n` 仍保证 marker 独占一行，
只修解析侧）；不改 Windows 解析（Windows 脚本 `call echo …` 的 marker 前
无 `\n` 分隔符，`out` 本来精确；若照搬去尾换行会把命令本身的尾换行误
strip，见 round24 设计 §1 ③）；不做 SSH 端到端（须真实 SSH 服务器，本轮
无此环境）；不把 `SshSandboxProvider` 接入 provider 注册表（方案 B 范畴，
触发条件仍未满足）；不碰 cosmo 本轮的玻璃/OTA/性能代码（只审计，不替他改；
其液态玻璃已完整接线，round23 的 `tga_glass` 死代码结论与两处远程过期测试
文件问题已由 cosmo 本人在新树里解决）。

### 20.2 本轮验证结果

- 新脚本 `~/workspace/tangram-agent-work/check_ssh_marker_round24.dart`：
  **27 passed / 0 failed**（§0 SSH 形输入上的 `parseCwdTracking` 行为 18、
  §1 SSH 脚本形状 2、§2 委托结构 7）。预跑（实现前，在 a4721314 未改动
  的树上）：22 passed / 5 failed，失败恰为 §2 的 5 项新行为断言（委托、
  import、不再内联、`newCwd` 回落守卫、退出码回落）；§0/§1 回归项全过——
  与设计预跑预期一致。
- round23 脚本副本（`check_marker_newline_round24.dart`，SSH 锁定断言已按
  本轮改为“已委托 parseCwdTracking”，本地脚本，不进补丁）：**43 passed /
  0 failed**（原 42 项 + 1 项新增的“不再内联”断言）。
- round21 脚本副本：**92 passed / 0 failed**；round22 脚本：**91 passed /
  0 failed**。
- pytest 全套：**269 passed / 8 skipped**，rc=0，与基线持平。
- `flutter analyze` 全量：**0 issues**（cosmo 在 2a4eaeae 修掉两处过期测试
  文件后，本轮基线已是 0 issues；改动的 1 个生产文件与文档无新增）。
- conformance：本地版 **53 passed / 0 failed**（须 `CONF_ROOT` 指向新树）；
  远程版 28 passed / 2 failed（2 条已知过时断言，非回归），与基线一致。
- 全量 VM 回归 sweep（`run_vm_regression_r24.sh`，31 脚本）：**全部 rc=0，
  OVERALL fail=0**（抽查计数：skill_recorder 285、memory_layers 61、
  mcp_hardening 39、agent_manager 64、sandbox_provider 78、ply_round4 14、
  stl_ascii 20）。
- diff 审计（tree JSON 逐 blob SHA 比对）：678 blobs 中 676 一致，恰好
  2 个不一致（本轮改动的 2 个文件），0 缺失；盘上无树外多余文件。
  grep 核查：diff 内无 `registerPage` / `addPage` 改动，无新增操作页面；
  `unawaited(_persistConfig` 全仓 0 处，无新增。
- 以上数字由主 agent 自跑与独立验证 agent 重跑两路核对，零偏差。

### 20.3 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 20.2）。
2. **`ssh_sandbox.dart` 的 `run()` 执行路径未在 VM 内跑过**：
   该文件 import `flutter_secure_storage`，进不了纯 Dart VM；覆盖它的只有
   共享解析函数的单测（新脚本 §0，同一函数已被 round23 的 42 项断言覆盖）
   + 脚本形状与委托结构断言（§1/§2）。这与 round23 对 `_realShellExec`
   （私有 + import Flutter）与 proot（须 Android proot 环境）的处理完全
   一致，不谎称 VM 跑过 SSH 执行。端到端（真实 SSH 服务器上跑一条命令、
   核对 out/newCwd/exitCode）须真实服务器，留待有服务器的轮次或用户侧验证。
3. **次选方向**：⑦a grantKey 互认（先定守卫路径 host/guest 语义）；工作区外
   写纳入 provider（先定命名空间决策，再单切技能文本保存）；PLY binary 导出
   （只出小端 + 空网格语义 + UI 按钮，量级大于本轮）；Windows 阶段 2（须
   CI `windows-latest` 或真实 Windows 宿主实测 cmd marker 三条）；方案 B
   （触发条件未满足时不做）。

## 21. round25 修复（2026-12-01 19:00 轮次，基线 72107072df85）

### 21.1 grantKey host/guest 互认（⑦a）

**问题**：provider 写路径用 guest 形建审批单
（`workspace|write|/workspace/mounts/<id>/<rel>`，
`embedded_backend.dart:8017`），而守卫路径 `_workspaceGuard` 经
`workspace_mapping.dart:508` 传 host 路径建单
（`workspace|write|<host>/<rel>`）；`_consumeGrant`（`:7924`）是精确
字符串相等、无归一化——同一写动作在两条路径上各建一张审批单，用户批了
一张，另一条路径重试仍被拦、再建一张。round19 注释（`:8009-8012`）称
“互认”是错的。两条路径今天都有真实调用方：round20 文件写入口
（`embedded_backend.dart:7663-7676`）走 provider 建 guest 形单；映射回写
（`_syncToHost`，`workspace_mapping.dart:379/395`）走守卫建 host 形单。

**语义决策（本轮定下）**：守卫路径以 guest（规范形）为准；host 路径只在
“尚无 guest 形”时保留。理由：provider 写路径的策略求值、grantKey、审计
三处已是 guest 形，守卫是唯一的例外，改守卫是收敛；反向（host 为准）不
可行——`_requestWriteApproval` 只有 guest 路径，没有 host 路径可反向映射。
用户自定义规则按 guest 形写（如 `^/workspace/secrets`）后，守卫路径归一
化为同一形才能命中同一规则，否则同一规则在两条路径上表现分裂。

**改动**（3 个生产文件 + 本节文档，无新增操作页面）：

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/sandbox_provider.dart` | 新增纯静态函数 `SandboxProvider.guestFormOfHostPath`（置于 `resolveLocalPath` 之后）：host→guest 归一化。规则 1：落在某映射 `host_path` 之下（段边界最长匹配）→ `/workspace/mounts/<id>/<rel>`（rel 为空即挂载根）；Android link 模式返回原 host 形（不合一，见 §21.3）；规则 2：落在 `workspacePath`（`<store.root>/sandbox`）之下 → `/workspace/<rel>`（覆盖 copy 模式 `_preview` 传的沙箱目录路径）；规则 3：其余原样透传。Windows 路径先把 `\` 换成 `/` 再比前缀；含 `..` 段的路径原样透传、不猜；最长匹配先定、再决定是否合一（避免 Android link 被更短的 copy 映射“抢”去而错合两个不同文件） |
| `frontend/lib/harness/workspace_mapping.dart` | `_guardDenied`（`:84-99`）内调用归一化：传给 guard 的 path 先过 `guestFormOfHostPath`（mappings 取 `_all()`，workspacePath 取 `'${store.root.path}/sandbox'`，isAndroid 取 `Platform.isAndroid`）；签名与 7 处调用点不动；拒绝文案显示归一化后的路径。`store.readList` 缺文件/坏 JSON 时返回空表、不抛错，故无需回退分支；映射表读不到即按空表归一化（旧行为透传），绝不跳过守卫。新增 import `sandbox_provider.dart`，无循环 import（后者只 import `dart:*` 与 `sandbox_takeover.dart`） |
| `frontend/lib/harness/embedded_backend.dart` | 只改注释：`:8009-8012` 的“互认”注释改写为真实语义（互认只在守卫路径被归一化为同一 guest 形时成立；归一化不到的路径仍各建各的单）。零行为代码 |
| `frontend/test/workspace_mapping_test.dart`（本地更新，不进补丁） | `:190-193` 断言由 host 形改为 guest 形（`write:/workspace/mounts/<id>`）。该文件在远程 main 里，源码-only 补丁带不走测试文件，合并后远程套件在该用例上会失败，须请 cosmo 同步改远程断言（见 §21.3） |

**刻意不做的事**：不改 `_workspaceGuard` 签名、不改 `_consumeGrant`（仍
精确相等，凭据语义不变）、不改 provider 侧任何代码、不改
`resolveLocalPath` / `resolveGuestPath`；不做 ①（命名空间决策未定，首切
片推荐方案 A，须先定 skill 文件布局与可见性）；不做 PLY binary 导出
（留待后轮，排第二）；不碰 cosmo 本轮的开关/玻璃代码、不改 Windows 解析、
不做 SSH 端到端、不新增操作页面；不把 Android link 模式强行合一；不给
provider 开工作区外写口子（那是 ① 方案 B 的范畴）。

**等价性对照**（同一逻辑动作的两条路径）：映射内写（桌面 link/copy、
Android copy）由两张单变为一张单、互认——这正是要修的 bug；Android link
仍两张单（诚实边界，不谎称已修）；`_add` 的 mkdir 守卫与非映射路径行为
不变（host 形透传）；内置 deny 规则（`.ssh` / `.pem` / `.env` 等子串形）
在 guest 形下同样命中；用户自定义 path 规则在守卫路径上由“静默漏防”变
为命中（规则生效面扩大，属决策代价，见 §21.3）；守卫审计 detail 改记
guest 形，可与 provider 写审计按路径关联。

### 21.2 本轮验证结果

- 新脚本 `~/workspace/tangram-agent-work/check_grantkey_round25.dart`：
  **26 passed / 0 failed**（§0 纯函数 15、§1 key 等价 3、§2 结构 8；
  §0 含设计 12 项 + 3 项补充：设计第 7 项拆为两项、嵌套映射外仍走父映射、
  含 `..` 段原样透传；§2 含设计 7 项 + 1 项补充 `_resolve` 调用点参数未
  改）。预跑（实现前，独立 `check_grantkey_round25_pre.dart` 只跑 §2，
  因主脚本 §0/§1 直接调用尚不存在的函数而编译不过）：5 passed /
  3 failed，失败恰为 §2 的 3 项新行为断言（归一化调用、新函数、注释改
  写）；§2 其余回归项全过——与设计预跑预期一致。独立 repro
  `repro_grantkey_round25.dart`：预跑通过（两处 key 不等，bug 存在）；
  实施后 `--postfix` 通过（两处 key 已相等，互认成立）。
- round24 脚本副本（`check_ssh_marker_round25.dart`）：**27 passed /
  0 failed**；round23 脚本副本（`check_marker_newline_round25.dart`）：
  **43 passed / 0 failed**；round22 脚本副本
  （`check_setmode_rollback_round25.dart`）：**91 passed / 0 failed**；
  round21 脚本副本（`check_kernel_snapshot_persist_round25.dart`）：
  **92 passed / 0 failed**。
- pytest 全套：**269 passed / 8 skipped**，rc=0，与基线持平。
- `flutter analyze` 全量：**0 issues**（改动的 3 个生产文件与文档无新增）。
- conformance：本地版 **53 passed / 0 failed**（须 `CONF_ROOT` 指向新树）；
  远程版 28 passed / 2 failed（2 条已知过时断言，非回归），与基线一致。
- 全量 VM 回归 sweep（`run_vm_regression_r25.sh`，31 脚本）：**全部 rc=0，
  OVERALL fail=0**（抽查计数：sandbox_wiring 289、audit_backends 210、
  boot_dirty 95、audit_rotation 178、dispatch 143、kernel_guard 110）。
- diff 审计（tree JSON 逐 blob SHA 比对）：679 blobs 中 674 一致，恰好
  5 个不一致（本轮改动的 4 个源码/文档文件 + 1 个本地测试断言文件），0 缺失；
  盘上新增 19 个文件全部是本地-only 测试文件（13 Dart + 6 Python），无
  非测试新文件。grep 核查：三文件均无 `registerPage` / `addPage`，无新增
  操作页面；`_guardDenied` 调用点仍为 7 处。
- 以上数字由主 agent 自跑；独立验证 agent 重跑核对（见运行记录）。

### 21.3 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 21.2）。
2. **`workspace_mapping.dart` 的 `_guardDenied` 执行路径未在 VM 内跑过**：
   该文件 import `store.dart`（`store.dart:12` import `path_provider`），
   进不了纯 Dart VM；覆盖它的只有纯函数单测（新脚本 §0）+ key 等价断言
   （§1）+ 源码文本断言（§2）。这与 round24 对 `ssh_sandbox.dart` 的处理
   完全一致，不谎称 VM 跑过守卫执行。端到端（真实映射 + ask 规则 + 安全
   中心批准一次后两路放行）须有 UI/真机，留待有环境的轮次或用户侧验证。
3. **远程测试断言须 cosmo 同步改**：`frontend/test/workspace_mapping_test.dart:190-193`
   在远程 main 里，源码-only 补丁带不走测试文件；合并后远程套件在该用例上
   会失败，直到 cosmo 把该断言由 host 形改为 guest 形
   （`write:/workspace/mounts/<id>`）。本地断言已更新，但 `flutter test`
   在本 VM 上跑不起来（llamadart `.so` 是 arm64，宿主 x64），只做了
   `flutter analyze` 复核，不谎称执行过该测试。
4. **Android link 模式仍不互认**：proot 后端的 `_hostPath` 会把 guest
   `/mnt/tga/<id>/x` 映为 rootfs 树下的普通目录、不是宿主目录，provider
   写不到宿主文件；若守卫归一化为 `/mnt/tga/<id>` 形，会与“写进 rootfs
   树”的 provider 动作共用一个 grantKey，造成两个不同文件的凭据合一——
   故守卫保留 host 形。无真实 Android 设备验证该例外（静态代码推导）。
5. **copy 模式一次批准覆盖“改复制件 + 回写宿主”一对动作**：归一化后
   guest 形 `/workspace/mounts/<id>/<rel>` 指沙箱复制件，host 形指宿主原
   件；一次批准覆盖这一对动作是刻意语义（映射是用户授权的一对目录，回写
   是映射的既定行为），不是两个独立授权。
6. **`default-ask-system-write` 在映射内路径上不再命中**：该规则 path 锚定
   `^/(etc|usr|bin|sbin|boot|sys|proc|dev|var/lib)(/|$)`，guest 形下不再
   命中映射内路径。但映射建立时已用 host 形过 `_sensitive` 与 mkdir 守卫
   （`workspace_mapping.dart:174`，归一化不到、保持 host 形），敏感目录
   （`/etc`、`.ssh` 等）根本建不了映射；且该规则本意是防“写系统目录”，
   用户显式授权的映射目录不应再按系统目录对待。代价可接受，特此明说。
7. **次选方向**：PLY binary 导出（只出小端 + 空网格抛错 + UI 按钮，排第二，
   设计要点已备，见 round25 审计设计 §1）；① 工作区外写纳入 provider
   （先定命名空间决策，首切片推荐方案 A，须先定 skill 文件布局与可见性）；
   Windows 阶段 2（须 CI `windows-latest` 或真实 Windows 宿主实测 cmd
   marker 三条）；方案 B（触发条件仍未满足时不做）。

## 22. round26：二进制 PLY 导出（toPlyBinary + ply_binary 格式）

### 22.1 改动（3 源码文件 + 1 UI 文件 + 本节；无新增操作页面）

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/model3d.dart` | 新增 `Mesh3D.toPlyBinary`（`toPly` 之后、`toJson` 之前）：头 `format binary_little_endian 1.0` + `property float x/y/z` + `property list uchar int vertex_indices` + `end_header`；顶点 float32 LE、面 `uchar` 计数 3 + `int` LE 索引；**只出小端**（与 `toStlBinary` 一致）；复用 `_weld`（与 `toPly` 同一焊接循环）；空网格抛 `MeshFormatException`，不出空文件。文件头注释（`:14`）补“二进制 PLY” |
| `frontend/lib/harness/embedded_backend.dart` | `_model3dExport` 新增 `ply_binary` 分支（`writeAsBytes(mesh.toPlyBinary(...))`，落盘 `$safe.ply`）；不支持格式报错文案补 `ply_binary`；`ext` 映射修正：`ply_binary` → `'ply'`（否则 UI SnackBar 与工具回执会显示错误的 `名字.ply_binary`）；方法注释同步 |
| `frontend/lib/ui/pages/tga_3d_page.dart` | ASCII PLY tile 后加“导出二进制 PLY”tile（`_export('ply_binary')`，图标 `data_object_rounded` + 紫色，与 ASCII PLY 的金色 `grid_on_rounded` 区分）；说明文字补 `ASCII PLY / 二进制 PLY` |
| `docs/CODE-AUDIT-0.0.41.md` | 本节 |

刻意不做的事：不改 `toPly`（ASCII 导出对空网格不抛错的行为保持原样）；
不改 `fromPlyBytes` / `fromPly`（解析侧已完整；`fromPly` 的 `:395`
“binary 暂未实现”报错文案已过时但行为合理——String API 本来进不来
binary，只改文案不改行为，round27 已顺手修掉，见 §23）；不扩 `model3d_generate`
的 format enum（仍只 `['obj', 'stl']`，与既有 `stl_ascii`/`ply` 同样
未进 enum 一致，`ply_binary` 只走 UI tile 与 `model3d_export` 直调）；
不写大端、不写颜色/法向等附加属性（与 `fromPlyBytes` 的最小对接面）；
不新增操作页面（新增只是既有 3D 页内一个 tile）。

### 22.2 验证（主 agent 跑；数字以实测为准）

- 新脚本 `~/workspace/tangram-agent-work/check_ply_binary_round26.dart`：
  **43 passed / 0 failed**（§0 二进制行为 18、§1 交叉一致 3、§2 结构 22；
  含头魔数与总长度、首顶点 float32 LE -0.5、首面 `3 0 1 2`、立方体往返
  8 顶点/12 面/体积 1/watertight、鹿二进制与 ASCII 往返计数与体积一致、
  空网格与仅顶点网格抛错、ASCII `toPly` 空网格行为不变）。
  预跑（实施前，独立 `check_ply_binary_round26_pre.dart` 只跑 §2）：
  7 passed / 9 failed，失败恰为 9 项新行为断言，回归项全过——与预期一致。
- round4 脚本 `check_ply_round4_r12_r26.dart`：**14/14 全过**（ASCII 回归）。
- pytest 全套：**269 passed / 8 skipped**，与基线持平。
- `flutter analyze` 全量：**0 issues**。
- conformance 本地版：**53 passed / 0 failed**。
- 全量 VM 回归 sweep（`run_vm_regression_r26.sh`，31 脚本，均重指新树）：
  **全部 rc=0，OVERALL fail=0**；round21/22/23/24/25 脚本
  92/91/43/27/26 全过。
- ASCII↔二进制交叉往返对照（立方体/鹿）：顶点数、面数、体积互相一致
  （立方体体积容差 1e-6，鹿体积容差 1e-3；float32 往返只在 float32 精度内
  一致，断言一律用 `closeTo`，不逐字节/逐坐标相等）。

### 22.3 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 22.2）。
2. `_model3dExport` 的执行路径未在 VM 内跑过：`embedded_backend.dart`
   依赖 Flutter/store，进不了纯 Dart VM；覆盖它的是新脚本 §2 的源码文本
   断言（分支、`writeAsBytes`、`ext` 映射、报错文案）+ UI 文本断言。
   端到端（UI 点“导出二进制 PLY”→沙箱落盘 `.ply`→点云工具打开）须有
   UI/真机，留待有环境的轮次或用户侧验证。
3. **本地测试用例不进补丁**：`frontend/test/model3d_test.dart` 新增的 2 个
   用例（二进制往返、空网格抛错）只在本地，与 round25 的
   `workspace_mapping_test.dart` 断言更新一样不进源码-only 补丁。但与
   round25 不同，本次是**纯新增**用例，远程套件不依赖 `toPlyBinary`，
   合并后远程套件不受影响、不会失败；cosmo 若想同步，只需把这两个用例
   合并进远程 `model3d_test.dart` 的 PLY 组即可（非必需）。
4. **round25 遗留仍待 cosmo 同步**：远程
   `frontend/test/workspace_mapping_test.dart:190-193` 的断言仍为 host 形，
   round25 合并后远程套件在该用例上仍会失败，直到 cosmo 把该断言改为
   guest 形（`write:/workspace/mounts/<id>`）。本轮未动该文件。
5. **基线 sweep 的偶发失败**：基线全量 sweep 首跑 30/31，
   `check_kernel_guard_round12_r26.dart` 以 rc=255 失败，根因为该脚本
   `finally` 里 `tmp.delete(recursive: true)` 与 `FileKernelPersistence`
   的异步写盘竞态（`/tmp/tga_round12_guard_*` 残留目录为证）；单独重跑
   3 次为过、败、过（通过时 46/0），是 round12 脚本既有的偶发问题，与
   本轮改动无关（基线时源码尚未改动）。实施后 sweep 该脚本一次通过，
   故本轮门禁按通过计；后轮若再遇同错，单跑重验即可，不必改源码。
   （`flutter test` 在本 VM 上仍跑不起来，llamadart `.so` 是 arm64，
   宿主 x64——历史环境问题，同往轮。）
6. 次选方向：① 工作区外写纳入 provider 的首切片（方案 A）已于 round27
   落地，见 §23；③ Windows 阶段 2（须 CI `windows-latest` 或真实
   Windows 宿主实测 cmd marker 三条）；⑤ 方案 B（触发条件仍未满足时不做）。

## 23. round27：技能文本保存经 provider 写（方案 A 首切片）

基线 `bd8c00b3430a`（round26 终点）。本轮把录制 skill 库的保存动作从
provider 之外收进 provider：同一类写动作（agent 文件写）早已受
`workspace.write` 策略管制、进写审计，skill 保存此前直写盘、不受管制、
不进审计——本轮收掉这个口子。另顺手修 `model3d.dart:395` 的过时文案一行。

### 23.1 两个前置决策（本轮拍板）

- **文件布局：整库单文件 `skills.json` 不变，不拆每 skill 一文件。**
  provider `writeFile` 本身就是整内容写，与整库序列化一一映射；只换
  transport、不换 storage，`load` / `put` / `delete` / `rename` 全不动，
  round11 测试零改动。并发仍是 last-writer-wins——现状 `_save` 本就无锁，
  provider 路径不恶化也不改善；真实多写者今天不存在（唯一写入口是
  `core/skills/recorded` 缝），不为假想并发付重构代价。
- **目录可见性：`/workspace/skills/`，不用 `/workspace/.tga/skills/`。**
  仓内根本没有 `.tga/` 目录约定（全仓 grep 零命中）；隐藏不提供任何访问
  控制（`resolveLocalPath` 不排除 dot 段）；且工作区树枚举
  （`_workspaceTreeBlock`）跳过 dot 条目，`.tga/` 在界面清单里完全不可见，
  用户找不到自己的库。误删已有两层缓解：`load()` 损坏恢复（移走
  `.corrupt-<ts>`）+ 迁移时旧文件保留作备份。

### 23.2 改动（3 源码文件 + 1 文案行 + 本节；无新增操作页面）

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/skill_recorder.dart` | SkillStore 新增可选 `saveViaProvider` 回调（typedef `SkillLibraryWriter`，与 `SandboxProviderRegistry.writeFile` 同形）+ 常量 `libraryGuestPath = '/workspace/skills/skills.json'`；`_save` 抽 `_encode()`，provider 首选、写后校验（读 `_file` 比对字节）通过才算成功，回调 `!ok`/抛异常/校验不一致时回退本地 tmp+rename 写；`load()` 不动；`put` / `delete` / `rename` 返回值透传 `via`（`provider` / `local-fallback`，见 23.4） |
| `frontend/lib/harness/builtin_plugins.dart` | `KernelHost` 新增可选字段 `sandboxWrite`（+ `sandboxDir`，插件层不硬拼 `'sandbox'`）；构造点注入回调 + 新 dir + 一次性迁移（旧文件保留作备份、不删；新文件已存在不覆盖；失败不阻断） |
| `frontend/lib/harness/embedded_backend.dart` | `_kernelHost()` 只加两行接线（`sandboxWrite` → `registry.writeFile`，`sandboxDir` → `store.sub('sandbox').path`）；`registry` 在 `:179` 已构造，调用点 `:674` 在其后，顺序安全 |
| `frontend/lib/harness/model3d.dart` | `:395` 只改文案：`'PLY 文本解析仅支持 ASCII 格式，二进制 PLY 请走 fromPlyBytes（parseBytes）'`；行为不变，`fromPly` 遇 binary 头仍抛 `MeshFormatException` |
| `docs/CODE-AUDIT-0.0.41.md` | 本节 |
| （本地，不进补丁）`frontend/test/skill_recorder_round11_test.dart` | 纯新增一个 group（provider 成功 / 失败回退各一用例）；既有断言零改动 |

刻意不做的事：不做 `writeBytes`（skill JSON 是 String）；不做每 skill
一文件（留待真实多写者出现时）；不做 `.tga` 隐藏约定；不做方案 B/C；
不新造策略工具名（复用 `workspace.write`）；不改 `SkillSecretScanner`
（不在 `_save` 时重扫）；不改 `load()` 损坏恢复语义；不改任何
`allowOutside`；不改 `resolveLocalPath` / `resolveGuestPath`；不新增
操作页面。`sandbox_provider.dart` **零改动**（provider 不知道 skill 概念）。

写后校验与 `load()` 成立的前提（已核查，非假定）：Local 后端落点为
`<store.root>/sandbox/skills/skills.json`，与 SkillStore 的 `dir` 同一
文件；proot 后端的 `store` 就是同一 `HarnessStore`
（`proot_sandbox.dart:46` + `embedded_backend.dart:415`），两后端同根，
`load()` 经 File 直读的前提成立。

### 23.3 验证（主 agent 跑；数字以实测为准）

- 新脚本 `check_skill_save_round27.dart`：**43 passed / 0 failed**（§0
  SkillStore provider 分支行为 17、§1 等价性 3、§2 结构 13，其中
  §2.8b `fromPly` 对 binary 头仍抛错；fake provider 写盘模拟 provider
  落盘到工作区宿主目录）。预跑（实施前，独立
  `check_skill_save_round27_pre.dart` 只跑 §1/§2）：**9 passed / 4 failed**，
  失败恰为 4 项新行为断言（§2.1/§2.3/§2.4/§2.8），回归项全过——与预期一致；
  实施后预跑脚本 13/0 全过。脚本编写中的两处自修：§2.2 的 `'.tmp'` 字面量
  应为 `.tmp`（源码里是 `${_file.path}.tmp`）；§2.3 须接受 `sandboxDir()`
  之外的拼写（见 23.4）——均为脚本自身问题，源码无错。
- round21/22/23/24/25/26 脚本副本（重指新树）：**92/91/43/27/26/43 全过**。
- pytest 全套：**269 passed / 8 skipped**，rc=0，与基线持平。
- `flutter analyze` 全量：**0 issues**。
- conformance：本地版 **53 passed / 0 failed**；远程版 28 passed / 2 failed
  （2 条已知过时断言，与基线一致）。
- 全量 VM 回归 sweep（31 脚本，均重指新树）：**全部 rc=0，OVERALL fail=0**。

### 23.4 本轮实测纠正（设计基线漂移，均已核实）

1. **KernelHost 新字段须为可选，不可为 required（设计原案有误）。**
   设计称构造点全仓唯一，但 `plugin_kernel_test.dart:862` 与
   `plugin_kernel_customization_test.dart:37` 另有两处 KernelHost 构造；
   补丁按规则不含测试文件，required 会让远程 `flutter analyze` 报
   4 issues。实施中 analyze 先报 4 issues，遂改为可选（nullable）字段：
   不传时 SkillStore 走旧行为（直写盘），`sandboxDir` 不传时落盘目录回
   退 `dataDir()/skills`、迁移跳过。改后 analyze 回到 0 issues。
   这是与 round25 设计“required 安全”结论的直接纠正。
2. **`put` / `delete` / `rename` 须透传 `via`（设计未明说）。**设计称三处
   “只看 `saved['ok']`”，但 `_save` 是私有方法，`via` 不透传则调用方与
   断言都看不到走了哪条路；本轮在三处返回值里加了
   `if (saved['via'] != null) 'via': saved['via']`（向后兼容，round11
   测试只读 `['ok']`，零改动）。
3. **`skills.json` 移出 `<store.root>/skills` 后不再出现在 `skills_list`。**
   旧位置的库文件曾被 `scanFiles('skills', {'.md', '.json'})` 列进技能池
   并尝试当技能文档解析——现状小瑕疵；迁移后不再列入，可视为顺带修正。

### 23.5 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 23.3）。
2. **降级须明说：provider 路径丢 tmp+rename 与 chmod 0600。**
   Local `writeFile` 无此二者；且文件进入用户可见的工作区后，用户本人
   本就可读，0600 的保密意义已随可见目录决策消失。本地回退路径仍
   chmod 0600。补偿三层：写后校验 + `load()` 损坏恢复（移走
   `.corrupt-<ts>`）+ 回退本地写。残余：极端情况下一次保存丢失（库从空态
   开始，损坏文件可手动恢复）——从“无”变为“小但存在”。
3. **新管制面：skill 保存从此受 `workspace.write` 策略管制。**用户若配了
   ask 规则（如 `^/workspace/skills` 或更宽的写 ask 规则），**首次保存会
   被拦、须在安全中心批准一次**，以前直写盘从不被拦。这是 ① 的本意
   （纳入管制），不是 bug。
4. **接线执行路径 VM 跑不到**：`builtin_plugins.dart` /
   `embedded_backend.dart` 进不了纯 Dart VM；覆盖它的是 §0 的 SkillStore
   单测 + §2 的源码文本断言（与 round25 对 `workspace_mapping.dart` 的
   处理同款）。端到端（真实录制 → `stop` → provider 写 → 安全中心 ask
   审批 → 批准 → 工作区落盘 → 重读）须有 UI/真机，留待有环境的轮次或
   用户侧验证。
5. **本地测试用例不进补丁**：`skill_recorder_round11_test.dart` 新增的
   group 只在本地；既有断言零改动，远程套件不受影响、不会失败——**与
   round25 不同，本轮无需 cosmo 同步测试文件**。但 round25 遗留仍待
   cosmo 同步：远程 `frontend/test/workspace_mapping_test.dart:190-193`
   的断言仍为 host 形，round25 合并后远程套件在该用例上仍会失败，直到
   cosmo 把该断言改为 guest 形；round26 新增的 2 个 PLY 二进制用例也在
   本地 `model3d_test.dart` 里，未推，cosmo 若想同步可自行合并（非必需）。
6. 旧 `skills.json` 保留在 `<store.root>/skills/skills.json` 作备份，不删除；
   用户误删新文件时可手动拷回。
7. 次选方向：③ Windows 阶段 2（须 CI `windows-latest` 或真实 Windows
   宿主实测 cmd marker 三条）；⑤ 方案 B（触发条件仍未满足时不做）；
   ① 的后续：真实多写者出现时切每 skill 一文件（A2），或把其他内置数据
   目录按同样模式纳入 provider。

## 24. round28：根治 kernel dispose 排空竞态（`flush()`）

基线 `28d3f0cf52ef`（cosmo 2026-12-02 23:06 单提交，父链即 round27 终点
`1855b7e9b9b7`）：移除侧栏液态玻璃入口、修复开关吞点击、回退花哨美化
（8 文件 +49/−575）。审计结论：全部是 cosmo 自己 round24/25 液态玻璃
工作的部分回退，与 rounds 20–27 改动文件零交集，直接接受、无冲突；
删掉的展厅页在全树零残留引用。融合 = 直接用新树，无需三方合并。
round25 遗留继续有效：远程 `workspace_mapping_test.dart:189-192` 仍为
host 形断言，cosmo 本次未同步；本轮不动该文件。

### 24.1 竞态根因（round26/27 基线偶发残留目录的真因）

`PluginKernel.emit`（`plugin_kernel.dart:937`）用
`unawaited(_persistEvent(...))` 发布事件，`FileKernelPersistence.appendEvent`
把写挂到 `_writeChain` 上异步执行，链回调先 `dir.create(recursive: true)`
再写 `kernel_events.jsonl`——**删掉的目录会被一次迟到的写重新建出来**。
`PluginKernel.dispose()` 只 unmount + emit `kernel.shutdown`（自身也是
fire-and-forget），没有任何排空；`KernelPersistence` 抽象只有
`appendEvent/readEvents/writeConfig/readConfig`，无 flush 方法。测试脚本
的 finally 直接删目录时，只要还有一笔写在链上未完成，删除后就会重建
目录并写入事件 → 残留 `/tmp/tga_round12_guard_*`。这不只是测试问题：
生产关机路径（`embedded_backend.dart:9296` 的 `await _kernel?.dispose()`）
同样不排空，关机时会丢尾部事件。只修测试的 finally（例如先调一次
`readEvents()` 排空）只能掩盖问题，故修生产代码。

### 24.2 改动（1 源码文件 + 本节；无新增操作页面）

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/plugin_kernel.dart` | ① `KernelPersistence` 抽象加 `Future<void> flush();`（排空已入队待写事件；Memory 实现为空操作）；② `FileKernelPersistence.flush()`：`await _writeChain;`（链自带 catchError 自愈，await 不会抛）；③ `MemoryKernelPersistence.flush()` 空实现；④ `PluginKernel.dispose()`：shutdown emit 之后 `await persistence.flush();` 再返回 |
| 本节 | 竞态根因、改动、验证、诚实边界 |

等价性与影响面：`KernelPersistence` 实现全仓只有这两个，都在
`plugin_kernel.dart` 内（`lib/` + `test/` 全仓 grep 无第三个实现），加
方法不破坏树外实现；`dispose()` 调用方全仓只有生产关机一处；
flush 的代价是关机时多等一次写链排空，不影响热路径（emit 仍
fire-and-forget，落盘失败仍只吞掉不崩）；时序保证：`emit` 内
`_persistEvent` 同步执行到第一个 await，即 `appendEvent` 已同步把写挂
上 `_writeChain`，因此 dispose 里“先 emit shutdown、再 flush”能保证
shutdown 事件本身也被排空。`writeConfig` 不是竞态源（`_persistConfig`
内已 await），本轮不动。

### 24.3 验证（主 agent 跑；数字以实测为准）

- 扩展已存在的 `check_kernel_guard_round12_r28.dart`（本地，不进补丁）：
  新增 §8：kernel 声明提到 try 外；finally 内先 `await kernel.dispose()`，
  再断言 `${tmp}/kernel_events.jsonl` 存在且末行 topic 为
  `kernel.shutdown`（证明 flush 真把关机事件写盘了），再删目录、断言
  目录不存在。既有 46 断言零改动。**实测：50 passed / 0 failed。**
  旧树预跑（同一脚本重指 `bd8c00b3` 树）：**49 passed / 1 failed**，失败
  恰为 §8“末行是 kernel.shutdown”（实际为 `kernel.dependencies_verified`），
  且跑完留下一个残留目录 `/tmp/tga_round12_guard_WKAUVP`——旧行为的竞态
  当场复现，§8 的检测能力得证。
- 另修 1 处本地检查脚本过期期望（不进补丁）：cosmo 新提交删了
  `sidebar.liquidGlass` 入口，`check_sandbox_audit_backends_round18_r28.dart`
  §6 的 34 条映射期望改为 33 条并删该入口断言，否则全量 sweep 误报。
  **实测：212 passed / 0 failed。**
- 10 次循环跑：每次跑完断言 `/tmp/tga_round12_guard_*` 无残留（竞态偶发，
  单次通过不证明根治）。**实测：10 次全部 50/0，残留目录 0 个。**
- round21/22/23/24/25/26/27 脚本副本（重指新树）：**92/91/43/27/26/43/43
  全过**（round21 快照 92、round22 回滚 91、round23 marker 43、round24
  marker/SSH/快照 43/27/92、round25 marker/SSH/grantKey/回滚/快照
  43/27/26/91/92、round26 PLY 二进制 43、round27 技能保存 43；另 round13
  守卫 110/0、round18 脏态 98/0）。附注：round23 脚本原为 42 项断言，
  基线记录误写为 43；本轮 §2 修正后为 43 项（新增 1 项 SSH 委托断言），
  旧树原版实测确为 42/0，见运行记录。
- 6 个本地 `_FailingWritePersistence`（round21/22/24/25 快照、round22/25
  回滚、round18 脏态）须补 `flush() => _inner.flush()` 才能通过编译：
  抽象类加方法后，本地 fake 实现不补会编译失败；这是预期内的连带改动，
  只在本地脚本里，仓内 `frontend/test/` 无第三个实现，`flutter analyze`
  不受影响。
- pytest 全套：**269 passed / 8 skipped**，rc=0，与基线持平。
- `flutter analyze` 全量：**0 issues**。
- conformance：本地版 **53 passed / 0 failed**；远程版 28 passed / 2 failed
  （2 条已知过时断言，与基线一致）。
- 全量 VM 回归 sweep（31 脚本，均重指新树）：**全部 rc=0，OVERALL fail=0**。

### 24.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 24.3）。
2. 生产关机路径（`embedded_backend.dart:9296`）的 flush 未在真机上实跑；
   Windows 上“删打开文件失败”的语义与 Linux 不同，本修复不验证 Windows。
3. flush 只保证已入链的写落盘：进程被强杀时仍可能丢事件；`readEvents()`
   的排空语义是既有行为，本轮不改。
4. 本轮无需 cosmo 同步测试文件：既有断言零改动，新增 §8 只在本地
   r28 脚本里；round25 遗留（远程 `workspace_mapping_test.dart` host 形
   断言）与 round26 遗留（2 个 PLY 二进制用例在本地 `model3d_test.dart`
   里）原样延续。
5. 次选方向：MemoryStore 按 round27 方案 A 纳入 provider 写（须先拍板隐私
   决策：0600 私有文件 → 工作区可见文件 + 保存可能过 `workspace.write`
   审批）；Rakazo #9 Super agent 管其他 agent（唯一完全未做，须先做设计
   审计）；③ Windows 阶段 2；⑤ 方案 B（触发条件仍未满足时不做）。

## 25. round29：Rakazo #9 补完第一步——agent 注册表持久化 + 注册/注销路由打通

基线 `647cb2a0ef10`（round28 终点，cosmo 2026-12-03 05:13 合并
round28-push）：HEAD 未变，cosmo 无新提交，无需融合。完整设计审计见
运行记录（`round29_super_agent_design_draft.md`，306 行）。

### 25.1 前提纠正：#9 不是“唯一完全未做”

round28 记录称 #9 是“唯一完全未做”，本轮实测证伪：**#9 的核心机制已
在 round-11 落地**——`frontend/lib/harness/agent_manager.dart`（628
行，头注释自述即 Rakazo #9）已有 `AgentRegistry`（注册/注销/列出/分组/
管理权证明）、受限工具集（`listAgents`/`groupAgents`/`updateInstruction`/
`updateModel`/`scheduleRoutine`）、改指令审批 + 乐观锁 + 密钥扫描，并有
7 个 Dart 测试与 `embedded_backend.dart:687-703, 732-776, 1524` 的真实
接线。真正缺失的是把机制闭环的四层接线：① 注册表无持久化、重启即失；
② 注册/注销路由根本不存在，`registerAgent`/`unregisterAgent` 不可达；
③ Super agent 自身无法调用这些管理工具（`super_agent.dart` 中
`version`/`registry`/`manage`/`approval`/`AgentManager` 均为 0 处引用）；
④ 指令/模型配置存在双源头（`AgentManager` 注册表 vs `AgentsStore` 的
`agents.json`），用户侧改动完全绕过审批、版本与审计。本轮做第 ①②
步；③④ 按设计文档分阶段做，④ 的双源头方案（A：`AgentsStore` 为唯一
事实源、注册表为投影；B：注册表独立持久化、定期对账）须用户拍板。

### 25.2 改动（2 源码文件 + 本节；无新增操作页面）

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/embedded_backend.dart` | ① 启动时恢复注册表：`_bootKernel` 构造 `_agentManager` 后 `await _restoreAgentRegistry()`；读 `agents_registry.json`（`HarnessStore.readJson`，缺失/损坏按空处理），`loadJson` 后若 super 自身不在表内则重登记一次（`loadJson` 会先清表，旧文件/手改文件下管理权不可无主）；② 管理写成功后落盘：`_persistAgentRegistry()` 全量 `toJson` 写回同一文件（`store.writeJson` 的 tmp+rename 原子写；写盘失败只记 `TGA_AGENT_REGISTRY_PERSIST_FAIL` 日志、不抛异常、不阻断已成功的管理调用，与 `ApprovalGate._writeJson` 同规则）；③ `_onAgentManager` 补 `register`/`unregister` 两个 case；`update_instruction`/`update_model` 成功（`ok == true`）后同样落盘，needs_approval/冲突/拒绝均未改表、不写盘；`schedule_routine` 不改注册表，不落盘 |
| `frontend/lib/harness/agent_manager.dart` | `AgentRegistry.managementTools` 补 `registerAgent`/`unregisterAgent`（由 5 项增至 7 项；此前工具集漏了这两项，且后端路由上也不可达）。`toolsFor` 仍只对 super 返回全集，子 agent 仍为空集；round11 测试（`toolsFor(superId) == managementTools`）不受影响 |
| 本节 | 前提纠正、改动、验证、诚实边界 |

等价性与影响面：注册表是小 N 单文件（个人设备个位数到两位数 agent），
全量写回足够；恢复是逐字还原落盘记录，不再过密钥扫描——与
`AgentsStore` 的 `agents.json` 同信任模型（写入侧已由
`registerAgent`/`updateInstruction` 的 `SecretScanner` 把关；落盘文件
含指令正文，与 `agents.json` 含 `systemPrompt` 同级敏感度，不额外进
工作区、只存应用私有目录）。`loadJson`/`toJson` 已存在，本轮只接线，
不改其语义；`AgentManager` 构造即登记 super 自身的行为不变；`caller`
仍写死为 `'super'`（设计文档 §2.2：阶段一先不动此硬编码，待调用链
闭环后再改为可验证的调用身份）。启动时多一次读盘（文件不存在即空），
管理写成功后多一次全量写盘，不影响热路径。

### 25.3 验证（主 agent 跑；数字以实测为准）

- 新脚本 `check_agent_registry_persist_round29.dart`（本地，不进补丁，
  64 断言）：注册 2 子 agent → 落盘 → 重建注册表内容全等（指令正文、
  版本、分组、管理权）；审批改指令（先 needs_approval、批准后同一版本
  重试写入、版本 +1、旧版本报冲突且不产生新待审批）→ 落盘重建后仍为
  新指令 v2；改模型 → 落盘重建后仍为新模型；注销 → 落盘重建后仍不在；
  管理权/工具集（super 7 项、子 agent 空集、子 agent 注册被拒）、密钥
  扫描（`sk-` 指令拒绝、审计只记元数据）、列表摘要不含指令正文；恢复
  守卫（`loadJson([])` 后 super 暂失、守卫重登记恢复管理权；坏条目空 id
  被跳过）；静态断言 17 项（恢复/落盘方法、路由 case、写盘后落盘、未
  新增操作页面）。**实测：64 passed / 0 failed。**
- 另修 1 处本地检查脚本过期期望（不进补丁）：round11 脚本断言 super 有
  5 个管理工具，本轮补齐后为 7 项，期望改为 7。**实测：64 passed /
  0 failed。**
- round21/22/23/24/25/26/27 脚本副本（重指新树）：**92/91/43/27/26/43/43
  全过**；round13 守卫 110/0、round18 脏态 98/0、round18 后端 212/0、
  round12 guard 50/0（含 §8）。
- pytest 全套：**269 passed / 8 skipped**，rc=0，与基线持平。
- `flutter analyze` 全量：**0 issues**。
- conformance：本地版 **53 passed / 0 failed**；远程版 28 passed / 2 failed
  （2 条已知过时断言，与基线一致）。
- 全量 VM 回归 sweep（31 脚本，均重指新树）：**全部 rc=0，OVERALL fail=0**。

### 25.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 25.3）。
2. 本轮只打通注册表持久化与注册/注销路由：Super agent 仍无法直接调用
   管理工具（`super_agent.dart` 的 `handle()` 尚无 `agent_manage` 分支），
   调用仍经 `_onAgentManager` 路由且 caller 写死为 `'super'`；双源头
   （`AgentsStore` vs 注册表）仍未统一，用户在 agent 页面改指令仍绕过
   审批与版本——均按设计文档第二、三阶段做。
3. 仍需用户拍板的决策（设计文档 §4，全 6 项）：双源头方案 A/B；改模型/
   排例程的默认审批档（Ask 还是 Deny）；Super agent 能否改自身指令
   （现状禁止，建议保持）；`owner == 'user'` 的 agent 被改时审批人是否可
   委托；三方密钥规则是否抽公共真源并动 `im/audit.py`；`kind` 取值表与
   外部 agent 是否允许注册。
4. round25 遗留（远程 `workspace_mapping_test.dart` host 形断言）与
   round26 遗留（2 个 PLY 二进制用例在本地 `model3d_test.dart` 里）原样
   延续，仍待 cosmo 同步；本轮不动这两个测试文件。
5. 次选方向：MemoryStore 按 round27 方案 A 纳入 provider 写（须先拍板隐私
   决策）；Rakazo #9 第二阶段（审批卡补 diff + 指令历史版本文件 + 改模型/
   排例程纳入审批）；③ Windows 阶段 2；⑤ 方案 B（触发条件仍未满足时不做）。

## 26. round30：审批卡过期 + 密钥规则统一真源 + 注册表字段准备（阶段一余项）

### 26.1 三方 diff 结论（实测，实施前以三处源码为准）

| 实现 | 位置 | 模式 / 规则 | 用途 |
|---|---|---|---|
| `SecretScanner` | `frontend/lib/harness/agent_manager.dart:118-160` | 4 模式：`authScheme`（Bearer/Basic 认证头）、`secretKeyValue`（敏感键值）、`tokenPrefix`（`sk-`/`ghp_`/`gho_`/`xox…`）、`privateKeyHeader`（PEM 私钥头） | 写入侧拒写，命中即拒 |
| `SecretRedactor`（Dart） | `frontend/lib/harness/audit_log.dart:118-135` | 2 模式：`_authScheme`、`_secretKeyValue`，与前者**逐字相同**；无 token 前缀、无私钥规则 | 落盘侧脱敏 |
| `SecretRedactor`（Python） | `im/audit.py:137-162` | 2 模式：`_auth_scheme`、`_secret_key_value`，与 Dart 前 2 个逐字相同（Python 语法）；无 token 前缀、无私钥规则 | Python 侧落盘脱敏 |
| `MemorySecretRedactor` | `frontend/lib/harness/memory_store.dart:125-164` | 3 模式：前 2 个逐字相同 + `_bareToken`（`sk-`/`ghp_`/`gho_`/`xox…`/`AKIA…`/`glpat-`，阈值与 Scanner 不同，如 `ghp_` 须 20 字符）；但 `redact` 只用前 2 个，`_bareToken` 只用于 `containsSecret` | 记忆级检测（拒存） |
| `SkillSecretScanner` | `frontend/lib/harness/skill_recorder.dart:96-210` | 7 条目的性规则：`_authScheme`（变体：值 ≥8 字符）、`_secretKeyValue`（同文）、`_sensitiveKeyName`（参数名本身敏感）、`_tokenPrefix`（更宽：`sk-proj-`、`ghu_`/`ghs_`/`ghr_`、`github_pat_`、`AKIA`、`glpat-`、`hf_`、`dapi`、PEM 头）、`_jwt`、`_urlCredentials`、`_highEntropy`（≥32 字符高熵串）；另有目的性脱敏 `redactForAudit`（200 字截断 + 全段占位兜底） | 技能录制判定（拒录） |

结论：`SecretScanner` 4 模式 ⊃ Dart `SecretRedactor` 2 模式 ＝ Python 2
模式；`MemorySecretRedactor` 3 模式但 `redact` 只用 2 个、另有
`_bareToken` 只用于 `containsSecret`；`SkillSecretScanner` 7 条目的性
规则。本轮只统一 Dart 侧（`secret_patterns.dart`）；Python、Memory、
Skill 三处不动（原因见 26.4）。

### 26.2 改动（6 个进补丁文件）

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/secret_patterns.dart`（新文件，纯规则表，无 UI） | `SecretScanner` 的 4 个正则逐字照搬为共享真源，另加 `privateKeyBlock`（PEM 整块，dotAll，仅脱敏用）；提供 `redactSecrets`，顺序固定：① PEM 整块 → `***`（先做，防止块内 base64 行被后两条规则误伤）；② authScheme → `${m[1]} ***`；③ secretKeyValue → `${m[1]}${m[2]}***`；④ tokenPrefix 全匹配 → `***`；⑤ 孤立的 PEM 头（无 END 块的截断头）→ `***`。空串原样返回。文件头注释写明：Dart 侧唯一真源；Python 侧仍独立；Memory/Skill 是目的性变体，暂不并入 |
| `frontend/lib/harness/agent_manager.dart` | `SecretScanner` 的 4 个正则改为引用共享模式，`scan` 的判定顺序与返回的模式名（bearer_auth / secret_key_value / token_prefix / private_key）不变——行为零变化；头注释「同规则」表述改为指向唯一真源。`_audit` 的 `on Object` 静默吞错改为记一条告警日志再吞（照 `approval_gate.dart` 的 `_writeJson` 同款写法），不改审计语义、不阻断动作 |
| `frontend/lib/harness/audit_log.dart` | `SecretRedactor.redact` 改为调用共享 `redactSecrets`。行为变化是预期内的修复：裸 `sk-…` / `ghp_…` / `xox…` 令牌与 PEM 私钥块今后也会被脱敏（此前只脱前 2 类）；`security_policy_test.dart` 的 SecretRedactor 分组旧期望仍成立 |
| `frontend/lib/harness/approval_gate.dart` | `requestApproval` 创建条目时增 `expires_at`（`created_at + approvalTtlMs/1000.0`，10 分钟，与令牌 TTL 对齐）；新增 `_pruneExpired` helper（缺 `expires_at` 的旧条目按 `created_at + approvalTtlMs/1000.0` 推导过期时刻；照 `sandbox_takeover.dart`「每次读取先清过期」模式）；`requestApproval`、`listPending`、`resolveApproval` 三处读取后先清过期条目，删掉的落盘（`_save`）；`listPending` 改为走 `_guard` 并在有清理时 `_save`。`resolveApproval` 遇到已过期条目：从待审批移除、不发令牌，返回该条目副本并置 `status: 'expired'`、`resolved_at: now`、`resolved_by: 'system'`。调用方核查（本轮 grep 全仓库）：生产代码里 `resolveApproval` 只有测试调用，不存在把非 null 一律当作已批准处理的调用方；`listPending` 的生产调用方只有 `embedded_backend` 的待审批只读展示 |
| `frontend/lib/services/agents_store.dart` | `TgaAgent` 增 4 个字段（只做字段准备，不加任何同步/投影/审批代码——双源头方案仍待用户拍板）：`instructionVersion`（int，默认 1）、`modelVersion`（int，默认 1）、`owner`（String，默认 `'user'`，空串回退 `'user'`）、`kind`（String，默认 `'worker'`，取值限定在 {'super','worker','role','external'}，不在集合内回退 `'worker'`）；构造器参数、toJson、fromJson（缺失回退默认）、copyWith 全部跟上；类头注释的字段清单已更新。行为零变化 |
| 本节 | 三方 diff 结论、改动、验证、诚实边界 |

未动（按任务要求）：`im/audit.py`、`MemorySecretRedactor`、
`SkillSecretScanner`——只把 diff 结论记入本节与运行记录。

### 26.3 验证（主 agent 跑；数字以实测为准）

- 新脚本 `check_round30_secret_and_approval.dart`（本地，不进补丁，
  68 断言）：SecretScanner 4 类模式各命中、模式名与旧行为一致、无密钥
  文本不命中；SecretRedactor 旧用例全过（逐字取自
  `security_policy_test.dart` 的 SecretRedactor 分组）、新增裸 sk- /
  ghp_ / xox 令牌被脱为 `***` 且不留原文、PEM 整块整体被脱、截断的孤立
  PEM 头被脱、含密钥的 JSON detail 脱敏后不含原文；ApprovalGate（临时
  目录）：新条目 `expires_at = created_at + 600`、过期后 listPending 不
  再返回且落盘文件已清理、resolveApproval 对过期条目回 `expired` 且不发
  令牌（随后 consumeApproval 为 false）、未过期条目正常批准仍发令牌、
  旧格式条目（无 `expires_at`）按 `created_at + 600` 推导过期；
  TgaAgent：fromJson 缺失新字段回退默认、round-trip 保留新字段值、
  copyWith 改单个字段不影响其他、旧格式 agents.json 读入默认 + 改字段
  落盘重读保留；AgentManager 接线：改后扫描仍拒写裸 sk- 指令、审计写入
  抛错不阻断注册（告警日志行实测出现）、审批卡带 `expires_at` 的完整改
  指令流程；静态断言 10 项（真源接线、Python 未动、未新增操作页面）。
  **实测：68 passed / 0 failed。**（TgaAgent 一节跑在真实
  `agents_store.dart` 上；因真实 `path_provider` 牵出 dart:ui、plain
  Dart VM 无法加载，运行用了测试桩 package config——只把
  `path_provider` 指到一个仅暴露 `getApplicationDocumentsDirectory` 的
  桩，脚本从不调用 `AgentsStore.instance()`，桩体从未被执行；其余包
  全部解析到真实树与 pub 缓存。）
- 既有测试（直接 `dart --packages=… test/xxx_test.dart` 运行；
  `flutter test` 与 `dart test` 均被 llamadart arm64 原生库挡住）：
  `approval_gate_test.dart` **7 passed**、`agent_manager_round11_test.dart`
  **7 passed**、`pages_approval_test.dart` **6 passed**；
  `memory_layers_round10_test.dart` **13 passed / 1 failed**——该失败为
  改动前已存在的测试文件缺陷（见 26.4），改动前后输出逐字一致；
  `security_policy_test.dart` import `flutter_test`（dart:ui），plain
  Dart VM 编译不过，其 SecretRedactor 分组 6 条期望已逐字复核进新脚本
  §2.1–§2.6，未改原文件。
- round21/22/23/24/25/26/27 脚本副本（重指新树，sweep 内）与基线持平；
  round13 守卫 110/0、round18 脏态 98/0、round18 后端 212/0、round12
  guard 50/0（含 §8）。
- pytest 全套：**269 passed / 8 skipped**，rc=0，与基线持平。
- `flutter analyze` 全量：**0 issues**。
- conformance：本地版 **53 passed / 0 failed**；远程版 28 passed / 2 failed
  （2 条已知过时断言，与基线一致）。
- 全量 VM 回归 sweep（31 脚本，均重指新树）：**全部 rc=0，OVERALL fail=0**。
- 文件数核对：工作树无 `.git`（`git diff` 不适用），与种子树
  `tangram-agent-647cb2a0` 逐文件 `diff -rq`（排除 `.dart_tool` 等生成
  目录），恰为 6 个进补丁文件，无测试文件被改动。

### 26.4 仍然保留的诚实边界与已知局限

1. 未编译、未真机运行（同往轮）；`flutter analyze` + pytest + 全量 sweep
   由本轮跑过（见 26.3）。
2. `memory_layers_round10_test.dart` 的 1 个失败是改动前已存在的测试文件
   缺陷：密钥拒绝测试在 6 次保存全部被拒后直接
   `readAsString(memory_layers.json)`，而被拒的保存从不写文件，文件不存
   在 → `PathNotFoundException`。`memory_store.dart` 本轮未动；改动前后
   输出逐字一致（已 diff）；权威断言在
   `check_memory_layers_round10_r12_r30.dart`（sweep 内，全过）。测试文件
   按规则不改，留待后续轮次或 cosmo 修测试本身。
3. Python 侧未动：`im/audit.py` 仍为独立 2 模式实现，裸令牌与 PEM 块仍可
   原样进 Python 侧审计日志——待用户拍板是否对齐（设计文档 §4 第 5 项）。
   `MemorySecretRedactor` 与 `SkillSecretScanner` 是目的性变体（记忆级
   检测 / 技能录制判定，各有额外规则与不同阈值），暂不并入。
4. 已知缺口（本轮实测发现，未改）：共享 `tokenPrefix` 的 `sk-` 分支不含
   连字符（`[A-Za-z0-9]{8,}`），`sk-proj-…` 形令牌既不被 `SecretScanner`
   拒绝、也不被 `redactSecrets` 脱敏；Memory 的 `_bareToken` 与 Skill 的
   `tokenPrefix` 都含 `sk-proj-`。这是 `SecretScanner` 原有模式的既有行
   为，本轮逐字照搬故原样保留；是否放宽模式须另走评审（放宽会扩大拒绝面）。
5. 截断的孤立 PEM 头只脱头本身，残留的 base64 体行按任务定义保留（无 END
   块时无法界定块边界）；完整 PEM 块整块脱净。
6. 审批卡过期是惰性清理：过期条目在下一次读取（`requestApproval` /
   `listPending` / `resolveApproval`）时才被清掉并落盘；两次读取之间，
   落盘文件里仍可见已过期条目。令牌本身仍只存内存、重启失效。
7. round25 遗留（远程 `workspace_mapping_test.dart` host 形断言）与
   round26 遗留（2 个 PLY 二进制用例在本地 `model3d_test.dart` 里）原样
   延续，仍待 cosmo 同步；本轮不动这两个测试文件。
8. 仍需用户拍板的决策（设计文档 §4，全 6 项）原样延续；本轮只做了阶段一
   余项中的字段准备，未做双源头统一、未做审批卡 diff、未做指令历史版本
   文件、未给改模型/排例程加审批。

## 27. round31：共享密钥真源补 `sk-proj-` 项目令牌分支（评审 + 修复）

### 27.1 评审结论

- 缺口复现（round31 选型，`/tmp/repro_skproj_r31.dart`，真实
  `secret_patterns.dart` 引用）：裸 `sk-proj-<48 位>` 句中出现时，
  `tokenPrefix` 不命中，`redactSecrets` 原样保留；对照组裸传统
  `sk-<48 位>` 命中并脱为 `***`；`api_key=sk-proj-…` 键值形态已被
  `secretKeyValue` 兜住。结论：**只有「无键名的裸 `sk-proj-…`」漏网**。
- 影响面（两条真实泄漏路径，均已核对调用链）：① 写入侧——
  `SecretScanner.scan`（`agent_manager.dart:143`）被 `registerAgent` /
  `updateInstruction` / `updateModel` / `scheduleRoutine` 调用，含裸
  `sk-proj-` 的指令 / 模型名 / 例程提示词此前会通过扫描、持久化进
  `agents_registry.json`；② 落盘侧——`SecretRedactor.redact`
  （`audit_log.dart:127`）在 `AuditLog.append` 落盘前脱敏，含裸
  `sk-proj-` 的审计 detail 此前会原样写入 `audit/audit.jsonl`。
- 放宽边界决策：**只补 `sk-proj-` 专支，不动通用 `sk-` 支，不扩其他
  前缀**。被拒绝的通用支放宽方案（`sk-[A-Za-z0-9-]{8,}`）会同时命中
  `sk-test-123`（`harness_test.dart:353` 的真实凭据哨兵）与
  `sk-foo-bar-baz-qux` 类连字符普通词——误伤类已证实存在，故否决。
- 排除项：`sk-ant-`（Anthropic）、`sk-svcacct-`、`github_pat_`、
  `AKIA`、`glpat-`、`hf_`、`dapi`、JWT、URL 凭据、高熵串一律不进共享
  真源——仓库 grep 零证据表明这些形态出现在 TGA 的写入路径上；Skill
  侧已有其中一部分，那是录制判定的目的性规则，不应无证据地扩进写入
  侧拒绝面。若日后出现证据，另走一次评审。
- 三方比对：Skill 侧（`skill_recorder.dart:117-119`）与记忆侧
  （`memory_store.dart:136-141`，`_bareToken` 尾部含连字符）此前已
  覆盖 `sk-proj-`，不动；`account_ops.dart:236, 266` 前缀检查已覆盖
  `sk-` 前缀，不动；`im/audit.py` 仍为独立 2 模式，裸 `sk-proj-`
  仍可原样进 Python 侧审计日志——待用户拍板是否对齐（设计文档 §4
  第 5 项），本轮不动。

### 27.2 改动摘要

| 文件 | 改动 |
|---|---|
| `frontend/lib/harness/secret_patterns.dart` | `tokenPrefix` 补 `sk-proj-` 专支；头注释与行注释补评审结论 |
| `docs/CODE-AUDIT-0.0.41.md` | 新增本节 §27 |

新旧正则并列：

- 旧：`r'\b(sk-[A-Za-z0-9]{8,}|ghp_[A-Za-z0-9]{8,}|gho_[A-Za-z0-9]{8,}|xox[baprs]-[A-Za-z0-9\-]{8,})\b'`
- 新：`r'\b(sk-proj-[A-Za-z0-9_-]{8,}|sk-[A-Za-z0-9]{8,}|ghp_[A-Za-z0-9]{8,}|gho_[A-Za-z0-9]{8,}|xox[baprs]-[A-Za-z0-9\-]{8,})\b'`

设计要点：专支在前（最具体者优先，脱敏时整条令牌一次脱净、不留残
段）；尾部字符集 `[A-Za-z0-9_-]{8,}`（真实 `sk-proj-` 密钥尾部为
base64url，含 `-` 与 `_`，约 48 位；阈值 `{8,}` 与既有各分支一致）；
通用 `sk-` 支一字不动；大小写敏感保持（大写 `SK-PROJ-` 不是真实密钥
形态，不予匹配，与既有行为一致）；不新增分支。`authScheme` /
`secretKeyValue` / `privateKeyHeader` / `privateKeyBlock` /
`redactSecrets` 的逻辑一字未动；`redactSecrets` 第 70 行
`replaceAll(SecretPatterns.tokenPrefix, '***')` 自动继承新分支，
`SecretScanner.scan`（`agent_manager.dart`）与
`SecretRedactor.redact`（`audit_log.dart`）均只引用真源，无需改动——
round30 建真源的目的，本轮第一次兑现。不动：`agent_manager.dart`、
`audit_log.dart`、`approval_gate.dart`、`agents_store.dart`、
`im/audit.py`、`memory_store.dart`、`skill_recorder.dart`、
`account_ops.dart`；不新增操作页面/路由；不碰 `TgaKernelPage` /
`TgaSuperAgentPage`。

### 27.3 验证

- 新 Dart VM 脚本 `~/workspace/tangram-agent-work/check_round31_skproj.dart`
  （本地，不进补丁）：**47 passed / 0 failed，rc=0，两次运行一致**。覆盖：§1 判定面（真实
  `agent_manager.dart` 的 `SecretScanner`：裸 `sk-proj-` 48 位 / 8 位
  尾命中 `token_prefix`、7 位尾不命中、尾部 `_` 与 `-` 混合命中、哨兵
  `sk-test-123` 不命中、`api_key=sk-test-123` 命中但模式名为
  `secret_key_value`、连字符普通词与大写 `SK-PROJ-` 不命中、传统
  `sk-` / `ghp_` / `gho_` / `xoxb-` 回归、`Bearer` / 键值 / PEM 头
  回归与判定顺序；`updateInstruction` / `registerAgent` /
  `updateModel` / `scheduleRoutine` 四条写入路径含裸 `sk-proj-` 均
  拒绝，版本号不变、未产生待审批、审计 detail 不含令牌原文）；§2 脱
  敏面（裸与句中 `sk-proj-` 脱为 `***` 无残段、含令牌 JSON detail
  结构保留、旧用例 6 条逐字复核、PEM 整块 / 孤立头 / `Bearer` /
  键值与 round30 一致、`redactSecrets` 与 `SecretRedactor.redact`
  同输出、空串原样返回）；§3 静态断言（真源接线、禁区文件未动、补丁
  清单 2 文件零测试文件、无新增页面/路由关键字）。
- 回归（全部在新树上跑，与基线零偏差）：pytest 269/8；`flutter
  analyze` 0 issues；conformance 本地版 53/0；全量 VM 回归 sweep
  31/31 rc=0；既有 Dart 测试直接 `dart` 运行：`agent_manager_round11`
  7/7、`approval_gate` 7/7、`pages_approval` 6/6、
  `skill_recorder_round11` 全过、`memory_layers_round10` 13/1（已知
  测试文件缺陷，改动前后输出除临时目录名外逐字一致，非回归）。
- 补丁：`~/workspace/tangram-agent-work/round31_sourceonly_90fa5f97.patch`
  （2 文件，零测试文件），以远程 main 90fa5f97 为 pre-image；验证方式：
  `git apply --check` 通过，应用后 2 文件与工作树逐字节一致、blob SHA
  一致（SHA 见本轮运行记录）；验证克隆由 `git clone` 新建，未用
  `cp -a`，无 ownership 问题，故未启用 round30 的纯 Python 只读验证器。

### 27.4 诚实边界

1. 未编译、未真机运行（同往轮）；`flutter test` 未跑（llamadart arm64
   原生库与 x64 宿主不匹配，历史环境问题）；`security_policy_test.dart`
   不能在 plain Dart VM 运行（`flutter_test` + dart:ui），其
   SecretRedactor 分组 6 条期望已逐字折进新脚本 §2.17。
2. 误伤面（放宽拒绝面的代价）：任何含 `sk-proj-` + 8 位以上 base64url
   尾的文本，今后在 4 个写入点都会被拒写、在审计落盘时被脱敏。仓库
   grep 证明误伤面极小（除文档提及与 Skill 已有规则外，全仓库无
   `sk-proj-` 字面出现）；教学 / 示例占位串若写成 `sk-proj-xxxxxxxx…`
   形，今后会被拒写——请用短哨兵（如无键名的 `sk-test-123`）或
   `<redacted>` 占位；注意 `api_key=sk-test-123` 这类键值形态仍会被
   `secretKeyValue` 拦住。
3. 阈值边界：`sk-proj-` 尾部不足 8 位仍漏网（与既有各分支阈值一致，
   有意保留）；大写 `SK-PROJ-` 仍漏网（真实密钥无大写形态，有意保留）。
4. Python 侧落差仍在：`im/audit.py`（第 137-160 行）仍为独立 2 模式，
   裸 `sk-proj-` 仍可原样进 Python 侧审计日志；Dart 侧修完后两端落差
   依旧存在，待用户拍板后另行对齐；不得宣称「全仓库已堵住」。
5. 未覆盖形态（有意排除）：`sk-ant-` / `sk-svcacct-` / `github_pat_` /
   `AKIA` / `glpat-` / `hf_` / `dapi` / JWT / URL 凭据 / 高熵串。
6. `memory_layers_round10_test.dart` 的 1 个失败是改动前已存在的测试
   文件缺陷（见 §26.4 第 2 条与本轮运行记录），非回归；审批卡过期惰
   性清理、round25/26 遗留原样延续。
7. 仍需用户拍板的决策（设计文档 §4，全 6 项）原样延续；本轮未做双源
   头统一、审批卡 diff、指令历史版本文件、改模型/排例程审批。

## 28. Round32：AgentManager 密钥命中升级审计 + 写入暂停（round29 §2.5 落地）

### 28.1 设计依据

- round29 设计文档 §2.5 原文：「同一调用方 1 分钟内累计 3 次密钥
  命中，记一条 `decision: denied` 的升级审计并暂停该调用方当轮的
  管理调用（防暴力探测；阈值可配，默认 3 次/分钟）」。
- 选型轮只读复现（`/tmp/repro_escalation_r32.dart`，5/5）：同一调用方
  `super` 连续 5 次用含合成密钥的指令调 `updateInstruction`，5 次
  拒绝逐字相同、各记一条普通 `denied` 审计，审计里无任何升级条目，
  5 次命中后干净调用仍可走审批——拒绝本身工作正常，缺的是「重复
  命中」这一维度的状态。单次误粘密钥与连续 5 次撞扫描器，在返回值与
  审计里完全不可区分。
- 具体化决策（round29 §2.5 未写明，本轮定出，不是 6 项待拍板事项）：
  窗口 60 秒、暂停 60 秒、暂停范围为 5 个写操作
  （register/unregister/updateInstruction/updateModel/scheduleRoutine），
  只读操作（listAgents/groupAgents/listPendingApprovals）不停。理由：
  ① 暂停时长取与窗口相同的 60 秒，与「每分钟至多 3 次有效尝试」的
  节流目标自洽；更长的暂停会把一次合法连撞变成长时间写操作停摆，
  且无用户可配的解除入口。② 探测只发生在写路径（4 个扫描点全在写
  方法里）；只读操作不返回指令正文（`toSummary` 不含 `instruction`），
  无法用于探测扫描器；暂停期内 Super agent 仍需
  `listPendingApprovals` 查看审批卡、仍需 `listAgents` 确认状态——
  全停会把它变成瞎子，与「暂停是防探测、不是惩罚」的定位不符。
  `unregisterAgent` 虽不扫描密钥，仍计入暂停范围（它是改状态的管理
  写操作）。③ 阈值以 `AgentManager` 上的静态常量形式代码级可配，
  不设操作页面上的设置项（内置核心功能不得加操作页面）。④ 计数键
  就是 callerId；子 agent 调用在 `_noRights` 处即被拒，不进入计数
  （不污染计数、不泄露暂停状态）。

### 28.2 改动

仅 `frontend/lib/harness/agent_manager.dart` 一个源码文件 + 本节文档：

- 阈值常量（`AgentManager` 类内，近 `categoryAgentInstruction`）：
  `secretHitThreshold = 3`、`secretHitWindow = 60s`、`secretPause = 60s`。
- 每调用方状态（实例字段，仅存内存，重启即清，不落盘）：
  `_secretHits`（每调用方的命中时间戳列表，滑动窗口内）与
  `_secretPausedUntil`（每调用方的写入暂停到期时刻）。
- 时钟注入：构造器新增可选参数 `clock`（默认 `DateTime.now`），
  生产接线（`embedded_backend.dart:687-703`）不传，行为与今天完全
  一致；新脚本用假时钟推进时间，断言暂停到期恢复。时钟注入是本仓库
  已有的解耦手法（audit/scheduler 均为注入），不是新模式。
- 核心 helper（`_audit` 之后新增）：
  `_recordSecretHit`——记一次命中，滑动窗口内计数；达到阈值时清计数
  （暂停到期后重新计数，避免一到期立刻再触发）、启动 60 秒暂停、记
  一条升级审计 `agent.secret_probing / denied`（detail 只含
  `caller` / `hits=3` / `window_s=60` / `pause_until`，绝不含密钥
  原文）；`_isSecretPaused`——当前是否处于暂停期内，过期的暂停条目
  在此处顺带清理；`_pauseRemainingSeconds`——剩余暂停秒数；
  `_secretPaused`——暂停期内的拒绝返回值（`ok:false` +
  `secret_paused:true` + `retry_after_s`，不单独记审计）。
- 接线点：4 处扫描命中分支（registerAgent / updateInstruction /
  updateModel / scheduleRoutine）在现有 `denied` 审计之后、返回拒绝
  之前各加 `await _recordSecretHit(callerId)`；5 个写方法入口在
  `_noRights` 检查之后、各加暂停检查（`_noRights` 优先，保证非管理
  调用方仍看到无管理权错误、不泄露暂停状态）。
- 触发当次仍返回原来的拒绝文案（逐字不变）：第 3 次命中时，升级只
  体现为额外的一条审计记录；调用方要到第 4 次写调用才看到暂停错误。
- 暂停期间的被拒写调用不单独记审计（避免调用方循环重试时日志刷屏；
  升级条目已记录暂停窗口与到期时刻，事后可凭它推断暂停期内的重试）。
- 不动：`secret_patterns.dart`（判定边界一字不动）、
  `approval_gate.dart`（暂停与审批令牌无关，暂停期间已发出的令牌
  不受影响，到期后仍可正常消耗）、`audit_log.dart`、
  `embedded_backend.dart`、`agents_store.dart`、`im/*`、
  `memory_store.dart`、`skill_recorder.dart`；不新增页面/路由；不删
  `TgaKernelPage` / `TgaSuperAgentPage`。

### 28.3 验证

- 新 Dart VM 脚本 `~/workspace/tangram-agent-work/check_round32_secret_escalation.dart`
  （本地，不进补丁）：**38 passed / 0 failed，rc=0，独立重跑两次结果一致**。
  覆盖：§1 计数与触发（第 1/2 次命中无升级、第 3 次触发升级且本次仍返
  回原拒绝文案、升级审计 `agent.secret_probing / denied` 且 detail 含
  `hits=3` 与 `pause_until`、不含令牌原文、升级恰 1 条、3 次命中跨
  register/updateInstruction/updateModel 混合计数、不同调用方互不干扰——
  用不同 `superAgentId` 的第二个 `AgentManager` 实例覆盖，因
  `hasManagementRights` 只认本 manager 的 super）；§2 暂停行为（5 个
  写操作干净调用均被暂停拦截、`secret_paused=true`、
  `0<retry_after_s<=60`、版本号不变、未产生新待审批、3 个只读操作正常、
  暂停期内被拒写调用不新增审计、非管理调用方仍看到无管理权错误）；
  §3 到期恢复（假时钟 +61 秒后干净调用恢复审批流程、计数清零后再撞
  1 次无升级、窗口滑动 t0/t0+59/t0+61 不触发、t0+62 触发）；§4 回归面
  （单次裸 `sk-proj-` 拒绝同 round31 §1.11、四路径拒绝同 §1.12-13、
  干净改指令完整流程与一次性批准不可复用、全部 33+ 条审计 detail 不含
  令牌原文、`_audit` 抛错不阻断注册）；§5 静态断言（5 个禁区文件与远程
  blob 一致、补丁清单 2 文件零测试文件、无新增页面/路由关键字、阈值
  常量 3/60s/60s、`agent.secret_probing` 只出现在一处）。
  注：脚本首跑 36/2，两处均为脚本侧计数口径问题、非实现问题——①
  `countDenied` 把升级审计（同样 `decision: denied`）也算进普通拒绝；
  ② §4.16 与 §4.17 共用同一 manager，§4.16 已攒 1 次命中，§4.17 的
  第 3 次调用在入口即被暂停拦截、返回暂停错误而非 `token_prefix` 拒绝。
  修正后（普通拒绝按 action 排除升级条目；§4.17 改用新 manager）38/0，
  两次一致。
- 既有测试随改动更新（本地，不进补丁）：`frontend/test/agent_manager_round11_test.dart`
  的密钥拒绝测试原先断言「`decision == denied` 的审计恰为 3 条且每条
  detail 含 `secret_pattern=`」——升级审计同样是 `denied` 但 detail
  不含 `secret_pattern=`，故按 action 排除升级条目后计数（普通拒绝仍
  为 3 条），并新增「升级审计恰 1 条、detail 含 `hits=3`」断言；该文件
  本就不在远程树内（19 个本地独有测试文件之一），改动只留本地、不推
  送。VM 回归 sweep 里的 r32 包装脚本
  `check_agent_manager_round11_r12_r32.dart` 同款更新（假时钟注入、
  密钥小节后拨过 61 秒暂停期、拒绝审计按 action 过滤），否则其后的干净
  改模型/排例程小节会被暂停拦截而连锁失败（首跑 sweep 因此 30/31，
  修正后 31/31）。
- 回归（全部在新树上跑，与基线零偏差）：pytest 269/8；`flutter
  analyze` 0 issues；conformance 本地版 53/0；全量 VM 回归 sweep
  31/31 rc=0；round21–27 脚本逐项与基线一致（92/91/43/27/43/92/43/27/
  26/91/92/43/43）；既有 Dart 测试直接 `dart` 运行：
  `agent_manager_round11` 7/7、`approval_gate` 7/7、`pages_approval`
  6/6、`skill_recorder_round11` 16/16（skill stub 跑法）、
  `memory_layers_round10` 13/1（已知测试文件缺陷，种子树重跑输出逐字
  一致，非回归）；`check_round31_skproj_r32.dart` 47/0（round31 行为
  intact）。
- 补丁：`~/workspace/tangram-agent-work/round32_sourceonly_2df3ab5e.patch`
  （2 文件，零测试文件），以远程 main 2df3ab5e 为 pre-image；验证方式：
  API 实取 pre-image 建 scratch 仓库验证（`git apply --check --index`
  通过，应用后 2 文件与工作树逐字节一致、blob SHA 一致；SHA 见本轮
  运行记录）。

### 28.4 诚实边界

1. 未编译、未真机运行（同往轮）；`flutter test` 未跑（llamadart arm64
   原生库与 x64 宿主不匹配，历史环境问题）；`security_policy_test.dart`
   不能在 plain Dart VM 运行（`flutter_test` + dart:ui），其
   SecretRedactor 分组 6 条期望已逐字折进 round30/31 脚本，本轮
   round31 脚本 47/0 重跑持平。
2. 误伤面（新增拒绝面的代价）：同一调用方 60 秒内累计 3 次密钥命中后，
   其后 60 秒内的全部 5 个写操作都会被拒（即使内容干净）。生产唯一
   调用方是 `super`（`embedded_backend.dart:797`），所以误伤面就是
   「Super agent 在 60 秒内因用户粘贴密钥等合法原因连撞 3 次扫描器后，
   接下来 60 秒不能做任何管理写操作」。代价有上限：暂停最长 60 秒、
   只拦写操作、不丢数据（被拒的调用可重试）、重启即清；读操作
   （列出/分组/待审批）全程可用，Super agent 仍能查看状态与待审批卡。
   触发当次的拒绝文案不变（第 3 次没被暂停不是 bug，暂停从下一次写
   调用开始）。
3. 阈值边界：60 秒内 2 次命中不触发；第 3 次命中若跨窗口边界
   （如第 1 次在 t=0、第 3 次在 t=61）不触发（滑动窗口，按
   `now.difference(t) > secretHitWindow` 剔除旧命中）；暂停到期后
   计数清零，之前攒的命中不带入下一周期。
4. 暂停期内的重试次数事后不可数（被拒写调用不单独记审计，有意取舍）。
5. 未覆盖形态（有意排除）：跨进程 / 跨设备汇总（计数与暂停只存内存，
   与一次性批准令牌同规则）；换 id 轮换探测（生产调用方恒为 `'super'`，
   换 id 需要改后端路由，不在本轮威胁模型内）；Python 侧无对应机制
   （`im/approval.py` 的出站/沙箱审批没有密钥命中计数，另议）。
6. `memory_layers_round10_test.dart` 的 1 个失败是改动前已存在的测试
   文件缺陷（见 §26.4 第 2 条与本轮运行记录），非回归；审批卡过期惰
   性清理、round25/26 遗留原样延续。

## 29. Round33：Python `im/approval.py` 待审批过期对齐（Dart round30 同款语义）

### 29.1 设计依据

- round32 设计文档 §1.4 只读复现（`/tmp/repro_approval_r32.py`，4/4）：
  待审批条目无 `expires_at` 字段；1 小时前的待审批仍在 `list_pending`
  里（未被惰性清理）；1 小时前的待审批仍可批准（`resolve_approval`
  返回 approved）；陈旧请求批准后，一次性令牌仍可消耗（出站/沙箱将
  放行）。影响路径真实存在：`im/gateway.py:411-497` 的 QQ/微信/飞书
  外发与 `im/serve.py:635-658` 的沙箱执行都经 `im/approval.py` 走审
  批——一条数小时前创建的待审批在修前仍可在深夜被批准并立即放行一次
  外发/执行。
- Dart 侧 round30 已修同款缺口（`approval_gate.dart`）：
  `approvalTtlMs = 600 * 1000`（第 46 行）；`requestApproval` 第 269
  行写 `expires_at`；`_expiresAtOf` 第 151-158 行（缺字段的旧条目按
  `created_at + approvalTtlMs` 推导）；`_pruneExpired` 第 163-166 行
  （照 `sandbox_takeover.dart`「每次读取先清过期」模式）；
  `resolveApproval` 第 318-320 行对过期条目返回 `status: 'expired'`
  且不发令牌。本轮是该语义的 Python 侧对齐，不是新决策（round32
  设计文档 §7.1 草案，6 项待拍板事项均不涉及）。
- 调用方核查（实施前 grep 实测，`im/gateway.py:532` 委托与
  `im/serve.py` 沙箱决议入口）：两处放行只认一次性批准令牌，不认
  `resolve_approval` 的返回值——出站经 `has_approval`
  （`gateway.py:426`）与 `consume_approval`（`gateway.py:494`），沙
  箱经 `consume_approval`（`serve.py:647`）。过期决议不产生令牌，故
  不会放行；无调用方把非 `approved` 当放行。

### 29.2 改动

仅 `im/approval.py` 一个源码文件 + 本节文档：

- 新增 `_expires_at_of(entry)`（静态方法）：有 `expires_at` 用它；
  旧格式条目按 `created_at + APPROVAL_TTL_S`（600 秒，已有常量第
  45 行）推导，与 Dart `_expiresAtOf` 同款。
- 新增 `_prune_expired()`（`_prune_expired_locked`，调用方须已持锁）：
  清掉已过期的待审批条目，清掉过才落盘；照 `sandbox_takeover.dart`
  「每次读取先清过期」的惰性清理模式。
- `request_approval`：新条目新增 `'expires_at': created +
  APPROVAL_TTL_S`（与一次性令牌 TTL 对齐，10 分钟）；写入前先惰性
  清理已过期条目；200 条上限逻辑不变。
- `list_pending`：读取时先清过期条目，清掉的落盘。
- `resolve_approval`：过期条目从待审批移除、**不发令牌**，返回副本
  置 `status='expired'`、`resolved_at=now`、`resolved_by='system'`；
  与 Dart 侧同款，过期分支内顺带清掉其他已过期条目再落盘。未过期条
  目行为不变（批准发一枚一次性令牌、拒绝不发）。
- 旧格式兼容：落盘文件里已有的无 `expires_at` 条目按
  `created_at + 600` 推导，不丢数据；TTL 内（600 秒内）的旧条目照常
  保留、可批准。
- 不动：`im/audit.py` 的任何模式（本切片只改 `approval.py` 自身的
  过期语义；`request_approval` 内调 `SecretRedactor.redact` 的位置与
  行为不变；`im/audit.py` 裸令牌脱敏落差仍待拍板，见 §29.4）；
  `APPROVAL_TTL_S` 取值、200 条上限、落盘 0600 权限、一次性令牌语义
  （`has_approval` / `consume_approval`）均不变；不新增页面/路由；
  不删 `TgaKernelPage` / `TgaSuperAgentPage`。

### 29.3 验证

- 新本地测试文件 `tests/test_im_approval_expiry_r33.py`（本地，不进
  补丁；仿 `tests/test_im_approval.py` 的 `policy(tmp_path)` 夹具）：
  **8 passed，rc=0，独立重跑两次结果一致**。断言：新条目带
  `expires_at`（≈ `created_at + 600`）；旧条目回拨 `created_at` 1
  小时后 `list_pending` 清掉且落盘文件同步为空；`resolve` 过期条目
  回 `'expired'`（`resolved_by='system'`）且不发令牌
  （`consume_approval` 与 `has_approval` 均为 False）；旧格式条目
  （无 `expires_at`）按 `created_at + 600` 推导过期（1 小时前清掉、
  100 秒前保留），`resolve` 旧格式过期条目同样回 `'expired'` 且不发
  令牌；200 条上限与落盘文件 0600 权限不变；新条目在 TTL 内仍可正常
  批准并消耗令牌；`request_approval` 写入前先清过期（陈旧条目不因新
  写入而复活）。
- 既有 `tests/test_im_approval.py` 全过：**23 passed**（含出站与沙箱
  两组用例；与改动后新测试合跑 31 passed）。
- pytest 全套（-impl 副本）：**279 passed / 6 skipped**。与基线期望
  269/8 的差额全部可解释：+8 为本轮新测试文件；+2 是
  `test_video_edit.py` 的 2 个用例——本机有 ffmpeg/ffprobe 可用故实
  跑且通过，round32 基线环境无 ffmpeg 时它们计为 skipped（6 =
  8 − 2；其余 6 条 skip 仍为 build123d/OCCT ×2、pypdf、pytesseract、
  torch ×2，均与本轮无关）。
- `flutter analyze` 全量 0 issues（Python 改动，Dart 侧无改动，回归
  持平）。
- conformance 本地版 53/0。
- 全量 VM 回归 sweep（`run_vm_regression_r33.sh` 的 r33-impl 改编版，
  31 脚本，指向 -impl 副本）：全部 rc=0；另 `check_round31_skproj_r33.dart`
  47/0（round31 行为 intact）。
- 补丁文件清单恰为 2 个源码/文档文件、零测试文件（新测试文件与任何
  测试改动都不进补丁）。

### 29.4 诚实边界

1. 未编译、未真机运行（同往轮）；`flutter test` 未跑（llamadart arm64
   原生库与 x64 宿主不匹配，历史环境问题）。
2. `im/audit.py` 落差仍待拍板：Python 侧审计日志的裸令牌脱敏仍只有
   2 个模式（`im/audit.py:137-160`），本轮一字未动；过期决议本身不记
   审计条目（与 Dart 侧 `resolveApproval` 的过期分支同款——只改状态、
   不另记审计），事后可凭待审批落盘文件的消失与 `resolved_at` 推断，
   但无独立的审计记录。
3. 200 条上限与 0600 权限不变：上限仍是「只留最新 200 条」，惰性清理
   发生在上限截断之前；权限仍由 `_write_json` 的 0600 保证。
4. 过期决议不发令牌：过期条目即使 `allow=True` 也只回 `'expired'`、
   不产生一次性批准；调用方若误把返回值当放行依据仍须按 `status`
   区分——本轮已核查两处真实调用方（gateway 出站、serve 沙箱）只认
   令牌，不认返回值。
5. 惰性清理只在读/写时触发：进程启动时 `_load_locked` 不主动清理；
   长期不访问的过期条目会一直留在落盘文件里，直到下一次
   `list_pending` / `request_approval` / `resolve_approval` 才清掉。
   这与 Dart 侧同款（Dart `_pruneExpired` 同样只在读取路径调用）。
6. 审批卡过期惰性清理、memory_layers_round10_test 13/1 已知缺陷、
   round25/26 遗留原样延续；仍需用户拍板的 6 项决策原样延续。

## 30. Round34：本地引擎预热竞态——后台预热与请求各建一个实例（修复）

### 30.1 设计依据与审计结论

- 基线：远程 main HEAD `75bfb82bb1af0456d80bc051a77c82b8e64f6b2e`
  （cosmo，2026-12-06 04:07:51 CST，「精简侧栏与命令面板UI重构」）；
  父提交 `4bf1f3a1d400`（「鹿灵桌宠、液态玻璃与推理提速」）；上轮终点
  `3fac55c6c026`（round33）。本轮先审计 cosmo 两轮新提交，再动手。
- 审计范围（只读，先审计后动手）：3 个全新源码文件
  （`tga_deer_pet.dart`、`pet_store.dart`、`command_palette.dart`）、
  `local_llm.py` 与 `agent_service.py` 的全部 diff、
  `proot_sandbox.dart` 的改动部分；另核查 round23 marker 修复、
  4 个新测试文件与实现的一致性、存储键冲突与 no-operation-page 规则。
- 审计结论（逐项）：
  1. **round23 marker 尾换行修复仍在**：三处调用点
     （`proot_sandbox.dart:956`、`embedded_backend.dart:6281`、
     `sandbox_provider.dart:1255`）仍委托
     `SandboxProvider.parseCwdTracking`，round24 的
     `ssh_sandbox.dart:221` 同款委托也在；cosmo 本轮只在
     `proot_sandbox.dart` 追加了包源/线程数/环境预热逻辑，未动 marker
     解析。不是切片。
  2. **4 个新测试文件与实现一致**：`command_palette_test.dart`
     （侧栏精简 + 面板搜索/回车/快捷操作优先）、`deer_pet_test.dart`
     （落盘恢复、poke 唤醒轮换、点击气泡/双击睡觉、拖动落盘）、
     `sandbox_mirror_test.dart`（`packageMirrors` / `sandboxThreads`
     纯函数）、`test_local_llm_tuning.py`（旧后端过滤新参数、新后端收
     加速参数、采样参数与 stop 到达后端、坏环境值保留原值、已吐字中断
     不重跑、未吐字才回退、并发生成串行化、超窗可读错、warmup 成功与
     失败两路）——逐条对照实现无断言与实现不符。
  3. **桌宠持久化接线完整**：`PetStore` 在 `main.dart:72/100/235`
     创建、异步 `load()`、注入 provider；`app.dart` 以
     `Positioned.fill` 挂全局浮层；设置页已有「鹿灵桌宠」开关段
     （`tga_settings_page.dart:382-410`）；存储键 `tga.pet.*` 全仓
     唯一，无冲突。不是切片。
  4. **no-operation-page 规则合规**：`workspace_sections.dart`
     的 `kBuiltinCoreNavKeys`（sandbox / kernel / plugins /
     superAgent）同时被侧栏与命令面板剔除（新测试亦断言）；命令面板
     只列已有真实页面，不新增入口；桌宠是全局浮层而非页面，设置页
     开关是既有页面的一个分段。不是切片。
  5. **真实缺口（本轮切片）**：cosmo 新增的后台预热
     （`agent_service.py` 的 `_start_warmup`）与请求路径
     （`_model_stream`）之间存在创建竞态，见 §30.2。
  6. **已记录、未做（留给后续轮次）**：命令面板无方向键导航——只有
     Esc 与「回车打开第一条」，无选中态、无 Up/Down 绑定；搜索框获
     焦时方向键被 `TextField` 自身快捷键吃掉，祖先
     `CallbackShortcuts` 收不到。属体验缺口而非缺陷，本轮只选一个
     切片，故只记录、不实现。
  7. **已核查、无问题**：`_envPrepared` 只在安装完成（成功或失败）
     的 `finally` 里复位；`install()` 已装时直接返回、无单独的切
     profile 路径，换发行版必经重装，不存在「切 profile 后跳过环境
     检查」；`local_llm.py` 的 `_accepted_kwargs` 按签名过滤，`stop`
     不会误塞进 `Llama.__init__`；`warmup()` 的 1 token 生成走
     `generate` 的 `_gen_lock`，与请求生成互斥。
- 切片选型：只选第 5 项——真实缺陷（cosmo 新代码引入）、可验证
  （假后端放大竞态窗口，修复前必现 2 实例、修复后必现 1 实例）、
  不依赖任何待拍板事项（不碰 Pages #1、阶段二、SubAgentRecord
  对齐、`im/audit.py`）、不新增操作页面、进补丁 2 个文件。

### 30.2 改动

- `backend/app/runtime/agent_service.py`（+26 行，-6 行）：
  - `__init__`：`self._llm` 旁新增 `self._llm_lock =
    threading.Lock()`（`threading` 本已 import），置于
    `_start_warmup()` 调用之前。
  - 新增 `_local_llm()`：双重检查加锁创建——快路径直接返回已有实例；
    否则持锁复查、创建并 `load()` 后赋值返回。只锁创建过程，不持锁
    做生成（生成由 `LocalLLMInference._gen_lock` 串行化，请求不会在
    创建锁上排队）；`load()` 失败时不留半截实例，异常原样抛给调用方。
  - `_start_warmup._run` 与 `_model_stream` 的两处「先判 `None` 再创建」
    改为调 `_local_llm()`；预热失败仍只记
    `{"ok": False, "error": ...}` 不阻断启动、请求失败仍如实报错，
    行为与此前一致。`_probe_backend` 的一次性探针不赋值 `self._llm`，
    不动。
- `docs/CODE-AUDIT-0.0.41.md`：本节。
- 新本地测试文件（只在本地，不进补丁）：
  `tests/test_warmup_race_r34.py`（3 个测试，见 §30.3）。

### 30.3 验证（全部在 -impl 副本里实测）

- 新测试复现（修复前）：`test_warmup_and_request_share_one_llm`
  **失败**——`len(instances) == 2`（预热线程与请求线程各建一个实例），
  其余 2 个通过；**1 failed / 2 passed**。竞态按设计复现，非推测。
- 新测试修复后：**3 passed**，独立重跑三次一致（3/3、3/3、3/3）。
  覆盖：预热加载中到达的请求共享同一实例且预热结果正确回写；无预热
  时两次请求共享同一实例；预热加载失败只记结果、不阻断启动，失败后
  `self._llm` 仍为 `None`，请求重试时如实抛错。
- 相关既有测试：`tests/test_local_llm_tuning.py` +
  `tests/test_memory_layers_agent_service_round11.py` 合跑 **29 passed**。
- pytest 全套（与 round33 同款方法：`PYTHONNOUSERSITE=0 python3 -m
  pytest`）：**284 passed / 6 skipped**（两次独立全跑一致：284/6、284/6）。
  与 round33 的 279/6 相比 +5 通过、skip 不变，构成逐项可解释：
  +10 为 cosmo 本轮新增 `tests/test_local_llm_tuning.py` 的 10 个用例，
  +3 为本轮新测试文件，−8 为 round33 的本地测试文件
  `tests/test_im_approval_expiry_r33.py`——它从未进补丁、只留在
  round33 的 -impl 副本里，本轮主树未拷回（主树只拷回了 2 个 Dart
  本地测试文件）。6 条 skip 构成与 round33 完全相同：
  build123d/OCCT ×2、pypdf、pytesseract、torch ×2。另注：若改用
  work venv 跑同一套件，结果为 282 passed / 8 skipped（两次一致）——
  差额纯系 venv 缺 docx/openpyxl/PIL（3 个用例改 skip）而装有
  pytesseract（1 个用例改 pass），与本轮改动无关；正文数字以
  round33 同款系统 python 为准。
- 既有 Dart 测试直接 `dart` 运行（-impl 树）：
  `agent_manager_round11` 7/7、`approval_gate` 7/7、`pages_approval`
  6/6、`skill_recorder_round11` 16/16（flutter_test stub 跑法；直接
  跑会因 `dart:ui` 不可用而 rc=254，历史环境问题）、
  `memory_layers_round10` 13/1（已知测试文件缺陷；与种子树输出除
  临时目录名外逐字一致，非回归）。
- `flutter analyze` 全量：**0 issues**。
- conformance 本地版（`CONF_ROOT` 指 -impl 树）：**53 passed / 0 failed**。
- 全量 VM 回归 sweep：**31/31 rc=0，OVERALL fail=0**
  （`~/workspace/tangram-agent-work/r34_impl/run_sweep_impl.sh`，
  `run_vm_regression_r33.sh` 的 r34-impl 改编版，31 个 `*_r34.dart`
  脚本经 sed 改指 -impl 树）。
- 补丁文件清单恰为 2 个源码/文档文件、零测试文件（新测试文件与任何
  测试改动都不进补丁）。

### 30.4 诚实边界

1. 未编译、未真机运行（同往轮）；`flutter test` 未跑（llamadart arm64
   原生库与 x64 宿主不匹配，历史环境问题）。
2. 预热与请求共享实例后，预热的 1 token 生成与首个请求生成仍由
   `LocalLLMInference._gen_lock` 串行化：首个请求到达时若预热生成尚
   未结束，需等它跑完 1 个 token（毫秒级），不会并发进同一份 KV。
3. `load()` 失败时请求每次都会重试创建（与修复前一致）；连续失败不
   做退避——本地权重损坏时请求本就应如实报错而非静默降级。
4. 命令面板方向键导航缺口（§30.1 第 6 项）未做，留给后续轮次。
5. `im/audit.py` 落差、审批卡过期惰性清理、memory_layers_round10_test
   13/1 已知缺陷、round25/26 遗留原样延续；仍需用户拍板的 6 项决策
   原样延续。


## 31. Round35：恢复无模型 AgentLoop 意图路由与 10 个内置工具（F-01 修复）

### 31.1 设计依据与审计结论

- 基线（HEAD `0e109cd9`，2026-12-06 18:55）：cosmo 的 `20e2911c`
  把无模型意图路由（`_routeIntent`）与约 40 个内置工具注册整段删掉，
  `_agentLoop` 只剩附件解析、`/help`、`/remember`、`/recall`、算式，
  其余一律回"当前没有配置语言模型"；`_registerTools` 只剩 `shell`
  一个（`AgentTool(` 全仓计数 46→7）。各工具的控制域 dispatch 仍在，
  丢的只是调用通路。
- 本轮只恢复 `_agentLoop` 路由用到的 10 个工具，不恢复其余约 30 个
  （最小恢复；其余是否恢复由后轮定）。

### 31.2 改动

只改 `frontend/lib/harness/embedded_backend.dart`（+426/-40 行，
8429→8815 行）与本文档一节：

1. `_agentLoop` 恢复种子树三段式：① 纯表达式走 `evaluate` 工具；
   ② `_routeIntent` 路由进 `tools.run`；③ 记忆检索式兜底（落盘
   `turns` + `_retrieve` 词项打分）。三段各发 1 处 `trajectory`
   事件。未知斜杠命令明确列出可用命令（新树已有 UX，保留）。
   "当前没有配置语言模型"拒答文案已删。
2. `_routeIntent` 精简版（种子树原文）：斜杠命令 `/help`、`/status`、
   `/selftest`、`/time`、`/models`、`/memory`、`/recall`、`/remember`、
   `/sandbox`；关键词路由（`你能做什么`、`几点`、`有哪些模型`、
   `运行测试`、`记住…`，各带长度守卫防误触发）；附件 `[附件]`；
   MCP 工具按名调用（`key=value` 传参；`tools.run` 对未注册名返回
   `ToolResult.error` 而不抛，见 `core.dart`，不崩溃）。
3. `_registerTools` 在 `shell` 之前恢复 10 个工具：
   `evaluate`、`capabilities`、`current_time`、`list_models`、
   `recall`、`remember`、`self_test`、`web_search`、`sandbox_eval`、
   `attachment_summary`。执行体均为种子树原文，仅 `remember` /
   `recall` 改走控制域 `_memoryControl`（`save` / `search`，事实库）——
   新树 `/remember` 入口已改走事实库，若仍按种子版直接写 `turns`
   原始记录，`/remember` 后 `/recall` 会查不到。其余 8 个复用既有
   方法：`SafeExpression`、`_selfTestAsync`、`webSearch.search`、
   cube `eval_expression`、`_summarizeAttachments`、
   `store.scanFiles`、`_humanSize`（随本轮恢复，种子树原文）。
4. 恢复 `_retrieve`、`_preview`（种子树原文，供步骤 3 与兜底用）。
5. 未新增任何操作页面 / 路由；未动 `im/audit.py`、Pages #1、
   `SubAgentRecord`、`TgaKernelPage` / `TgaSuperAgentPage`。

### 31.3 两处基线回归的定性（与 S1 同一提交的前提条件）

1. **`tga_glass.dart` 死文件——定性：保留文件，不删。** 依据：
   `0e109cd9` 把 `composer_v2.dart:428` 的 `TgaGlass.glassFilter(18)`
   调用连同 `BackdropFilter` 一并换成 Muse 式纯色胶囊（diff 注释
   "不再叠玻璃模糊"），背景层亦改为纯色，是有意设计改动而非误删；
   但文件按本文档 §19.4 约定"删须 cosmo 本人定"，且远程
   `frontend/test/liquid_glass_test.dart` 仍真实使用 `TgaGlass`
   （纯数值回归：`glassFilter` / `specularGradient` / 常量区间），
   远程 `frontend/tool/card_perf_guard.dart` 仍读它做性能守卫——
   删文件会同时弄坏两个远程文件，而测试文件按规则绝不上传。
   处理：源码不动；本地检查脚本断言更新为"文件在、lib 内 0 引用、
   composer 已有意去掉调用"（`check_sandbox_audit_backends_round18`
   §6 两条、`check_voice_provider_kokoro_round16` 两条）。
2. **askCheck / onAskApproval 重排版——定性：放宽断言，不动源码排版。**
   依据：种子单行分别为 90 与 136 字符，超 dart format 80 列上限，
   用本机 `dart format`（SDK 3.14.0）实测会把两行都重新拆开，
   恢复单行无意义。处理：放宽 4 处本地断言为跨行匹配（本地
   conformance 1 处 + `check_sandbox_audit_phase2_round15` 2 处 +
   `check_sandbox_audit_backends_round18` §7 1 处）；源码接线一字未动。

### 31.4 验证（全部在 -impl 副本里实测）

- 新增本地 VM 测试 `check_no_model_agentloop_round35.dart`
  （`~/workspace/tangram-agent-work/`，只在本地、不进补丁）：
  **84 passed / 0 failed**；同一脚本在修复前基线树上 **29/55、rc=1**
  （先复现失败再通过）。路由表 18 个输入 + 参数透传 + 长度守卫 +
  MCP 按名调用均断言；源码字面量限定在 `_routeIntent` 函数体内核对。
- `PYTHONNOUSERSITE=0 python3 -m pytest`：**282 passed / 6 skipped**。
- `flutter analyze` 全量：**0 issues**；改动文件 `dart format`
  检查 0 改动（格式化器只动过本轮新增的 4 处，已合入）。
- conformance 本地版（`CONF_ROOT` 指 -impl 树）：**53 passed / 0 failed**；
  远程版（树内文件）：**30 passed / 0 failed**。
- 全量 VM 回归 sweep：**31/31 rc=0**（`r35_impl/run_sweep_impl.sh`）。
- round31 检查脚本：**47 passed / 0 failed**；round32：
  **37 passed / 1 failed**，唯一失败 §5.21 是 round32 时代的守卫
  （断言 `embedded_backend.dart` 与远程 blob 一致、未动），本轮有意
  改动该文件所致，其余 4 个禁区文件仍与远程一致。
- round21–27 的 13 个脚本：**92/91/43/27/43/92/43/27/26/91/92/43/43**，
  全 rc=0，与基线逐项一致。
- 既有 Dart 测试直接 `dart` 运行（-impl 树）：
  `agent_manager_round11` 7/7、`approval_gate` 7/7、`pages_approval`
  6/6、`skill_recorder_round11` 16/16（skill stub 跑法）、
  `memory_layers_round10` 13/1（已知测试文件缺陷；失败为同一处
  `PathNotFoundException`，非回归）。
- 补丁文件清单恰为 2 个源码/文档文件、零测试文件（新测试文件与任何
  测试改动都不进补丁）。

### 31.5 诚实边界

1. 未编译、未真机运行（同往轮）；`flutter test` 未跑（llamadart arm64
   原生库与 x64 宿主不匹配，历史环境问题；本轮在 -impl 树抽查
   `forma3d_test.dart`，仍为同一 `libmtmd.so is built for arm64`
   失败）。
2. `_agentLoop` 的端到端执行未在本机直接跑到（`embedded_backend.dart`
   import Flutter，纯 Dart VM 无法加载本体）：行为由路由表镜像断言 +
   `flutter analyze` 0 issues + 代码对照覆盖；无模型输入 `/status` 等
   的真实执行断言以源码结构 + 路由镜像为准，不谎称跑过 UI。
3. `web_search` 工具未做联网实测（本机 VM 脚本不发网）；执行体为
   种子树原文 + 既有 `WebSearchService`，与控制域 `_webSearchControl`
   同一调用。
4. 其余约 30 个被删工具（`page_*`、`routine_*`、`computer_*` 等）未恢复，
   留给后轮决定；命令面板方向键导航缺口、`im/audit.py` 落差、
   memory_layers 13/1 已知缺陷、round25/26 遗留原样延续。

## 32. Round36：恢复 A 档 24 个被删工具（F-01 补完）+ Forma3D 路径守卫（F-05 修复）+ memory_layers 空文档契约

### 32.1 设计依据与审计结论

- 基线（HEAD `d42ef5c2`，2026-12-06 23:13）：round35 恢复了无模型
  AgentLoop 路由与 10 个核心工具，但 20e2911c 删掉的 40 个工具注册中
  仍有 29 个缺失，路由过去大半是死路（`/routines`、`/pages`、
  `/computer`、`/integrations`、`/calls` 等域的模型工具全无）。
  切片报告（`run_2026-12-07_0500_slice_r36.md` §1.1）逐项核对：
  29 个工具的执行体除 1 个辅助函数外全部在位（9 个服务文件与种子树
  逐字节相同），但其中 5 个被 5 处远程测试断言锁定，不能无条件恢复。
- 本轮恢复 A 档 24 个（逐字取自种子树 `tangram-agent-75bfb82b` 的
  `_registerTools`，种子行号见 §32.2 表），并逐字恢复唯一缺失的
  执行体 `_resolveComputerBot`（种子 3702–3758，57 行）。B 档 5 个
  不恢复，原因与请 cosmo 改断言的请求见 §32.4。

### 32.2 改动

只改 3 个文件：`frontend/lib/harness/embedded_backend.dart`
（8815→9702 行，+887 净行）与
`frontend/lib/harness/memory_store.dart`（536→542 行，+6 净行）
及本文档一节：

1. `_resolveComputerBot`（种子 3702–3758，57 行 + 空行 1 行，
   逐字复制）：浏览器工具未显式指定 bot 时，调
   `computer.handle('list')` 取首台电脑 → `handle('bots')` →
   无 bot 则 `handle('add_bot', name: '助手')` 真实创建。它调用的
   3 个动作在新树全在；新树位置 `:4127`（原有文档注释之上，
   round35 删函数时留下了注释）。
2. `_registerTools` 在 `sandbox_eval` 之后、`shell` 之前按种子顺序
   插回 A 档 24 个工具（820 行，逐字取自种子树，新树 `:4441`–
   `:5260`），Tier 分布 read 11 / write 12 / exec 1：

   | 工具 | 种子行 | Tier | 执行体（既有服务，未新写逻辑） |
   |---|---|---|---|
   | page_list | 3798–3828 | read | pages.list |
   | page_publish | 3829–3872 | write | pages.create/save |
   | routine_create | 3916–3967 | write | _routine create |
   | routine_run | 3968–3993 | write | _routine run |
   | routine_history | 3994–4033 | read | _routine history |
   | computer_files | 4070–4104 | read | computer.handle files |
   | computer_write | 4105–4134 | write | computer.handle write |
   | browser_open | 4135–4177 | read | _resolveComputerBot + navigate |
   | browser_snapshot | 4178–4209 | read | _resolveComputerBot + snapshot |
   | browser_act | 4210–4252 | write | _resolveComputerBot + act |
   | computer_checkpoint | 4253–4282 | write | computer.handle checkpoint |
   | computer_restore | 4283–4308 | write | computer.handle restore |
   | integration_tools | 4338–4373 | read | integrations.handle tools |
   | integration_call | 4374–4407 | write | integrations.handle call |
   | integration_test | 4408–4432 | write | integrations.handle test |
   | integration_add | 4433–4473 | write | integrations.handle add |
   | search_all | 4531–4574 | read | search.handle query |
   | artifact_list | 4575–4609 | read | artifacts.handle list |
   | artifact_read | 4610–4631 | read | artifacts.handle read |
   | memory_search | 4664–4696 | read | _memoryControl search |
   | memory_summary | 4697–4720 | read | _memoryControl summary |
   | memory_forget | 4721–4742 | write | _memoryControl forget |
   | model3d_generate | 4813–4870 | write | _model3dPrimitive/_model3dExport |
   | run_sandbox_tests | 5006–5019 | exec | SandboxedShell.exec('run_test') |

   恢复后 `_registerTools` 内共 35 个工具（10 已恢复 + 24 本轮 +
   `shell`）；`capability_negotiation`（`:1760`）返回
   `'tools': tools.names`，即全部 35 名。
3. write/exec tier 的 13 个工具（A 档 write 12 + exec 1）走既有
   `ApprovalGate` 默认 Ask，不新增审批语义（与 round35 恢复的
   `remember` write tier 同款处理）。`integration_add` 的参数含
   `token`——那是模型在运行时由用户提供的集成凭据，执行体原样
   透传给既有 `IntegrationRegistry.handle('add', …)`，走其既有
   存储路径；本轮不改存储逻辑、不存入任何密钥（见 §32.5）。
4. Forma3D transform 路径守卫（F-05 修复，`:2397`–`:2410`，净 +9
   行）：旧守卫 `src.path.startsWith(root.absolute.path)` 未加分隔
   符，`/tmp/f3d-evil/victim.obj` 可前缀命中 `/tmp/f3d`，基线已实测
   绕过并在越界目录写出产物；且 `File.absolute` 不归一化 `..`。
   改为"规范化 + 分隔符"两步：exists → `resolveSymbolicLinksSync()`
   规范化（折叠 `..`、解符号链接）→ `canonical == rootPath ||
   canonical.startsWith('$rootPath${Platform.pathSeparator}')`。
   仓库内同款先例见本文件 `_realShellExec` 的 `resolve()`（
   `joined.startsWith('$root/') || joined == root`）。`forma3d.mjs`
   不动（其 `:651` 自查是空洞的恒真式，`outDir` 即 `src.parent`，
   改它修不了根因）。
5. memory_layers 空文档契约（`memory_store.dart` `_load()`，
   `:217`–`:228`，+6/-1 行）：文件不存在时走既有 `_save()` 链写
   一份空文档，复用 `_saveNow` 的原子写 + 0600 权限逻辑。被拒的
   保存仍不落任何秘密内容，但"用过 store 就有文件"的文件契约
   成立，外部直接读 `memory_layers.json` 不再抛
   `PathNotFoundException`。不改测试文件（测试是本地-only，改了
   也进不了补丁；且修测试是掩盖，修源码才是修缺陷）。
6. 未新增任何操作页面 / 路由；未动 `im/audit.py`、Pages #1、
   `SubAgentRecord`、`TgaKernelPage` / `TgaSuperAgentPage`；
   S2/S3（工作区默认、命令面板方向键）未动，见 §32.6。

### 32.3 验证结果（全部在 -impl 副本里实测）

- 新 Dart VM 断言脚本
  `~/workspace/tangram-agent-work/check_restore_tools_round36.dart`
  （不进补丁）：修复前（基线树）**39 passed / 67 failed，rc=1**；
  修复后（-impl 树）**106 passed / 0 failed，rc=0**。断言含：24
  个工具名逐一注册、35 个工具总数、Tier 分布 read 19 / write 13 /
  exec 3；每个执行体符号在位（控制域动作逐项核对）；24 个工具块
  与 `_resolveComputerBot` 与种子逐字一致；caps 含 24 新名且不含
  B 档 5 名；5 处远程锁定断言原文仍在；Forma3D 守卫真实文件系统
  用例 7 个（根内合法放行、`/tmp/f3d-evil` 越界拒绝、两处 `..`
  绕过拒绝、不存在文件拒绝、根内符号链接出逃拒绝、根内符号链接
  指向根内文件放行）；memory_layers 真实测试子进程实跑 14/0。
- pytest 全套：**282 passed / 6 skipped**（288 collected），rc=0。
- `flutter analyze` 全量：**No issues found!（0 issues）**。
- conformance 本地版 **53/0**、远程版 **30/0**，rc=0。
- VM 全量 sweep **31/31 rc=0**（OVERALL fail=0）。
- round31 检查脚本 **47/0**；round32 检查脚本更新 §5.21 后
  **38/0**（更新前 37/1，唯一失败即 §5.21；见 §32.7）。
- 既有 Dart 测试：agent_manager **7/7**、approval_gate **7/7**、
  pages_approval **6/6**、skill_recorder **16/16**（16 个 `test(` 用
  例，skill stub 跑法；VM 镜像脚本 `check_skill_recorder_round11`
  另为 285 断言，两数口径不同）、
  memory_layers_round10 **14/0**（基线 13/1 rc=255，本轮修复
  生效）；round35 检查脚本 **84/0**。
- forma3d.mjs 与基线树逐字节相同（sha256
  `ab2a64169aa870874c71bd9ee21bc7e48429ec77300ed18ce044afec1d7e15ac`）；
  node 直跑正常路径仍能产出：generate 立方体 8 顶点 / 12 三角面、
  水密、四视角自检通过；transform scale=2 后体积 32.768 =
  4.096 × 2³，产出 obj/stl/json + 4 张预览图。
- 补丁：`~/workspace/tangram-agent-work/round36_sourceonly_d42ef5c2.patch`
  （3 个源码/文档文件，零测试文件），以 `d42ef5c2` 为 pre-image
  生成；验证方法见 §32.7。

### 32.4 B 档 5 个工具未恢复——原因与请 cosmo 改断言的请求

`capability_negotiation` 返回全部已注册工具名。以下 5 处远程测试
（cosmo 的，种子树里没有这些断言）断言对应名字**不在**
`caps['tools']` 里（5 名在 `embedded_backend.dart` 中零命中）；其中 3 处测试标题含"模型只保留 shell 工具"
（routine、computer、call），另 2 处标题分别为"能力声明包含
integration 与工具"（integration）、"能力声明包含 memory 与记忆
工具"（memory）。恢复 B 档会让这 5 个远程测试变红，违反"测试全部
通过后才推"，故本轮不恢复。改法极小，各 1 行——把 `isNot(contains('…'))` 改为
`contains('…')`；测试文件按规则绝不能由我方推送，请 cosmo 改：

| 工具 | 远程测试文件:行 | 改法（1 行） |
|---|---|---|
| `routine_list` | `frontend/test/routine_backend_test.dart:73` | `expect(tools, isNot(contains('routine_list')))` → `expect(tools, contains('routine_list'))` |
| `computer_list` | `frontend/test/team_computer_test.dart:472` | `expect(tools, isNot(contains('computer_list')))` → `expect(tools, contains('computer_list'))` |
| `integration_list` | `frontend/test/integration_registry_test.dart:439` | `expect(tools, isNot(contains('integration_list')))` → `expect(tools, contains('integration_list'))` |
| `call_history` | `frontend/test/call_store_test.dart:208` | `expect(tools, isNot(contains('call_history')))` → `expect(tools, contains('call_history'))` |
| `memory_save` | `frontend/test/memory_integration_test.dart:62` | `expect(tools, isNot(contains('memory_save')))` → `expect(tools, contains('memory_save'))` |

B 档缺失的功能代价有限：5 个域的其余工具仍可恢复，且各域的控制域
dispatch（`dispatch('routine'/'computer'/'integration'/'call'/
'memory', …)`）本就可用；缺的主要是模型侧的"列出"入口（可发现性
缺口，不是能力缺口）。其中 `memory_save` 与 round35 已恢复的
`remember` 功能重叠（都走 `_memoryControl` save），缺它影响最小。
cosmo 改掉 5 处断言后，下一轮即可恢复 B 档 5 个（逐字取自种子树
对应行：routine_list 3873–3915、computer_list 4034–4069、
integration_list 4309–4337、call_history 4474–4530、
memory_save 4632–4663）。

### 32.5 integration_add token 说明

`integration_add` 的 `token` 参数是模型在运行时由用户提供的集成
凭据（例如用户让模型接入一个需鉴权的 MCP / OpenAPI 服务时随指令
给出的 token），执行体只是把它随 `name` / `kind` / `url` 一并传给
既有 `IntegrationRegistry.handle('add', …)`，由注册表既有存储路径
落盘（描述文字亦写明"凭据进安全存储"）。本轮没有改动任何存储逻辑，
没有存入、没有复用任何密钥；聊天里发过的密钥不许存、不许用——本轮
未用、未存任何密钥。

### 32.6 诚实边界

1. 未编译、未真机运行（同往轮）；`flutter test` 未跑（llamadart
   arm64 原生库与 x64 宿主不匹配，历史环境问题；本轮抽查
   `forma3d_test.dart` 仍为 rc=254 `dart:ui` 不可用，
   `deer_pet_test.dart` 经 `flutter test` 仍为 rc=1 同一
   llamadart 报错）。cosmo 新增的 8 个 Dart 测试本机跑不起来，
   其执行未被验证（仅代码对照 + analyze 0 issues）。
2. 工具的端到端执行未在本机直接跑到（`embedded_backend.dart`
   import Flutter，纯 Dart VM 无法加载本体）：行为由注册表断言 +
   执行体符号核对 + 守卫真实文件系统用例 + analyze 0 issues +
   代码对照覆盖；`web_search` / `integration_call` 等工具不做联网
   实测（执行体为种子树原文 + 既有服务）。
3. B 档 5 个工具未恢复（见 §32.4）；5 处锁定断言靠读码判定
   （已在 -impl 树逐行核对原文仍在，行号与 §32.4 表一致）。
4. 恢复的工具块是种子树原文（dart format 3.14.0 会重排其中若干长
   行，与 round35 同款格式漂移）；为保"逐字取自种子树"可验证，本
   轮不做全文件 `dart format`，新增的 S5 守卫行与 memory_store
   改动行本身是 format-clean 的。基线 `memory_store.dart` 本身
   亦非 format-clean（既有漂移）。
5. S2 工作区默认改回沙箱、S3 命令面板方向键、SubAgentRecord 字段
   对齐、im/audit.py、Pages #1、round26 PLY 用例同步均未动（原因
   见切片报告 §1.2/§1.3/§1.6/§1.8/§1.9）。

### 32.7 补丁与 round32 §5.21 同步

- 补丁生成：`~/workspace/tangram-agent-work/gen_patch_round36.py`
  （仿 round35 做法），以远程 `d42ef5c2` 的 blob 为 pre-image 在
  /tmp scratch 仓库里重建原始树、叠加 -impl 改动、产出源码-only
  补丁；验证：`git apply --check --index` 通过、应用后文件与
  -impl 工作树逐字节一致、blob SHA 一致；补丁只含 3 个文件、零
  测试文件。
- post-image blob：`embedded_backend.dart`
  `0dd4a1f40d9d8dff95f96841926cdccabdafc33f`；
  `memory_store.dart`
  `a41cc619f700614d72506cf9124d1ab71e9479a0`；
  `CODE-AUDIT-0.0.41.md` 自身
  `024c5677960a5cd6d6e60e3044fdcd84ab583ba9`。
- round32 检查脚本 §5.21 同步更新（只改本地脚本
  `check_round32_secret_escalation_r36impl.dart`，不进补丁）：
  `embedded_backend.dart` 移出 untouched 清单，改为"其余 4 文件
  与远程 blob 一致 + `embedded_backend.dart` 与本轮 post-image
  blob 一致"；改后重跑 **38/0**（r36 原件对基线树仍为 38/0）。

## 33. Round37：收紧两处静默错误处理（F-10 修复 + F-11 修复）+ 顺带小修

### 33.1 设计依据与审计结论

- 主题：两处都是"错了也不出声"的静默处理——F-10 把合法内容静默
  改坏，F-11 把非法输入静默接受。同一主题、同一轮次、两个纯 Dart
  文件，Dart VM 可逐项断言。
- F-10（`frontend/lib/harness/cloud_error.dart:101-106`）：旧实现
  先 `replaceAll(r'\n', ' ')`，字面量 `\\n`（反斜杠 + n，如路径
  `C:\notes` 经 JSON 转义后的 `C:\\notes`）的第二个反斜杠与 `n`
  被当成 `\n` 转义，整个 `\\n` 被吃掉只剩空格；VM 实测复现：
  `path C:\notes bad` 变 `path C:\ otes bad`。入口链：
  `extractCloudProviderMessage`（:135，公开）与 `friendlyCloudError`
  （:221，兜底分支 5 → `_briefLine` → `_extractMessage`）在 JSON
  解码失败时走正则 + `_unescapeJsonFragment`；`tangram_ai_provider.dart`
  与 `embedded_backend.dart:2920` 复用同一真源，修一处全受益。
- F-11（`frontend/lib/harness/workspace_mode.dart:24-25`）：
  `parse` 为 `raw == local ? local : sandbox`，`parse('loca')` /
  `parse('')` / `parse(null)` 均静默返回 sandbox；VM 实测复现。
  后果分三处：`load()` 已存值损坏时静默变 sandbox（方向安全但
  配置损坏永远不被发现）；`_workspaceControl` 的 `set`（`embedded_backend.dart:2321`）
  与 quota（`:2453`）会把模型/调用方传错的模式静默切到 sandbox 并
  持久化/写 policy，是真实的错误接受。
- 顺带小修（均已逐项核实）：F-09（`tga_3d_page.dart` 四处 catch
  后 `setState` 无 mounted 守卫，`:130/:178/:281/:310`）；F-08
  （`tga_workspace_page.dart:137`，`_switchMode` finally 无条件
  `_load()`）；S1（`backend_client.dart:184`，distill 训练/安装
  超时 40 分钟 vs 服务端钳顶 3600 秒，见 §33.2）；B（两 workflow
  的 Gradle 缓存 key 未含 `frontend/pubspec.lock`，该文件在远程
  树内已跟踪 blob `610358d1ace2`）；C（§32 的 ①②③④⑥ 六项小瑕疵
  中的五项，见 §33.2）。
- 不破远程测试：`cloud_error_test.dart`（16 个用例）无一例依赖旧的
  错误行为（message 提取用例走 JSON 解码成功路径，不进
  `_unescapeJsonFragment`），且无任何用例含字面量 `\\`；
  `workspace_mode_test.dart` 无任何未知值用例（grep
  `loca|unknown|invalid|parse(` 零命中），`:51` 的 fresh-store 断言
  走"无文件→平台默认"分支，本轮不动该分支。
- 未做（排队）：B 档 5 工具（仍待 cosmo 改 5 处远程测试断言）；
  S2/S4/S6（F-02/F-03/F-04，破 `:51` + 首启选择器未定）；S3
  命令面板方向键（本机无 widget 测试验证手段）；F-06/F-07/
  F-12/F-13（各需设计或定性决定）；E1/E2（需真实训练验证或保留
  策略决定）。`TgaKernelPage` / `TgaSuperAgentPage` 未删未改。

### 33.2 改动

1. **F-10** `frontend/lib/harness/cloud_error.dart`：`_unescapeJsonFragment`
   改占位修法——先把转义反斜杠 `\\` 换成 `\u0000` 占位，再处理 `\n`→
   空格与 `\"`→`"`，最后还原占位。直接调换替换顺序修不好（`\\`→`\`
   后仍会被后一步的 `\n` 匹配）。占位符在错误文本中实际不可能出现。
2. **F-11** `frontend/lib/harness/workspace_mode.dart`：`parse` 在未知值
   时抛 `FormatException('未知工作区模式：$raw，可选 sandbox / local')`；
   `load()` 用内层 `try/catch (FormatException)` 包住 `parse`，捕获后
   返回 sandbox（已存值损坏时落到隔离沙箱，不按"无值"回落到本机电脑）；
   只捕 `FormatException`，读文件失败仍走外层 `on Object` 兜底（平台
   默认不变）。
3. **F-11 调用点** `frontend/lib/harness/embedded_backend.dart`：`set`
   （:2321）与 quota（:2453）两处 `parse` 外包 `try/catch
   (FormatException)`，返回 `_err(e.message)` 明确拒绝，不切换、不持久化、
   不写 policy。全仓其余 `WorkspaceMode.parse` 调用点只有 `load()` 内层
   （已处理），无遗漏。
4. **F-09** `frontend/lib/ui/pages/tga_3d_page.dart`：四处 catch 内
   `setState` 前加 `if (!mounted) return;`（写法照同文件 :49/:167/:228/:296
   先例）。
5. **F-08** `frontend/lib/ui/pages/tga_workspace_page.dart:137`：finally
   改为 `if (mounted) await _load();`，1 行。
6. **S1** `frontend/lib/bridge/backend_client.dart:184`：distill
   `train_sft` / `install_trainer` 的客户端预算 40 分钟 → **65 分钟**。
   服务端 `LocalTrainer.run` 把 `timeoutSeconds` 钳在 30–3600 秒
   （`local_trainer.dart:316`），`_distillTrainSft` 默认 1800 秒；客户
   端 40 分钟小于服务端上限 60 分钟，合法长训练会被客户端先掐断。
   65 分钟覆盖服务端 3600 秒上限并留 5 分钟余量。
7. **B** `.github/workflows/build-all.yml:56`、`.github/workflows/build-apk.yml:28`：
   Gradle 缓存 key 的 `hashFiles(...)` 各加 `'frontend/pubspec.lock'`
   一个参数，共 2 行。语义：Flutter 插件版本由 pubspec.lock 锁定，
   插件变而缓存不失效会让旧插件产物复用；只降命中率、不影响正确性。
8. **C-①** §32 验证表：`skill_recorder 16/16` 加注"（16 个 `test(`
   用例，skill stub 跑法；VM 镜像脚本另为 285 断言，两数口径不同）"。
   数字本身是对的（测试文件恰 16 个 `test(`，stub 跑法实跑 `+16`），
   修的是标注不是数字。另注：baseline subB 的 sweep 汇总曾把两脚本
   数字写反（实测 agent_manager 65、skill_recorder 285）。
9. **C-②** §32.4："测试标题均为'模型只保留 shell 工具'"改为"其中 3 处
   标题含'模型只保留 shell 工具'（routine、computer、call），另 2 处
   分别为'能力声明包含 integration 与工具'、'能力声明包含 memory 与
   记忆工具'"（5 处逐行核对：routine :73、computer :472、call :208
   三处标题确为该文案；integration :439、memory :62 两处不同）。
10. **C-③** §32.2：工具插入区 `:4442`–`:5261` 改为 `:4441`–`:5260`
    （d42ef5c2-impl 树实测：`:4441` 为首个恢复工具 `page_list` 的
    `AgentTool(` 行，`:5260` 为末个恢复工具 `run_sandbox_tests` 的收尾
    `),` 行，`:5261` 为 `shell` 的 `AgentTool(` 行；区间恰 24 个
    `AgentTool(`，820 行总数无误）。
11. **C-④** §32.7：补 CODE-AUDIT 自身 post-image blob
    `024c5677960a5cd6d6e60e3044fdcd84ab583ba9`。
12. **C-⑥** 本地脚本 `check_restore_tools_round36.dart:11` 用法行
    `[<tree>]`→`[<frontend-dir>]`（在 r37 复制版
    `check_restore_tools_round37.dart` 里做；该脚本只在
    `~/workspace/tangram-agent-work/`，不进补丁）。

### 33.3 验证结果（全部在 -impl 副本里实测）

- 新脚本 `check_f10_f11_round37.dart`（25 项断言，本地
  `~/workspace/tangram-agent-work/`，不进补丁）：**-impl 树 25/0**；
  同脚本在基线树（3977adce）上 **14/11**——F-10 的 A1/A1b/A6/A7
  与 F-11 的 B2×4/B3/B5×2 共 11 项失败，复现对照成立（A4/A5 在基
  线上也过，因旧代码只在字面量 `\\n` 处出错）。
- pytest 全套：**285 passed / 6 skipped**（291 collected，rc=0）。
- `flutter analyze` 全量：**No issues found!（0 issues）**。
- conformance 本地版 **53/0**、远程版 **30/0**，rc=0。
- VM 全量 sweep（31 脚本，`run_vm_regression_r37impl.sh`，package
  config 重指 -impl 树）：**31/31 rc=0，OVERALL fail=0**。
- round31 检查脚本 **47/0**；round32 检查脚本 **38/0**（r37impl 版，
  §5.21 已同步更新：其余 4 文件与远程 blob 一致 +
  `embedded_backend.dart` 与本轮 post-image blob 一致；r37 原件
  对基线树仍为 38/0）。
- 既有 Dart 测试：agent_manager **7/7**、approval_gate **7/7**、
  pages_approval **6/6**、skill_recorder **16/16**（impl skill stub
  跑法）、memory_layers_round10 **14/0**。
- `check_restore_tools_round37.dart`（r37 复制版，用法行已按 C-⑥
  修正）：**106/0**。
- 两树 `diff -rq`：恰 **9 个文件**不同，全部是本轮改动文件（见 §33.2），
  无新增页面/路由（GoRoute 仍 4 个），`TgaKernelPage` /
  `TgaSuperAgentPage` 未删未改。

### 33.4 诚实边界

- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库
  与 x64 宿主不匹配，历史环境问题）。
- F-09/F-08 只有 analyze + 读码验证（widget 测试跑不起来）；B 只有
  YAML 静态核对（本机无 Android SDK/Gradle/Java，CI 构建未验证）。
- F-11 的 set/quota 运行时行为未直接跑到（EmbeddedBackend import
  Flutter，VM 无法加载本体）：以 `parse` 抛错断言 + 两处源码结构断言
  （`on FormatException` + `_err(e.message)`）覆盖。
- 3977adce 的训练闭环未做联网/真机实测（只读了代码与测试）；S1 的
  65 分钟预算本身未真实跑一次 60 分钟训练验证（无 llama.cpp 训练环境）。

### 33.5 补丁

- 补丁：`~/workspace/tangram-agent-work/round37_sourceonly_3977adce.patch`
  （9 个源码/文档文件，零测试文件），以 `3977adce` 为 pre-image 生成；
  生成脚本 `~/workspace/tangram-agent-work/gen_patch_round37.py`（仿
  round36 做法）；验证：全新 scratch 仓库 `git apply --check --index`
  通过、应用后 9 文件与 -impl 工作树逐字节一致、blob SHA 一致。
- post-image blob：`cloud_error.dart` `a3ce06e3db8148d2262cabaf7e564ac7cdd85829`；
  `workspace_mode.dart` `d87a00a6f71cc87e80a66020096abbe0ccdfb21a`；
  `embedded_backend.dart` `f5d2751808c53450f0015be5cda28069403ead95`；
  `tga_3d_page.dart` `91551b90367c666e1c9ab37a10f10acf17f553e9`；
  `tga_workspace_page.dart` `477a7751dc86b9fd1936b07b7dce1e43a01faeb9`；
  `backend_client.dart` `05cd6ee51150bf67a3f39d5777d039c0d59701f6`；
  `build-all.yml` `2f9b09f1ac17be329a325e0e8aae911de768adf4`；
  `build-apk.yml` `5c772b83ffdb4a73f7b804ff66e0230b0ad32238`。
  `CODE-AUDIT-0.0.41.md` 自身的 post-image blob 不在正文自引（自引会
  循环改 blob），以补丁验证时实测值为准，见本轮实施报告。
- round32 检查脚本 §5.21 同步更新（只改本地脚本
  `check_round32_secret_escalation_r37impl.dart`，不进补丁）：
  `embedded_backend.dart` 移出 untouched 清单，改为"其余 4 文件
  与远程 blob 一致 + `embedded_backend.dart` 与本轮 post-image
  blob 一致"；改后重跑 **38/0**（r37 原件对基线树仍为 38/0）。

## 34. Round38：命令面板方向键导航（S3/F-14）+ 训练报告钳制值（D1）+ C-⑤

### 34.1 设计依据与审计结论

- S3（F-14）：命令面板只有 Esc 绑定（`command_palette.dart:113`），
  方向键全仓唯一先例在 `tga_sandbox_page.dart:210-214`（历史翻页，夹住语义）。
  本轮把可验证的部分（过滤 + 选中索引移动 + 提交选中项）从 widget 剥离成
  纯 Dart 模型类 `command_palette_model.dart`（零 flutter import），widget 只做
  接线：每次 build 用当前 `context.t(labelKey)` 解析值同步条目，模型只保留
  query 与选中索引。两处设计定死：**夹住不环绕**（与沙箱历史翻页同款语义）、
  **选中默认第 0 项**（与旧 `_submitFirst` 回车开第一条的行为完全一致）。
- D1（本轮新发现）：`local_trainer.dart:267-268` 把超限参数钳制后才交给
  `buildCommand`（`:306-308`），但成功报告（`:364-366`）回写的是原始值，
  落盘的 `training/last_run.json`（`:374`）因而记录 15 / 32 / 200，
  而真实执行是 10 epochs / 64 ctx / 128 batch。调用点 `_distillTrainSft`
  （`embedded_backend.dart:7799-7810`）不做 clamp，模型侧工具调用传超限值即可触发。
- C-⑤：§32.4 补半句定语"（5 名在 `embedded_backend.dart` 中零命中）"，
  防后人把"不在 `caps['tools']` 里"误读为全仓零命中；本轮重跑 grep 复核，
  5 名在 `embedded_backend.dart` 中仍为 0 命中。

### 34.2 改动

1. **S3 新文件** `frontend/lib/flai/flows/sidebar/command_palette_model.dart`
   （93 行）：`CommandPaletteEntry`（key/label/searchText/isAction）+
   `CommandPaletteModel`（actions/items、query、selectedIndex、visible、selected、
   setQuery、moveUp、moveDown；另有 `sync` 供 widget 每次 build 同步条目，只换条目
   不丢 query/选中）。过滤语义逐字照抄既有 `_filteredItems`。
2. **S3 接线** `frontend/lib/flai/flows/sidebar/command_palette.dart`
   （+63/−11 行，306→358）：state 持有模型并在 build 内同步条目；
   `CallbackShortcuts` 加 ArrowUp/ArrowDown → moveUp/moveDown + setState
   （保留 Esc）；`_row` 加 `selected` 参数，选中行用既有色板 `c.bgModule`
   高亮，未引入新颜色 token；回车提交由 `_submitFirst` 改为 `_submitSelected`
   （提交 `model.selected`）；`onChanged` 调 `model.setQuery(v)`；
   底部提示改为「↑↓ 选择 · 回车打开 · ⌘/Ctrl+K 随时唤起」。
3. **D1** `frontend/lib/harness/local_trainer.dart:364-366`（+3/−3）：
   report 三字段改为钳制后值（`epochs.clamp(1, 10)`、`effectiveContext`、
   `effectiveBatch`，与 `:267-268` / `:306-308` 同一作用域直接用）。
4. **C-⑤** 本节 §32.4 补半句定语（见 §34.1）；本节 §34 为本轮记录。
5. **§32.4/§33.2 行号核查结论（未改动）**：基线报告称 5 处断言行号偏大
   7–11 行（实测 `:66/:464/:428/:197/:51`），本轮逐行核实——那 5 行是
   `test(` 标题行，而 §32.4 表格与 §33.2 第 9 项引用的 `:73/:472/:439/
   :208/:62` 是 `isNot(contains('…'))` 断言行本身（逐文件 grep 核对无误，
   且正是"改法（1 行）"列要改的那一行）。文档引用无误，**不更正**；
   两组数字口径不同（标题行 vs 断言行），特此钉住，免得下一轮再"纠正"。
   标题逐字复核：routine/computer/call 三处确为"模型只保留 shell 工具"，
   integration、memory 两处标题分别为"能力声明包含 integration 与工具"、
   "能力声明包含 memory 与记忆工具"。

### 34.3 验证结果（全部在 -impl 副本里实测）

- 新脚本 `~/workspace/tangram-agent-work/check_s3_round38.dart`（本地，
  不进补丁）：30 项断言（原型 25 项 + 2 项与既有 widget 测试等价的镜像断言：
  过滤「知识」→提交选中 `sidebar.knowledge`；过滤「设置」→提交操作优先于
  导航）+ 3 项 `sync` 保留状态断言，共 **30/0**；基线树对照因 import 不到
  新文件而失败（rc=254，修复前/后对照成立）。
- 全量回归与 round38 基线数字逐项持平（-impl 树实测，见实施报告）：
  pytest **285/6**、flutter analyze **0 issues**、conformance 本地 **53/0**、
  远程 **30/0**、VM sweep **31/31**、round31 **47/0**、round32 **38/0**、
  既有 Dart 测试 7/7、7/7、6/6、16/16、memory_layers **14/0**、
  restore 脚本 **106/0**。无任何回归。
- 补丁：`~/workspace/tangram-agent-work/round38_sourceonly_510781a5.patch`
  （4 个文件，零测试文件），以 `510781a5` 为 pre-image 生成；验证：全新
  scratch 仓库 `git apply --check --index` 通过、应用后逐文件比对 blob SHA 一致（见实施报告）。

### 34.4 诚实边界

- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库
  与 x64 宿主不匹配，历史环境问题）。
- S3 的 widget 接线层（高亮、快捷键绑定、回车提交选中项）只有 analyze +
  读码 + 模型层 VM 断言，widget 交互本身未在真机/模拟器上跑过；但回车默认
  开第 0 项与旧行为一致，既有 2 个 testWidgets 用例（回车开第一条 / 操作优先）
  无需改动即应继续通过，过滤语义逐字照抄，无输出变化。
- D1 只有 analyze + 读码（`local_trainer.dart` 因传递导入 `dart:ui`，
  纯 Dart VM 无法加载，未写 VM 断言）；`run()` 本体需真实沙箱与真实训练，
  本机无环境。D1 不解决 E1（激活成功后 `last_run.json` 的 activated 仍为
  false，仍需真实训练验证，继续排队）。
- B 档 5 工具本轮绝对不做（仍待 cosmo 改 5 处远程测试断言）；GoRoute 仍 4 个；
  `TgaKernelPage` / `TgaSuperAgentPage` 未删改。

## 35. Round39：桌面无障碍探测缓存（F-13）+ 入口计数修正（C-⑥）+ F-14 状态更正

### 35.1 设计依据与审计结论

- F-13：`_workspaceStatus`（`embedded_backend.dart:2351`，调用在 `:2366`）每次调用都调
  一次 `DesktopAccessibility.capabilities()`，后者每次都 spawn 真实进程
  （Linux 上 `python3 -c "import gi…"`，解释器启动本身就有可观开销，
  超时上限 8 秒）；另两处调用点同样每次实跑：`desktop_capabilities` 动作
  （`embedded_backend.dart:2337`）与 `tree()` 内部
  （`desktop_accessibility.dart:125`，先调 `capabilities()` 再决定是否读树）。
  状态页每刷新一次就 spawn 至少一个探测进程。本轮在 `capabilities()` 入口
  加静态缓存（见 §35.2），`tree()` 与 `_workspaceStatus` 不动、自动受益。
- C-⑥（本轮新发现，cosmo 新文件措辞错误）：`muse_ia.dart` 注释写“全部 38
  个真实入口均已登记”，实为 **35** 个。实证：`workspace_sections.dart`
  声明 35 个 NavItem，`kNavKeyToMuseGroup` 登记 35 个 key，两集合完全相等
  （声明−映射 = ∅，映射−声明 = ∅）；“38”的来源是把 3 个内置核心 key
  （`sidebar.kernel` / `sidebar.plugins` / `sidebar.superAgent`，见
  `kBuiltinCoreNavKeys`）也算了进去，但这 3 个不是导航入口（无 NavItem、
  有意不在侧栏），不应计入。映射本身无遗漏，只改注释 1 行。
- cosmo 本轮三提交审查结论（基线轮逐文件核查，见实施报告）：`2ee470d9`
  / `3c0b728e` 为设计令牌数值对齐（颜色、字号阶梯、圆角、气泡底色、
  Switch 视觉缩放），`ad71b50c` 为 Muse IA 结构复刻（新建 `muse_ia.dart`
  单一数据源、底部导航 5→7 Tab、侧栏 4 组→Muse 6 组可折叠）；核心逻辑未动、
  未引入新占位/假功能、未违反“内置核心功能不得加操作页面”规则；
  `muse_ia.dart` 仅被 3 个文件引用（`doubao_bottom_nav.dart`、
  `sidebar_drawer.dart`、`doubao_ui_test.dart`），未挂到任何路由或操作页面；
  `TgaKernelPage` / `TgaSuperAgentPage` 未动、无新增路由引用。
- **F-14 状态更正：仍在 → 已修**（round38 S3 落地在位）：
  `command_palette_model.dart`（`selectedIndex` 默认 0、方向键夹住不环绕）、
  `command_palette.dart`（ArrowUp/ArrowDown → moveUp/moveDown、回车提交选中项、
  选中行高亮、底部提示）。此前各轮表格写“仍在”是状态滞后，特此更正。
- **§32.4/§33.2 行号核查结论重申（未改动）**：5 处 B 档锁定断言行
  `:73/:472/:439/:208/:62` 是 `isNot(contains('…'))` 断言行本身，文档引用无误；
  round38 基线报告报的 `:66/:464/:428/:197/:51` 是 `test(` 标题行，口径不同。
  round38 实施报告 §8.5 建议的“顺带更正行号”已被基线轮证伪，**本轮不执行**，
  两组数字口径不同，特此钉住，免得下一轮再“纠正”。

### 35.2 改动

1. **F-13** `frontend/lib/harness/desktop_accessibility.dart`（约 +30/−2 行，
   纯 `dart:convert` + `dart:io`，VM 可加载）：新增静态缓存 `_cachedCaps` /
   `_cachedAt` 与两个 TTL 常量（成功 `granted` 60 秒、其余 10 秒）；
   原 `capabilities()` 体改名为 `_probeCapabilities()`（真实探测一次，不走缓存），
   新 `capabilities()` 为缓存包装：未过期返回 `Map.of` 副本，过期或无缓存则实测
   并刷新缓存、同样返回副本。返回副本防调用方改动 map 污染缓存；`tree()` /
   `_workspaceStatus` / `_ok` / `_run` / `_brief` 均不动。**不做** in-flight 去重
   （并发冷启动可能各探测一次，结果相同、无错误后果）、**不做**手动失效接口
   （60 秒内插拔设备/改授权后状态页显示旧值可接受；失败仅缓存 10 秒）。
2. **C-⑥** `frontend/lib/design/muse_ia.dart`（+1/−1）：注释“全部 38 个真实入口
   均已登记”改为“全部 35 个真实入口均已登记”。
3. **本节 §35** 为本轮记录。
4. **本地脚本（不进补丁）**：新脚本
   `~/workspace/tangram-agent-work/check_f13_round39.dart`（16 项断言，见 §35.3）；
   本地 backends VM sweep 脚本 §6 按新 Muse IA 结构改写（`muse_ia.dart` 35 项
   映射 + 回落兜底 + 6 组标题 + 7 Tab；旧 drawer 内映射断言作废），改后
   backends 脚本 **224/0**（原 212/0）；另修正该脚本一处注释失真（composer_v2
   去玻璃化发生在 510781a5 而非 ad71b50c）。VM sweep 回到 **31/31**。

### 35.3 验证结果（全部在 -impl 副本里实测）

- 新脚本 `~/workspace/tangram-agent-work/check_f13_round39.dart`（本地，
  不进补丁）：16 项断言，**16/0**——PATH 前置 python3 计数垫片实测：两次调用
  只探测一次、改动返回 map 不污染缓存、`tree()` 命中缓存不额外探测、11 秒后
  失败缓存过期重新探测（垫片计数 1→2）。基线树对照：同一脚本指回基线树（无缓存）
  为 **12/4**，垫片计数 5，4 项失败恰为缓存断言，对照成立。
- **60 秒成功 TTL 未实测，仅读码**：本机无 AT-SPI、无 macOS/Windows，走不到成功
  路径；成功与失败走同一过期判定谓词，仅 Duration 常量不同，未写假断言。
- 全量回归与 round39 基线数字逐项持平（-impl 树实测，见实施报告）：
  pytest **285/6**、flutter analyze **0 issues**、conformance 本地 **53/0**、
  远程 **30/0**、VM sweep **31/31**（含修复后的 §6；重跑前曾因实施轮运行器漏
  建一个 `_r12_` impl 副本而报 fail=1，补副本后重跑 31/31，属运行器缺文件、
  非代码回归）、round31 **47/0**、round32 **38/0**、既有 Dart 测试 7/7、7/7、
  6/6、16/16、memory_layers **14/0**、restore 脚本 **106/0**。无任何回归。
- 补丁：`~/workspace/tangram-agent-work/round39_sourceonly_ad71b50c.patch`
  （3 个文件，零测试文件），以 `ad71b50c` 为 pre-image 生成；验证：全新
  scratch 仓库 `git apply --check --index` 通过、应用后逐文件比对 blob SHA 一致
  （见实施报告）。两源码文件 post-image blob：
  `desktop_accessibility.dart` `889ad5512d081ea3d2b2381f92b81b700d634bef`、
  `muse_ia.dart` `4150c104ad75f570e76fe86294391be75115b63a`。
  `CODE-AUDIT-0.0.41.md` 自身的 post-image blob 不在正文自引（自引会循环改 blob），
  以补丁验证时实测值为准。

### 35.4 诚实边界

- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库
  与 x64 宿主不匹配，历史环境问题）。
- F-13 的成功路径（60 秒 TTL）只在读码层面核对，未在真机上跑过；失败路径
  （10 秒 TTL）已用计数垫片实测。`tree()` 与 `_workspaceStatus` 的受益是
  自动的（同调 `capabilities()` 入口），未单独在真机状态页上验证。
- B 档 5 工具本轮绝对不做（仍待 cosmo 改 5 处远程测试断言）；GoRoute 仍 4 个；
  `TgaKernelPage` / `TgaSuperAgentPage` 未删改。

## 36. Round40：cron 单值带步长 `a/n` 静默误解修复（F-15）

### 36.1 缺陷与修法

- F-15（本轮新发现）：`frontend/lib/harness/routine_schedule.dart`
  `CronExpression._parseField`（`:265–320`）单值分支（`:302–307`）把 `base` 为
  单值且带步长时写成 `end = value`，步长被丢弃：`5/15`（分钟）只得到 `{5}`，
  标准 cron 语义应为 `{5, 20, 35, 50}`。用户在高级 cron 里写 `5/15 * * * *`
  （本意每小时 :05、:20、:35、:50 各触发一次），实际只在每小时 :05 触发一次，
  少触发 3 次且无任何报错——静默错失触发。`*/n` 与 `a-b/n` 分支不受影响。
- 修法（约 +5/−2 行）：单值分支改 `end = slash >= 0 ? max : value;`
  （`slash` 在 `:281` 已定义，直接用），加 F-15 注释 2 行；文件头 docstring
  `:4` 支持列表补 `` `a/n` ``。其余函数（`nextAfter`、`matchesDate`、
  `presetFromCron`、`unevenInterval`、`formatCron`、`nextRoutineRunDate`）不动，
  均以 `CronField.values` 为输入，修正后自动得到正确集合。无新增操作页面。

### 36.2 验证结果（全部在 -impl 副本里实测）

- 新脚本 `~/workspace/tangram-agent-work/check_r40_cron_step.dart`（本地，
  不进补丁）：13 项断言（A1–A13，A5/A6/A7/A13 拆为子项，共 17 个检查点），
  **17/0**——`5/15` → `{5, 20, 35, 50}`，`0/30` → `{0, 30}`，
  `5/2`（周）→ `{5, 0}`，`1/7`（日）→ `{1, 8, 15, 22, 29}`，
  `nextCronDate` 与 `nextRoutineRunDate` 均返回修正后的触发时刻；
  `2-59/15`、`*/15`、`5/0` 判错与 `formatCron` / `presetFromCron`
  分类（advanced）均保持不变。
- 基线树对照：同一脚本指回基线树（未修复文件）为 **8/9**，失败恰为
  A1、A2、A3、A5a、A5b、A7a、A7b、A8、A12，对照成立。
- 一处更正（切片报告 §2.3 的 A6 基线预期有误）：`55/10` 在新旧代码下均为
  `{55}`（55+10 已超 59），两树均返回 10:55 / 11:55，A6a/A6b 在基线树上
  通过，不具区分力；A6 只作步长越界边界检查，不计入区分项。区分项实为
  A1–A3、A5、A7、A8、A12（9 个检查点），与实测一致。
- 远程 breakage 为零：`routine_schedule_test.dart` 无一用例使用 `a/n` 形式；
  `cronFromPreset` 从不产出 `a/n`；`presetFromCron` 对 `5/15` 仍归类 advanced。
  唯一行为变化是此前写过 `a/n` 的用户例程触发时刻由错误的 `{a}` 变为正确的
  `{a, a+n, …}`，即本次修复的目的本身。
- 全量回归与 round40 基线数字逐项持平（-impl 树实测，见实施报告）：
  pytest **285/6**、flutter analyze **0 issues**、conformance 本地 **53/0**、
  远程 **30/0**、VM sweep **31/31**、round31 **47/0**、round32 **38/0**、
  既有 Dart 测试 7/7、7/7、6/6、16/16、memory_layers **14/0**、restore 脚本
  **106/0**。无任何回归。
- 补丁：`~/workspace/tangram-agent-work/round40_sourceonly_d1f1b90c.patch`
  （2 个文件，零测试文件），以 `d1f1b90c` 为 pre-image 生成；验证：全新
  scratch 仓库 `git apply --check --index` 通过、应用后逐文件比对 blob SHA 一致
  （见实施报告）。`CODE-AUDIT-0.0.41.md` 自身的 post-image blob 不在正文自引
  （自引会循环改 blob），以补丁验证时实测值为准。

### 36.3 诚实边界

- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库
  与 x64 宿主不匹配，历史环境问题）。
- F-15 的触发时刻只在 Dart VM 层面用真实文件断言，未在真机例程调度里跑过；
  `nextRoutineRunDate` 的间隔相位路径（`unevenInterval`）对 `5/15` 返回 null、
  走墙上时间路径，已在断言 A12 中覆盖。
- B 档 5 工具本轮绝对不做（仍待 cosmo 改 5 处远程测试断言）；GoRoute 仍 4 个；
  `TgaKernelPage` / `TgaSuperAgentPage` 未删改。

## 37. Round41：SSH 下工作区来源切换仍可点且报成功（F-07）+ cosmo 3 提交审查

### 37.1 cosmo 本轮 3 提交审查结论（只读核查，未改 cosmo 的代码与文档）

- 7a50c251（strings 文案与侧栏分区）：新增 10 个 `muse.*` key
  （`muse.homeTitle`、`muse.mainChat`、`muse.sideChats`、`muse.spaces`、
  `muse.tabs`、`muse.archived`、`muse.newSideChat`、`muse.createSpace`、
  `muse.collapse`、`muse.expand`、`muse.moveToLibrary`）在
  `tga_strings.dart` 中全部在位，与 `muse_ia.dart` 新增的
  `kMuseSideSections` 10 项一一对应；`sidebar_drawer.dart` 的 4 处
  `kMuseSideSections['…']!` 取值（`expand` / `collapse` `:173-174`、
  `newSideChat` `:313`、`sideChats` `:412`）键全部在 map 内，无空指针风险；
  其余 6 键暂未被代码引用，为预留文案，无害。NavItem `labelKey` 35 个与
  `kNavKeyToMuseGroup` 映射 35 个逐项比对，缺失 0、多余 0。
  `sidebar.newChat` key 未删，`home_screen.dart:200` 仍在用，无死 key 断链；
  `context.t` 缺 key 时回退 `zh ?? key`，永不抛错；折叠 chevron 语义方向正确。
- da4f94d8（通话直连）：三入口确已统一——顶栏打电话
  （`home_screen.dart:212`）、侧栏 `sidebar.calls`（`:316`）、输入栏
  `onCall`（`:394`）全部走 `_openCallPage()` →
  `unawaited(startDirectCall(context))`（`:415-418`）；`startDirectCall`
  定义于 `tga_calls_page.dart:27-58`，`AgentsStore.instance()` 签名
  （`agents_store.dart:412`）与 `.agents`（`:409`）已核对，读失败回落"助手"，
  `context.mounted` 已守卫。`TgaCallsPage` 未被孤立：侧栏
  `workspace_sections.dart:333` 仍有入口，且 `_CallSheet` 内新增"通话记录"
  按钮可进（`tga_calls_page.dart:559-572`）。路由未改，GoRoute 仍 4 个。
- 9a8c0675（Muse 吉祥物资产）：5 个新资产逐个取回验 magic bytes，全部有效——
  `muse_aura_bot.webp`（23,320 B，RIFF/WEBP VP8，804×804）、
  `muse_aura_bot_night.webp`（38,656 B，1440×1440）、
  `muse_connections_hero.webp`（94,144 B，RIFF/WEBP VP8X）、
  `muse_voice_art.webp`（52,888 B，1344×756）、`muse_wordmark.png`
  （5,819 B，PNG，1200×630）；`pubspec.yaml:64-65` 已声明 `- assets/muse/`。
  代码引用的只有 2 个 aura_bot（首页空态按 `c.isDark` 切浅/深、通话空态
  `tga_calls_page.dart:612`），均带 `errorBuilder` 静默兜底；其余 3 个
  全仓 Dart 代码零引用，但 doc §10.13 明写"已入 `assets/muse/` 备用"，属
  cosmo 有意预留，不是漏接线，本轮不硬接线。
- 文档层注记（只记入本节，本轮不改 cosmo 的文档）：design-tokens.md §10.13
  表格写的文件名与实际入库文件名不一致——`aura_bot_body.webp` /
  `_night.webp`（实为 `muse_aura_bot.webp` /
  `muse_aura_bot_night.webp`）、`connections_empty_hero.webp`（实为
  `muse_connections_hero.webp`）、`voice_announcement_art.webp`（实为
  `muse_voice_art.webp`），且 `muse_home_link.webp` 在仓库中根本不存在。

### 37.2 F-07 缺陷与修法

- F-07（遗留缺陷，r35 原定义仍在）：`frontend/lib/ui/pages/tga_workspace_page.dart`
  （1331 行），SSH 远程工作区当前时，工作区来源两个 tile 仍可点、点了还报
  "已切换成功"，而同一页 `:213-216` 已明明白白写着"选择暂不生效"——UI 自相矛盾。
  证据链：`_switchMode`（`:106-140`）发 `workspace set` 控制调用，后端
  `_workspaceControl`（`embedded_backend.dart:2317`，`'set'` 分支）调
  `_applyWorkspaceMode(mode)`（`:2257`，`persist` 默认 `true`）——后端不感知
  SSH，直接持久化并返回 `ok: true`；前端收到 `ok: true` 即弹"已切换到本机电脑"/
  "已切换到内置沙箱"成功提示；实际执行仍走 SSH（持久化的 mode 与 registry 被改，
  断开 SSH 后才突然生效）。
- 关键更正：r37/r40 切片拒掉 F-07 的理由是"缺'SSH 下'的判定设计（页内如何知道
  当前是 SSH？禁用后文案/提示是什么？），需先定方案"——该理由与当前代码不符，
  两项前提均已就位：`:582` 已有判定
  `final bool sshCurrent = persona.sandboxEnvironment == '远端沙箱（SSH）';`，
  `:599` 已传入 `_workspaceSourceSection(sshCurrent)`；`:213-216` 已有提示文案
  "当前使用 SSH 远程工作区，工作区来源选择暂不生效。"，一字不用改；
  `_sourceTile`（`:142-160`）早已支持 `enabled: false`（trailing chevron 隐藏、
  ListTile 置灰、`onTap` 置 null），Android 固定沙箱 tile（`:210`）就是现成先例。
- 修法（+2/−2 行，唯一源码文件）：`:190`（内置 Linux 沙箱 tile）与 `:199`
  （本机电脑 tile）两处 `enabled: true` → `enabled: !sshCurrent`。
  `sshCurrent` 是 `_workspaceSourceSection` 的形参，已在作用域内，不另起变量；
  非 SSH 时 `sshCurrent == false` → `enabled == true`，与现状逐行一致，
  非 SSH 路径零行为变化。Android tile（`:210`，`enabled: false`）不动；
  `:213-216` 提示文案不动；`_switchMode` 本体不动。
- 不在 `_switchMode` 内加 SSH 守卫（已评估，不采用）：`_switchMode` 是该页
  私有方法，全仓仅有的两个调用点就是这两个 tile 的 `onTap`（`:191`、`:200`）；
  tile 置灰后该路径在 SSH 下已不可达；再在 `_switchMode` 内重算一次
  `sandboxEnvironment` 是重复守卫，只加 diff 不加可达保护。
- F-08 的 mounted 守卫不再单独立项：`_switchMode` 的 `finally` 已是
  `if (mounted) await _load()`（`:137`）；`_load()` 入口 `setState` 在所有
  调用点（`initState :59`、`:137`、下拉刷新 `:595`）执行时均为 mounted 同步
  执行，await 后的 `setState` 已是 `if (mounted)`（`:105`）；`_verifyLocal`
  内已有 `if (!mounted) return;` 与 `if (mounted) setState`——r35 的 S6 提案
  中 mounted 部分已全部在位，本轮只做 F-07 的 tile 置灰。

### 37.3 验证结果（全部在 -impl 副本里实测）

- 实施前置核对：基线树 `tga_workspace_page.dart` :190、:199 均为
  `enabled: true`，:582 判定、:599 传入、:213-216 提示文案与切片报告逐项一致，
  确认无误后再改；改后 :190、:199 均为 `enabled: !sshCurrent`，:210 Android
  tile 仍为 `enabled: false`，`_switchMode` 与 `_sourceTile` 本体未动。
- Dart VM 断言脚本：写不了——`tga_workspace_page.dart` 是 Flutter widget
  文件（含 `flutter/material.dart`、`provider` 等 import），纯 Dart VM 无法加载；
  与 round40 的 F-15（零 import 纯 Dart 文件）不同，本轮不写假断言。
  验证改为代码审查 + `flutter analyze` + 全量回归，并如实记录手动验证缺口（见 §37.4）。
- 远程 breakage 为零：`frontend/test/` 全文 grep，无任何测试 import
  `tga_workspace_page.dart`、无任何用例断言 `_sourceTile` 的 `enabled` 状态；
  `workspace_mode_test.dart` 只 import `embedded_backend.dart` / `store.dart` /
  `workspace_mode.dart`，测的是后端 `workspace` 控制域，与本改动无交集；
  S2 的阻塞测试（`workspace_mode_test.dart:51`）测后端行为，本改动不碰
  `workspace_mode.dart` 与 `embedded_backend.dart`，不触该断言。
  无新增操作页面；无导航/路由改动（GoRoute 仍 4 个）；不碰
  `TgaKernelPage` / `TgaSuperAgentPage`；不碰 B 档锁定断言。
- 全量回归与 round41 基线数字逐项持平（-impl 树实测，见实施报告）：
  pytest **285/6**、flutter analyze **0 issues**、conformance 本地 **53/0**、
  远程 **30/0**、VM sweep **31/31**、round31 **47/0**、round32 **38/0**、
  既有 Dart 测试 7/7、7/7、6/6、16/16、memory_layers **14/0**、restore 脚本
  **106/0**、routine_schedule 既有测试 **26/26**（F-15 仍在位）、
  F-15 守卫脚本 **17/0**。无任何回归。
- 补丁：`~/workspace/tangram-agent-work/round41_sourceonly_9a8c0675.patch`
  （2 个文件，零测试文件），以 `9a8c0675` 为 pre-image 生成；验证：全新
  scratch 仓库 `git apply --check --index` 通过、应用后逐文件比对 blob SHA 一致
  （见实施报告）。`CODE-AUDIT-0.0.41.md` 自身的 post-image blob 不在正文自引
  （自引会循环改 blob），以补丁验证时实测值为准。

### 37.4 诚实边界

- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库
  与 x64 宿主不匹配，历史环境问题）；cosmo 的 11 个 Dart 测试本机跑不起来，未重验。
- **SSH 置灰的手动验证本机做不了**：SSH 远程工作区当前时两个 tile 置灰不可点、
  提示文案仍在、切回非 SSH 后恢复可点——需真机/真 SSH 环境，本轮未手动验证，
  仅代码审查 + analyze + 全量回归。
- F-13 的 60 秒成功 TTL 仍未实测（无 AT-SPI），仅读码核对（沿用基线结论）。
- B 档 5 工具本轮绝对不做（仍待 cosmo 改 5 处远程测试断言）；GoRoute 仍 4 个；
  `TgaKernelPage` / `TgaSuperAgentPage` 未删改。

## 38. Round42：Tab 内容页重复卡片修复（D-3）+ cosmo 4 提交与 89debb29 品牌替换审查

### 38.1 cosmo 本轮 4 提交 + 89debb29 品牌替换审查结论（只读核查，未改 cosmo 的代码与文档）

- **89debb29 品牌替换——代码与资产通过，仅文档层 1 缺陷**：新增 6 个
  `frontend/assets/brand/tga_mascot_*.webp`（avatar、avatar_white、dark、
  fullbody、transparent、white），逐个验 RIFF/WEBP magic 与尺寸字段全部有效，
  合计 143,892 字节 ≈ 140.5 KiB，§10.14 "3.7MB → 140KB" 属实；`pubspec.yaml:65`
  目录级声明 `- assets/brand/`，6 个全部覆盖，`:64` 注释已同步为"TGA 自有
  吉祥物品牌资产"；Dart/YAML 对 `assets/muse/` 零残留；两处 Dart 引用逐字正确且
  有 `errorBuilder` 兜底（empty_chat_state.dart:86-87、tga_calls_page.dart:612）；
  TGA 鹿标保留（`assets/logo/` 未动）；UI 文案无 Muse 商标残留
  （`tga_strings.dart:150` 为"问问 TGA…"）。**缺陷（文档层，本轮不修）**：
  design-tokens.md §10.13（:378–383）一个字没动，仍以错误文件名描述已被删除的
  Muse 资产，且 :383 仍称"资产集中在 `frontend/assets/muse/`，pubspec 已声明"——
  该目录已不存在，此句现为假话，与同文件 §10.14 :404 "无残留"自相矛盾；上一轮
  发现的 4 处旧文件名错误一项都没修。另：4 个新资产未被代码引用（avatar、
  avatar_white、dark、fullbody，合计 85,972 字节），因 pubspec 目录级声明会
  被打进包——无自然落点，不发明 UI 接线。
- **54ff557f 玻璃接入——通过，但提交信息夸大**：修改 6 个文件，6 处接线均为真实
  接线（底栏 `TgaLiquidGlass`、输入框/抽屉 `TgaGlass.glassFilter`、顶栏/快捷卡片
  `TgaGlass.surface`、背景层 `_AuraPainter` 三团径向光晕）；但称"新增液态玻璃
  实现"，实际零新增——全部实现在 `c1168888` 时已存在，应为"把既有玻璃实现接入
  主界面"。该提交前 `Lg*` 控件库（2036 行）在 UI 层仍零引用，唯一真实消费者是
  桌宠气泡的 `LgSurface`。
- **ac6367f2 玻璃精简——通过，行数核实无误**：删除 6（4 个 liquid_glass + 2 个
  测试），修改 8；行数逐项核对完全吻合（修改文件 +119/−356，删除文件 −2347，
  合计 +119/−2703，净 −2584）；`tga_glass.dart` 493 → 259 行无误；透明度改动逐项
  核实；精简版无残留死 API，存活 API 全部有真实调用，7 个 UI 消费方在位，无任何
  页面 import 已删文件。**次要发现 D2**：被删的 `liquid_glass_test.dart:121-141`
  断言的却是存活的 `TgaGlass` API，整文件删除使 `TgaGlass` 常量失去了唯一的数值
  回归覆盖，应由 cosmo 补一个小的 `tga_glass` 回归测试（测试文件不由我方上传）。
  **提交信息数字有误**：称"design 目录 3898→3236 行"，实测 `54ff557f` 时 design
  目录为 5517 行（另一口径为 5432 行，取决于是否计入测试文件），终值 3236 行无误，
  仅起始数字有误。**背景图能力说明（非回归）**：`TgaGlassBackdrop` 是唯一能渲染
  背景图的 widget，但它在 `54ff557f` 时已零调用；`BackgroundStore.imageProvider`
  在最终树 lib 内零渲染消费方——自定义背景图此前已不显示，本提交未造成行为回归，
  只是删掉了唯一的渲染路径，若日后要恢复该功能需重写。
- **df6116e9 死代码清理——通过，零引用核实**：本身删 8 文件 + `auth_provider.dart`
  −8 行，合计净删 5928 行，与提交信息完全一致；被删的 8 个文件（settings_drawer、
  elevenlabs_voice_provider、graph_viewer、tga_creator_page、tga_customize_page、
  tga_kernel_page、tga_plugins_page、tga_super_agent_page）逐一全仓 grep 类名/
  路由/NavItem.page/命令面板，**零代码引用**。**决定冲突（提请用户/cosmo 追认，
  本轮不裁决、不恢复）**：MEMORY 记录 2026-11-16 用户批准"只做 2 个缺口然后推
  一次；删除未引用的 TgaKernelPage/TgaSuperAgentPage 文件**不包含**"，df6116e9
  由 cosmo 删除了这两个文件——与该记录决定冲突。是否追认需用户/cosmo 定夺。
  **更正**：§37.4 末尾称 `TgaKernelPage` / `TgaSuperAgentPage`"未删改"一句现已
  过时（写于删除之前），以本节为准。
- **190dd336 Tab 内容页框架——无假卡片；有 D-3 重复卡片 + D-4 计数失实**：仅 2
  个文件（新增 `muse_tab_page.dart` 261 行，修改 `home_screen.dart`）；`muse_tab_page.dart`
  本身不含硬编码卡片、无 TODO、无 Snackbar 占位，卡片全部由传入的 `NavItem` 动态
  渲染，点击走 `_openNavItem` 进入真实页面；`workspace_sections.dart` 的
  `_allWorkspaceNavItems()` 共 35 项，**每一项都有非空 `page:`**，无一为 null。
  GoRoute 仍 4 个，无新增路由/操作页面；Tab 内容页是已有 7 Tab 的 body 内容填充，
  未给万物皆插件 / Super Agent / 沙箱等内置核心新增任何入口。**D-4（提交信息计数
  失实）**：称"33 个真实入口（动态 7/点子 8/目标 5/网络 6/连接器 5/资源库 3）"——
  括号内求和 = 34，不是 33；点子组映射表实有 **9** 个 key，不是 8；连接器组实际
  渲染 **4** 个——`sidebar.sandbox` 被 `kBuiltinCoreNavKeys` 从 nav/command 两表
  同时剔除，永不渲染；它是映射表 35 个 key 中唯一不渲染的，`muse_ia.dart:17,156`
  称"35 个入口…0 遗漏"亦不成立。沙箱缺席本身是既往设计（该过滤在 89debb29 之前
  已存在，非 190dd336 引入），但"0 遗漏"的宣称是错的。行为变化（非缺陷）：190dd336
  前点底部 Tab 直接 push 对应单页，此后改为同级切换显示卡片网格，到达同一功能需
  多点一次，这是提交信息明示的设计（对齐 Muse），非 bug。

### 38.2 D-3 缺陷与修法

- **问题**：`home_screen.dart` 的 `_buildMuseTabPage`（:414-425），`:422` 把两份
  列表直接拼接，未去重：`navItems: <NavItem>[...config.navItems, ...config.commandItems]`。
  `config.navItems`（高频入口）是 `config.commandItems`（命令入口）的子集，拼接后
  同一 `labelKey` 出现两次；`muse_tab_page.dart` 按 `museGroupOf(item.labelKey)` 过滤
  后逐张渲染，重复项原样出现两次；页头计数取过滤后 `items.length`，同步虚高。
- **口径核实（实施轮在新树上逐行核实，程序实算）**：切片初稿的"6 张重复、40 张卡片"
  与基线报告的"4 个入口各渲染两次、34 张卡片"均正确，但适用条件不同——
  - **运行时默认配置**（`visibleNavKeys = knownNavKeys`，main.dart 恒传保存值或默认值；
    保存配置加载时也会被过滤为 knownNavKeys 子集，故 overview/schedule/run/mosaic
    永不进入可见集）：navItems 4 项（store、knowledge、workflow、pages）+
    commandItems 30 项 = **34 张卡片、30 个唯一入口、4 处重复**（store、workflow、
    pages、knowledge 各 ×2）；分 Tab：动态 6/6、点子 12/9、目标 3/3、网络 6/6、
    连接器 4/4、资源库 3/2（卡片数/唯一数）。
  - **不过滤回退**（`visibleKeys == null`，运行时不出现，仅作边界口径）：navItems 6 项
    + commandItems 34 项 = 40 张卡片、34 个唯一入口、6 处重复（另加 overview、schedule）；
    分 Tab：动态 8/7、点子 12/9、目标 6/5、网络 6/6、连接器 4/4、资源库 4/3。
  - 修法本身与配置无关：两种情形下重复均被消除。
- **修法**（`frontend/lib/flai/screens/home_screen.dart:422` 一处，+12/−1 行，其中
  4 行注释 + 8 行代码；其余行 :414-421、:423-425 未动）：
  ```dart
  // :422 改前（1 行）：
        navItems: <NavItem>[...config.navItems, ...config.commandItems],
  // :422 改后（按 labelKey 过滤 commandItems）：
        navItems: <NavItem>[
          ...config.navItems,
          ...config.commandItems.where(
            (NavItem item) => !config.navItems.any(
              (NavItem n) => n.labelKey == item.labelKey,
            ),
          ),
        ],
  ```
  以 `labelKey` 去重：35 项的 `labelKey` 均唯一，同 `labelKey` 即同一 `NavItem`，
  去重不改变任何卡片的去向；顺序不变（高频在前，其余按原序），非重复路径零行为变化。
  修后运行时默认配置 34 → 30 张卡片（动态 6、点子 9、目标 3、网络 6、连接器 4、
  资源库 2），页头计数同步正确（计数取过滤后列表长度，无需另改 `muse_tab_page.dart`）。
  **不改 `muse_tab_page.dart`**：重复的根在传入列表，不在渲染层；在渲染层再做一次
  去重是重复逻辑。**不把沙箱接进连接器 Tab**：需从 `kBuiltinCoreNavKeys` 中删
  `'sidebar.sandbox'`，与"内置核心不设操作页"明文规则冲突，需先由用户/cosmo 改规则。
  另：默认配置下 overview/run/schedule/mosaic/sandbox 5 个入口永不渲染为卡片（前 4 个
  不在 knownNavKeys 内、沙箱被内置核心过滤），是既往可见集设计问题，不属 D-3，本轮不修。

### 38.3 验证结果（全部在 -impl 副本里实测）

- `flutter analyze` 全量：**No issues found!（0 issues）**，rc=0。改动仅为集合表达式，
  无新 import、无新符号。
- 去重断言（本地脚本复算，不上传）：解析新树 `workspace_sections.dart` 与
  `muse_ia.dart`，确认每 Tab 渲染数 = distinct 数（默认配置：动态 6、点子 9、
  目标 3、网络 6、连接器 4、资源库 2，合计 30；不过滤回退：动态 7、点子 9、目标 5、
  网络 6、连接器 4、资源库 3，合计 34）。
- 全量回归与 round42 基线逐项持平、零回归：pytest 全套 **285 passed / 6 skipped**
  （18.78s，rc=0；6 条 skip 构成与基线一字相同）；conformance 本地版 **53/0**、远程版
  **30/0**；VM sweep **31/31**（backends **224/0**、kokoro **56 assertions** 全过——
  两处 round35 玻璃断言已按"玻璃已接回"现状更新本地期望，见下）；round31 **47/0**、
  round32 **38/0**；既有 Dart 测试 agent_manager **7/7**、approval_gate **7/7**、
  pages_approval **6/6**、skill_recorder **16/16**、memory_layers **14/0**、restore
  脚本 **106/0**、routine_schedule 既有测试 **26/26**（F-15 仍在位）、F-15 守卫脚本
  **17/0**；其余 sweep 抽查计数与 r41 一致（wiring 289/0、dirty_persist 98/0、
  boot_dirty 95/0、restore_dirty 95/0、audit_round14 118/0、phase2 80/0、audit_rotation
  178/0、phase3_dispatch 143/0、phase3_auditlog 63/0、kernel_guard_round13 110/0、
  kernel_guard_round12 50/0、sandbox_provider 78 assertions、mcp_hardening 39 项、
  mcp_registry 23 项、agent_manager 65 项、skill_recorder 285 assertions）。
- **基线 3 项变化的处理（本地-only，不进补丁）**：
  - flutter analyze 基线 6 errors 已清零：cosmo df6116e9 删除 elevenlabs provider 后，
    本地-only 的 `voice_provider_round9_test.dart`（import 已删文件）与
    `voice_provider_kokoro_round16_test.dart`（:294 断言 composer 不 import tga_glass，
    54ff557f 后已失效）过期。本轮只在本地修好：round9 删除 ElevenLabs 整组与 import，
    availability 一测改用未配密钥的 OpenAI 兼容后端验证「未配置 → 不可用」
    （`VoiceProviderKind.elevenLabs` 枚举值仍在，"切到未注册后端留在本地"一测仍以它
    验证回落路径）；kokoro 一测改为断言 composer 已重新接入 tga_glass；工作脚本
    `check_voice_provider_round9.dart` 同步删除 ElevenLabs 一节。VM 复跑
    **50 assertions 全过**。三者均不在远程树，绝不上传。
  - VM sweep 基线 29/31 已恢复 31/31：backends 222/2 与 kokoro rc=255 均为 round35
    玻璃断言过期（cosmo 54ff557f 把 tga_glass 重新接回 7 个 lib 文件），不是源码回归。
    本轮只更新本地断言期望：backends 期望 lib 内引用者由 0 改为 **7**（empty_chat_state、
    composer_v2、doubao_bottom_nav、muse_tab_page、sidebar_drawer、home_screen、
    tga_deer_pet，逐文件 grep 核实），composer 由"去掉玻璃调用"改为"已重新接入"；
    kokoro 同理翻转两处 composer 断言。断言脚本只在本地，不进补丁。
  - cosmo 的 11 个 Dart 测试本机仍跑不起来（`flutter test` llamadart arm64 .so 与 x64
    宿主不匹配，历史环境问题），未重验。
- 补丁：`~/workspace/tangram-agent-work/round42_sourceonly_190dd336.patch`
  （2 个文件，零测试文件），以 `190dd336` 为 pre-image 生成；验证：全新 scratch 仓库
  `git apply --check --index` 通过、应用后逐文件比对 blob SHA 一致（见实施报告）。
  `CODE-AUDIT-0.0.41.md` 自身的 post-image blob 不在正文自引（自引会循环改 blob），
  以补丁验证时实测值为准。

### 38.4 遗留：D-1 精确修法（留待下轮）与计数失实注记

- **D-1（本轮不修，精确修法已定稿，下轮首选）**：`frontend/tool/card_perf_guard.dart`
  被 ac6367f2/df6116e9 的删除弄坏，运行必抛错——`:35-36` 断言已删的
  `TgaGlassBackdrop`（`indexOf` 返回 -1 即 throw），`:48` 仍读已删的
  `lib/design/liquid_glass.dart`（`readAsStringSync` 抛 `FileSystemException`）。
  修法：删 `:34-42` 九行块（`TgaGlassBackdrop` 断言块，含 `:42` 的 `ok(backdrop.contains
  ('errorBuilder')…)`，只删到 :41 会留编译错误）+ 删 `:48` 的
  `'lib/design/liquid_glass.dart',` 一行 + `:44` 注释去掉 `LgSurface`；修后
  `runtimeBlur` 计数为 `tga_glass.dart`(1) + `composer_v2.dart`(1) = 2 ≤ 3，仍通过；
  末尾 print 文案"背景层无全屏矩阵"修后不再被断言覆盖，措辞残留无害，不必动。缓解因素：
  无任何 CI workflow 引用此脚本（仅其自身头注释与审计文档提及），故是潜伏缺陷而非
  CI 阻断。另：审计文档 §31.3（:2141-2143）早已预警"删文件会同时弄坏两个远程文件"，
  其中测试文件随 ac6367f2 一并删了，但守卫脚本没人修。
- **其余注记（本轮不单独修）**：design-tokens.md §10.13 未更正（见 §38.1）；D-4 计数
  失实（见 §38.1）；TgaKernelPage/TgaSuperAgentPage 删除的决定冲突（见 §38.1）；
  D2 的 `tga_glass` 数值回归测试待 cosmo 补；B 档 5 工具仍锁定（5 处远程测试断言未动）；
  S2/S4/S6、E1/E2、F-06/F-12、SubAgentRecord、im/audit.py、Pages #1、Rakazo
  #2/#4/#5/#6/#7/#8/#9/#10 均未变，仍按 r41 拒掉结论排队。

### 38.5 诚实边界

- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库
  与 x64 宿主不匹配，历史环境问题）；cosmo 的 11 个 Dart 测试本机跑不起来，未重验。
- **Tab 卡片去重的手动验证本机做不了**：真机打开 6 个 Tab，逐页数卡片、核对页头计数
  （默认配置下应为动态 6、点子 9、目标 3、网络 6、连接器 4、资源库 2，共 30 张）——
  需真机环境，本轮仅代码审查 + analyze + 本地脚本复算 + 全量回归，未手动验证。
- D-3 未写 Dart VM 断言脚本：`home_screen.dart` 是 Flutter widget 文件（含
  `flutter/material.dart` 等 import），纯 Dart VM 无法加载，未写假断言。
- `card_perf_guard.dart` 的失败是静态推导（`indexOf` 返回 -1 即 throw、读已删文件即
  抛文件异常），未经实际执行验证；玻璃视觉效果未在真机上验证。
- F-13 的 60 秒成功 TTL 仍未实测（无 AT-SPI），仅读码核对（沿用基线结论）。
- B 档 5 工具本轮绝对不做（仍待 cosmo 改 5 处远程测试断言）；GoRoute 仍 4 个；
  `TgaKernelPage` / `TgaSuperAgentPage` 已被 cosmo 删除（见 §38.1），本轮不恢复。

## 39. Round43：设置页关于头像补 errorBuilder 兜底（D-5）+ cosmo 3 提交审查

### 39.1 cosmo 本轮 3 提交审查结论（只读核查，未改 cosmo 的代码与文档）

- **9576db62 增强沙箱实测并修复玻璃交互——功能通过，文档数字 1 处错误**：
  改 21 文件（0 增 0 删），+507/−187（blob 逐行数，与 Gitee stats 一致）；版本
  0.0.42→0.0.43。实测接线均真实：安装器源顺序 codeload 优先
  （`local_trainer.dart:38-41`）、CMake 显式 `-DLLAMA_BUILD_EXAMPLES=ON`、
  玻璃高光层包 `IgnorePointer` 修吞点击（`tga_glass.dart:190`）、氛围光晕接
  玻璃开关/强度三档（`_AuraPainter` 新增 `intensity`，alpha 0.55/1.0/1.35）、
  后端 `load()` 强制重探测（`local_llm.py:274` 调 `force=True`）、运行时 status
  加真实引擎指标；测试改动三处均核实为真修正（`theme_contrast_test.dart`
  的 0xFF111111→0xFF111112 因源码本身即 0xFF111112；`search_artifact_test.dart`
  的 search_all 翻转因 `embedded_backend.dart:5044` 真实注册；`ui_polish_test.dart`
  重写与 `muse_ia.dart`/`workspace_sections.dart` 逐项一致）。**数字失实**：
  提交信息称"本轮涉及的 8 个 Dart 文件 flutter analyze 0 issues"，本提交实际
  改动 Dart 文件 **12 个**（lib 6 + test 5 + tool 1），"8 个"与 6/7/11/12 均对不上。
  "主导航/IA/背景 3/3"无法对应到任何具体测试/文件，含义不明。环境实测数
  （约 7 s / 5.8 MiB/s、TTFT、795.6 s 编译、1.449 s 训练等）均为环境实测，
  仓库静态无法验证，仅标注非证伪。轻微：`local_trainer.dart` 含大量 dart format
  重排与功能改动混在同一提交，增加审阅噪声。附带发现（非本轮引入）：
  `sidebar_drawer.dart:22` 注释写分组为"动态/灵感/目标/连接/连接器/资料库"，
  与 `muse_ia.dart:124-134` 的实际文案"动态/点子/目标/网络/连接器/资源库"不符，
  注释过期。
- **ad028d2f 真流式与训练切换实测优化——功能通过，文档数字 1 处不自洽 + 轻微残留**：
  增 5 改 14，+737/−59（blob 逐行数，与 Gitee stats 一致）；版本 0.0.43→0.0.44。
  实测接线均真实：`LocalInference.infer()` 改消费引擎 `create()` 真实 chunk
  （`onDelta` 逐片回调，不再等 `complete()` 后模拟输出）、精确上下文预算与聊天
  模板预留（`fitTextToTokenBudget`/`fitTextToExactTokenBudget`，96 token 预留、
  回复至少保留 32 token）、加载失败释放引擎并 fallback 到 512/128、
  `sandboxThreads` 默认改 1、`deep_infer.dart` 的 `defaultThreads` 下限 2→1、
  模型选择弹层改透明底 + `TgaLiquidGlass(radius: 26)`（仍是 `showModalBottomSheet`，
  只是 `backgroundColor` 透明，措辞不准但接线真实）、`markActivated` 只在
  `ok==true` 且 `model_path` 完全一致时回写；新增 4 个 opt-in live 测试默认跳过，
  第 5 个 `model_selector_glass_test.dart` 为普通 widget 测试。
  **数字不自洽**：提交信息称"Flutter 初始全量 589 passed / 2 failed / 2 skipped
  （旧线程断言与当前策略不符），更新策略和断言后最终 592 passed / 4 skipped"——
  仅见 **1 处**旧线程断言（`sandbox_mirror_test.dart:40` 的单测），已核查
  `deep_infer_test`、`linux_vm_test`、`proot_installed_test`、`harness_test`、
  `training_page_test`、`vector_hardware_test`、`gguf_magic_test`、
  `startup_timeline_test`、`freehand_harness_test`、`plugin_kernel_test`、
  `download_hash_test`、`backend_capabilities_test`、`delivery_versions_test`
  均无线程断言，**第 2 个失败项无对应改动，无法定位**；算术亦不自洽：589/2/2 出发，
  新增可运行测试 3 个（local_trainer +2、model_selector_glass +1）、新增跳过测试
  4 个，2 个失败修复后应为 **594 passed / 6 skipped / 0 failed**，宣称 592/4 少
  2 passed、少 2 skipped，任何一致的解读都得不到 592/4。"12 个 concise 流式事件
  拼接与最终回复完全一致"亦无法从仓库复核（`local_chat_stream_live_test.dart`
  只断言事件数 ≥2 且拼接等于文本，未断言 12）。"flutter analyze No issues found"
  无法静态验证（新增代码引用 llamadart 0.19.0 API，需实跑 analyze 确认；本轮实测
  analyze 0 issues，见 §39.3）。**轻微残留 A-1**：`local_inference.dart`
  加载失败后 `_lastLoadMs`/`_lastLoadProfile` 未清零（见 §39.4）。
- **801e37a4 3D 吉祥物品牌资产重渲染——资产与接线通过，宣称 2 处存疑 + 3 资产未引用
  + 文档过期**：改 11 文件（0 增 0 删），+10/−9；6 个品牌图全部内容替换
  （blob 全变），合计 143,892 → 134,864 字节（净 −9,028）。6 张新图逐个验证：
  magic 全部正确（RIFF/WEBP），尺寸与宣称一致（avatar 512×512、fullbody
  1024×1536、其余 1024×1024），目视确为新渲染的 3D 风格角色（黑西装、鹿耳、
  灰色几何鹿角），新 fullbody 首次出现完整双腿与皮鞋；pubspec 为目录级声明
  （`frontend/pubspec.yaml:65` 的 `- assets/brand/`），全部新资产均在声明覆盖内；
  引用处路径、文件名、大小写与树中文件名逐字一致，无拼写错误。
  **存疑 1**："从飞书下载 GLB（97MB、115 万顶点）"无法验证——仓库新旧树均无任何
  `.glb`/`.gltf` 文件，全仓 Dart/YAML 文本中"GLB"仅出现 1 次
  （`tga_deer_pet.dart:227` 注释）；97MB、115 万顶点两个数字在仓库内无任何可核对
  的来源，无法证实也无法证伪。**存疑 2**："离屏渲染 5 角度"与交付物不符——6 张新图
  目视仅 **1 个正面角度 × 2 种取景**（全身正面、头像正面）× 不同背景，无侧面、
  背面、四分之三等角度；仓库内无任何 GLB 渲染脚本（`scripts/gen_brand_assets.py`
  未改动，仍是旧 2D 鹿标派生脚本），**本次渲染不可复现、不可审计**。
  **未引用资产 3 个，合计 57,356 字节**：`tga_mascot_avatar_white.webp`（7,878）、
  `tga_mascot_dark.webp`（14,080）、`tga_mascot_fullbody.webp`（35,398）；因 pubspec
  为目录级声明，这 3 个文件会被打进应用包。另：`frontend/assets/logo/tangram_deer_192.png`
  在本提交后零引用（此前唯一引用是 `tga_profile_page.dart` 的旧头像，已被替换），
  仍由 `assets/logo/` 目录声明覆盖，随包发布。**文档过期**：`docs/ui-reference/design-tokens.md`
  §10.13（:371–387）仍称 Muse 资产"已入 `assets/muse/` 备用"（该目录不存在、pubspec
  也无此声明）；§10.14（:389–409）仍称资产"均由用户原图本地处理，非 AI 生成"
  且"现有全身图是原素材（到腰部）的竖版构图，未伪造不存在的身体部分"——新 fullbody
  已是完整全身（双腿+皮鞋），且来源已改为 GLB 渲染，该"诚实边界"注释已被新图证伪，
  须更新。`home_screen.dart:626` 顶栏头像回退图内边距由 `size * 0.17` 改为
  `size * 0.06`（头像显示更大），无说明，视为 cosmo 有意的视觉调整，不动。
  `tga_calls_page.dart:612` 语音通话空态无条件使用白底 `tga_mascot_white.webp`，
  深色模式下不切换，与 `empty_chat_state.dart:87-88` 按主题切换不一致——既有问题，
  非本提交引入，留待以后轮次。

### 39.2 D-1 已由 cosmo 在 9576db62 重写解决，round42 定稿修法作废

- **结论**：`frontend/tool/card_perf_guard.dart` 已由 cosmo 在 9576db62 整个背景断言段
  重写（61 行 → 84 行，blob `23d6399e…` → `c9b91545…`）；9576db62 是三提交中唯一
  动过它的提交，ad028d2f 与 801e37a4 均未动。**round42 定稿修法（§38.4）已作废，
  切勿照旧行号实施**：新文件 `:34` 是 boxShadow 断言、`:44` 是
  `final backdrop = …`、`:48` 是 `);`，按旧行号（删 :34-42＋:48＋:44 的 `LgSurface`）
  删会直接毁掉一个已通过的脚本。旧文件逐行核对无误（:34-42 确为 `TgaGlassBackdrop`
  断言块、:44 注释确含 `LgSurface`、:48 确为 `'lib/design/liquid_glass.dart',`），
  但针对的是已不存在的旧文件。
- **重写内容对照**：旧 `:34-42` 读 `lib/design/tga_glass.dart` 定位 `TgaGlassBackdrop`
  段，断言无 ColorFiltered、有 `Image(`+`imageProvider`、有 `errorBuilder`；新
  `:36-56` 改读 `lib/design/tga_background_layer.dart` 的 `TgaBackgroundLayer`→
  `_AuraPainter` 段，断言无 ColorFiltered、有 RepaintBoundary+CustomPaint、有
  `store.enabled`+`store.intensity`；另 `:57-62` 新增 `_AuraPainter` 的
  `intensity == null`＋`shouldRepaint` 断言。旧 `:44` 注释"运行时 BackdropFilter
  仅允许少数顶层大面板：TgaLiquidGlass/LgSurface/输入框。"→ 新 `:64` 注释为
  "玻璃容器、输入框、抽屉。"（`LgSurface` 已无）；旧 `:48` 的 `liquid_glass.dart`
  条目已删，files 列表 `:65-70` 改为 `tga_design.dart`、`tga_glass.dart`、
  `composer_v2.dart`、**新增 `lib/flai/flows/sidebar/screens/sidebar_drawer.dart`**。
  新文件全文无 `liquid_glass`、无 `LgSurface`、无 `TgaGlassBackdrop`。
- **语义已变，不是等价替换**：cosmo 的重写删掉了旧的 `Image(`＋`imageProvider`
  背景图断言和 `errorBuilder` 兜底断言，改为 `_AuraPainter` 的绘制跳过／重绘断言——
  背景图兜底不再受此脚本覆盖。
- **runtimeBlur = 3，已顶格，零余量**：逐文件复算（`stripComments` 后计
  `BackdropFilter(`，注释行已剔除）：`tga_design.dart` 0、`tga_glass.dart` 1（:171）、
  `composer_v2.dart` 1（:474）、`sidebar_drawer.dart` 1（:278），合计 **3 ≤ 3，通过**。
  round42 预计的 2（tga_glass + composer_v2）是按旧 files 列表算的；cosmo 重写时把
  `sidebar_drawer.dart` 加进列表，多出 1。**后续任何人在这 4 个文件里再加一个
  `BackdropFilter(`，守卫立即变红。**
- **实跑验证（本轮）**：`dart tool/card_perf_guard.dart`（CWD 须为 `frontend/`，脚本
  只 import `dart:io`，直接跑文件；`dart run` 会触发 llamadart build hook，因 arm64
  .so 与 x64 宿主不匹配而失败，见 §39.5），退出码 **0**，stdout 恰为
  `✅ 性能守卫 10 项通过：TgaCard 零离屏合成 + 背景层无全屏矩阵 + 运行时模糊仅 3 处`。
  10 个 `ok()` 全部通过。CI 引用核查：4 个 workflow（`auto-merge-branches.yml`、
  `build-all.yml`、`build-apk.yml`、`sync-gitee.yml`）与 `scripts/build_frontend.sh`
  均不引用此脚本；全树 874 条路径中含 `card_perf_guard` 的只有其自身——仍是潜伏
  缺陷（现已修复），从不是 CI 阻断。
- **§38.4 两句过时表述更正**：（1）"修后 `runtimeBlur` 计数为 2"已过时，实为 **3**；
  （2）"末尾 print 文案'背景层无全屏矩阵'修后不再被断言覆盖"已过时——新文件 `:45-48`
  仍断言背景层无 ColorFiltered，print 文案仍有断言覆盖。（3）§38.4 的 D-1 定稿修法
  全文作废（见上）。另：**§38 行号更正**：§38 实际在 `:2910` 起（非 round42 记录的
  `:2909`；:2909 为插入的空行，文件字节未变，系 round42 计数偏差）；§38.4 在
  `:3062`，§38.5 在 `:3082`，§38 末行在 `:3095`。§37.4 末尾（:2908）
  "TgaKernelPage / TgaSuperAgentPage 未删改"一句仍在原位，现已过时，以 §38.1 为准。

### 39.3 D-5：设置页关于头像缺 errorBuilder 兜底（本轮修复）

- **缺陷**：801e37a4 统一换新的 5 处头像中，其余 4 处均有 `errorBuilder` 兜底
  （`home_screen.dart:651`、`tga_persona_page.dart:347,360`、
  `tga_profile_page.dart:106`、`tga_deer_pet.dart:234`），唯独
  `frontend/lib/ui/pages/tga_settings_page.dart` 的关于页头像（:511-514）没有——
  全文件 grep `errorBuilder` 为 0 处。资产缺失/损坏时此处显示 Flutter 红叉错误占位，
  而其余 4 处均优雅回退。同文件 `:503` 注释仍称"黑色鹿标"，所指已是 3D 吉祥物头像，
  措辞过期（D7 的一部分，与 D-5 同文件、同缺陷簇，一并修）。
- **修法**（pre-image 801e37a4，行号以新基线树为准，实施前逐行复核）：
  `:503` 注释"黑色鹿标在深主题下也需浅底衬托（与赞助码白底同理）。"→
  "3D 吉祥物头像在深主题下也需浅底衬托（与赞助码白底同理）。"；`:511-514` 的
  `Image.asset('assets/brand/tga_mascot_avatar.webp', fit: BoxFit.contain)` 加
  `errorBuilder: (_, __, ___) => Icon(Icons.pets_rounded, size: 62, color: Tga.primary)`，
  注释"资源缺失时回退到矢量鹿角图标，绝不显示红叉。"。兜底款式与
  `tga_deer_pet.dart:234` 同款（`Icons.pets_rounded` + 注释措辞一致）；尺寸 62 =
  容器 88 − 两侧 padding 13×2，与现有布局一致；`Tga.primary` 在同一文件 `:506`
  已使用，`Icons.*` 在同一文件多处使用，无新 import、无新符号。**不改其余 4 处头像**
  （已有兜底，无缺陷）；不把 D7 其余 3 处"鹿标"注释
  （`tga_persona_page.dart:274,316,324,346`）捎进本轮（跨文件，超切片）。
- **验证**：`flutter analyze` 0 issues（见 §39.5）；读码核对：`:503` 注释已改、
  `:511-518` 为带 `errorBuilder` 的 `Image.asset`，其余行未动；全量回归与基线逐项
  持平（见 §39.5）。无任何测试引用 `tga_settings_page.dart`（`frontend/test/` 全文
  grep 0 处），改动不触后端、不触路由（GoRoute 仍 4 个）、不触品牌资产文件本身。
  未写 Dart VM 断言脚本：该文件是 Flutter widget 文件（含 `flutter/material.dart`
  等 import），纯 Dart VM 无法加载，未写假断言。**手动验证本机做不了**：真机上临时改名
  `tga_mascot_avatar.webp` 后打开设置页关于区，确认显示鹿角图标而非红叉——需真机环境，
  未手动验证（见 §39.6）。

### 39.4 A-1（轻微残留，下轮首选候选）：local_inference 加载失败后指标未清零

- `frontend/lib/harness/local_inference.dart`：`:283-284` 在 `_attachProjector`
  之前就已写入 `_lastLoadMs`/`_lastLoadProfile`；若投影器初始化失败走 catch 分支
  （:296-310），引擎会被释放、`_engine`/`_loadedPath` 会清零，但
  `_lastLoadMs`/`_lastLoadProfile` 不清除，之后 `metrics`（:155-156）会把一次
  **失败加载**的读数当作最近一次加载指标上报。无任何测试引用这两个字段，修法不触
  远程断言；但失败路径需投影器初始化失败才能触发，本地难以复现验证。本轮不修，
  下轮首选候选。

### 39.5 验证结果（-impl 树实测，基线见 run_2026-12-10_1900_baseline_r43.md）

| 测试 | 本轮实测 | 基线 | 结论 |
|---|---|---|---|
| pytest 全套（树根） | 287 passed / 6 skipped | 287/6 | 持平 |
| `flutter analyze` 全量（frontend） | 0 issues | 0 issues | 持平 |
| conformance 本地版（53 项） | 53 passed / 0 failed | 53/0 | 持平 |
| conformance 远程版（`tests/conformance_0_0_41.mjs`） | 30 passed / 0 failed | 30/0 | 持平 |
| round31 检查脚本（r43 版） | 47 passed / 0 failed | 47/0 | 持平 |
| round32 检查脚本（r43 版） | 38 passed / 0 failed | 38/0 | 持平 |
| VM 回归 sweep（31 脚本，r43 版） | 31 个 rc=0，OVERALL fail=0 | 30/31 | **恢复**：backends 断言翻转后 224/0（见下） |
| 既有 Dart 测试 agent_manager_round11 | 7/7 | 7/7 | 持平 |
| 既有 Dart 测试 approval_gate | 7/7 | 7/7 | 持平 |
| 既有 Dart 测试 pages_approval | 6/6 | 6/6 | 持平 |
| 既有 Dart 测试 skill_recorder_round11 | 16/16 | 16/16 | 持平 |
| 既有 Dart 测试 memory_layers_round10 | 14/0 | 14/0 | 持平 |
| restore 工具脚本（check_restore_tools_round43） | 106/0 | 106/0 | 持平 |
| 被改文件既有测试 routine_schedule | 26/26 | 26/26 | 持平 |
| F-15 守卫脚本 check_r43_cron_step | 17/0 | 17/0 | 持平 |
| card_perf_guard 实跑（`dart tool/card_perf_guard.dart`） | 退出码 0，10 项通过，runtimeBlur 3 | 未实跑（静态模拟 10/10） | **D-1 已解决的实跑证据** |

- **本地-only 前置（不进补丁、不上传）**：backends §6 玻璃引用者断言过期——
  r43 版脚本 `:984` 的期望由 7 翻转为 8（逐文件 grep 核实 8 个引用者：
  empty_chat_state、composer_v2、**model_selector_sheet:5（新增，cosmo 9576db62
  的 tga_glass import）**、doubao_bottom_nav、muse_tab_page、sidebar_drawer、
  home_screen、tga_deer_pet）。翻转后 backends **224/0**、kokoro 56 assertions
  全过，VM sweep 31/31。只改本地脚本，不进补丁。
- 补丁：2 个文件（`tga_settings_page.dart` + CODE-AUDIT §39），零测试文件；
  全新 scratch 仓库 `git apply --check --index` 通过，应用后 2 文件 blob SHA
  与 -impl 树逐一一致；范围核实：基线树 vs -impl 树恰 2 个补丁文件不同
  （+ 本地-only 脚本改动在工作目录，不在树内；构建缓存除外）。

### 39.6 诚实边界

- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库与 x64 宿主
  不匹配，历史环境问题）；cosmo 的 11 个 Dart 测试 + 新增 5 个测试本机跑不起来，
  未重验（新增 5 个中 model_selector_glass 是唯一非 live 门控的真实 widget 测试，
  本机仍未被实际执行过）。
- D-5 未手动验证：真机上临时改名头像资产后打开设置页关于区，确认显示鹿角图标而非
  红叉——需真机环境，本轮仅 analyze + 读码核对 + 全量回归。
- D-5 未写 Dart VM 断言脚本（Flutter widget 文件无法 VM 加载，未写假断言）。
- `card_perf_guard.dart` 须直接 `dart tool/card_perf_guard.dart` 跑；`dart run`
  会触发 llamadart build hook（arm64 .so 与 x64 宿主不匹配）而失败，与脚本本身无关。
- 新品牌资产只核了文件大小/blob/尺寸/magic 与目视，未在真机 UI 上看过渲染效果；
  GLB 97MB/115 万顶点、"5 角度"、cosmo 的全部环境实测数均无法从仓库核实，仅标注非证伪。
- F-13 的 60 秒成功 TTL 仍未实测（无 AT-SPI），仅读码核对（沿用基线结论）。
- B 档 5 工具本轮绝对不做（仍待 cosmo 改 5 处远程测试断言）；GoRoute 仍 4 个；
  `TgaKernelPage` / `TgaSuperAgentPage` 已被 cosmo 删除（见 §38.1），本轮不恢复。
- 本轮未推送、未建分支/PR、未调 Gitee API 写操作、未碰任何密钥/令牌、未发真实消息、
  未扫码；全程无 429。

## 40. Round44：本地推理加载失败分支补状态清零（A-1）+ cosmo 1 提交审查

### 40.1 cosmo 本轮 1 提交审查结论（只读核查，未改 cosmo 的代码与文档）

- HEAD `e7095a73`（cosmo，2026-12-10 20:31「feat(ui): Muse Tab内容页按Tab分化(仅Library网格)+图标克制单色+空态实测文案, 背景收敛近纯色, 文档纠错」），父提交 `7f1ca7bd`（round43 合并提交）。自上一轮终点起恰 1 个新提交，改 5 文件、0 增 0 删、+175/−101，净 +74 行；树规模不变（874 条目 / 739 blobs）；VERSION 仍 0.0.44。
- **Tab 内容页按 Tab 分化属实**：`muse_tab_page.dart:47` 新增 `grid = tab.group == MuseTabGroup.library`；仅 Library 走 2 列 `SliverGrid`（`childAspectRatio: 1.28` 不变），其余 5 组走新增单列 `_FeatureRow`（`:239–293`，玻璃卡片 + 图标砖 + 标题 + chevron）。无功能入口增减，点击仍走原 `_openNavItem`（`onOpen` 回调未变）；无新增路由，GoRoute 仍 4 个；D-3 接线（`home_screen` `:414`/`:420`）不受影响。
- **图标克制单色属实**：旧 `_FeatureCard` 的六色 `_tints`（`hashCode % 6`）整段删除；新增 `_iconTile`（注释 `:163–164`、函数体 `:165–177`）全站共用同一配色：淡底 `c.brandDimmed` + 图标 `c.brandPrimary`。符号已核对存在：`dsh_tokens.dart:35–36, 88–89`；浅色 `#0064D4` / `#E6F2FF`、深色 `#007FFD` / `#0B2A52`。精确性注记见 N-3（深色强调色是 `#007FFD`，文件头注释 `:15`“唯一的 `#0064D4`”只在浅色成立；单色结论本身不受影响，每主题下只有一个强调色）。
- **空态实测文案部分属实**：`_EmptyHint`（`:294` 起，映射 `:301–313`）按 Tab 分组取词，`tga_strings.dart:220–234` 新增 7 个 `muse.empty.*` 键（三语），调用 `context.t(key, zh:)` 签名合法（key 缺失时回退 `zh`），7 个键仅被 `muse_tab_page.dart` 引用。但“实测”二字只对 2/7 成立：仓库内有出处的仅 `c0f` 暂无连接器 / `2de` 暂无点子（文件头注释 `:16` 自称来自 strings.xml 实测；`design-tokens.md` 全文 grep“暂无”为 0 处，无独立 strings.xml 空态清单）；其余 5 条中文 fallback（暂无动态 / 暂无目标 / 暂无网络 / 暂无资源 / 暂无内容）为按“暂无 + 分组名”模式推断，未逐条实测。机制正确、文案待 cosmo 确认，记入 N-2，不由本轮改动措辞（cosmo 的文案决策）。
- **背景收敛近纯色属实**：`tga_background_layer.dart:66–89` 光晕由 3 团（蓝/青/紫）减为 2 团品牌蓝单色系，alpha 实算减半以上——深色 `0x40/0x32/0x2E`（25%/20%/18%）→ `0x24/0x18`（14%/9%），浅色 `0x38/0x2E/0x30`（22%/18%/19%）→ `0x1A/0x12`（10%/7%）；锚点 3 个（左上/右上/底部）减为 2 个对角（左上/右下），`spreads` 3 → 2；三档强度语义（`strength` 0.55/1.0/1.35）未变。画布底色 `c.bgBase` 本就是 `#FFFCFCFC / #FF050505`（`dsh_tokens.dart:148, 195`；本提交未改画布常量，收敛来自光晕减弱）。注：强烈档 `strength 1.35` 时深色首团 alpha `0x24` → 约 `0x31`（19%），仍低于旧基准 `0x40`。
- **文档纠错 7 处行级修正全部对上**（`docs/ui-compare/README.md`，逐项对照代码与 `design-tokens.md` §10.5/§10.6/§10.7）：画布行（`#FFF5F5F5 / #FF000000` → §10.6 实测浅 `#FFFCFCFC`、深 `#FF050505`；旧值来自 theme 默认值 `design-tokens` `:29`，并非实际画布色）；入口行（`FixedTab` 5 项 → 7 项，补 CONNECTIONS / CONNECTORS；中文名同步为实测中文，与 §10.7 `:272` 及 `muse_ia.dart:124–134` 逐字一致）；形态行（5 个图标 → 7 个）；尺寸行（glyph 24、侧轨槽高 52、轨宽 56，与 §10.5 `:245–247` 及 `DshMuse.navGlyph = 24` 一致；旧“23dp 图标”“44dp 选中圆”在旧文件 grep 为 0 处，无依据）；选中态行（filled 图标 alpha 1.0 / outline alpha 0.7，强调色 `#0064D4`，与底栏代码 `:90–95` 及 `navUnselectedAlpha = 0.7` 一致）；宽度行（“约 86% 屏宽” → “`屏宽-56` clamp 到 272–340dp”，与 `sidebar_drawer.dart:267–268` 逐字一致）；底部导航行（移动端为高 64、radius 32 的玻璃胶囊，不画实心选中圆；52 是宽屏 AuraTabRail 槽高）。
- 附带：`tga_strings.dart` 另有 2 处纯格式压行（`home.inputHint`、`sidebar.group.connectors` 由多行压为单行，文案未变）；`muse_tab_page.dart` 页头删掉自创分组描述（`_descriptions` 6 条）与“N 项功能”计数——旧描述确为自创（Muse 内容页无此类文案），删得对。
- 其余核查：5 个改动文件的 diff 内无 TODO / FIXME / placeholder / 硬编码假数据；`_FeatureRow` 与 `_FeatureCard` 均渲染 `museGroupOf` 归类的真实入口；`doubao_bottom_nav.dart` 除头注释外代码未动（diff +2/−1 全为注释行：Tab 中文名改实测中文）；提交信息为单行标题，无 body、无测试数宣称、无“flutter analyze No issues found”宣称——无数字可核对，亦无数字失实。
- 基线首次完全干净（见 §40.6）：VM sweep 31/31（backends 断言期望已翻转为 8，224/0 全过）、pytest 287/6、flutter analyze 0 issues、conformance 本地 53/0 与远程 30/0、round31 47/0、round32 38/0、restore 106/0、既有 Dart 测试全数持平；`card_perf_guard` 首次实跑通过（退出码 0、10 项、runtimeBlur=3，已顶格，零余量）。

### 40.2 A-1：加载失败后 `_lastLoadMs` / `_lastLoadProfile` 未清零（潜伏时序隐患）

- 缺陷（`frontend/lib/harness/local_inference.dart`，643 行，e7095a73 未动此文件）：`:142–143` 声明 `_lastLoadMs` / `_lastLoadProfile`；`:155–156` `metrics` 上报；`:283–284` 在 `_attachProjector` 之前写入（`_lastLoadMs = loadWatch.elapsedMilliseconds`；`_lastLoadProfile` = context_size / batch_size / threads / gpu_layers / flash_attention / kv_cache）；`:292` 挂投影器；catch 分支 `:294–308` 只清 `_engine` / `_loadedPath`。顺序错误本身真实存在：指标在挂投影器之前写入，失败分支不清指标——一次失败加载的读数会被 `metrics` 当作最近一次加载指标上报。
- **r43 触发条件更正（本轮最重要的新事实，r43 的说法作废）**：r43 称“失败路径需投影器初始化失败才能触发”——不成立。`_attachProjector`（`:370–389`）内部 `try/catch` 包住全部逻辑（`listSync`、`loadMultimodalProjector`、`.timeout` 全在 `try` 内），投影器不兼容 / 超时一律静默退回文本推理，**永不抛错**；投影器失败到不了 `:294` 的 catch。`tryProfile` 的 try（`:259–293`）内，在 `:284` 写入之后没有任何可抛错的语句（`DeepInferPlanner` 构造器为纯字段初始化，`deep_infer.dart:132–139`；`defaultThreads()` 自带 `try/catch` 兜底，`PrefixTracker` / `SpeculativeTracker` 构造器无 throw/assert；`_attachProjector` 不抛；`return true` 不抛）。唯一现实抛错点是 `LlamaEngine.load`（`:260–278`，含 `.timeout`），发生在 `:283` 写入**之前**——该路径下字段保留的是上一次成功加载的记录（或 null），属于“最近一次成功加载”语义，不是缺陷。`load()` 有 `_loading` 守卫（`:172` 拒并发、`:185` 置位、`:334` finally 复位），无并发交错写入的可能；全仓 grep 确认两字段的写入点只有 `:283–284` 一处。
- 结论：当前代码下，失败加载读数残留的状态**不可达**。A-1 由“轻微真实缺陷”降级为“潜伏时序隐患”：顺序错误真实，但触发路径当前不存在。修法不变——补全失败分支的状态清理，属于真实缺陷修复而非文档工作；只是验证强度降级（无可执行复现），**以后轮次不得再以“投影器初始化失败”作为复现路径**。
- 行号更正：r43 写的 catch 分支 `:296–310` 有 2 行偏差，实际为 `:294–308`。
- 修法（本轮实施，唯一源码改动）：`:302–305` 的 `identical(_engine, engine)` 块内加 2 行清零 + 注释（改后 `:302–309`，**+4/−0**——注释占 2 行，切片预估的 +3/−0 低估 1 行，以实测 diff 为准）：
  ```dart
  if (identical(_engine, engine)) {
    _engine = null;
    _loadedPath = null;
    // 本次加载在投影器挂载前已写入加载读数：失败时一并清零，
    // 否则 metrics 会把一次失败加载当作最近一次加载指标上报。
    _lastLoadMs = null;
    _lastLoadProfile = null;
  }
  ```
  清零放在同一个 `identical` 守卫内：字段是本次加载尝试写入的，只有确认当前引擎就是本次尝试的引擎时才清——与 `_engine` / `_loadedPath` 的清理条件完全一致，不扩大清理范围，不改“最近一次成功加载”的语义。
- **不改**：`_attachProjector` 的吞错行为（静默退回文本推理是 cosmo 的既定设计，注释写明“由调用方按 hasProjector 判断能否收图”）；外层 catch（`:328–333`，`load()` 的外层 try，同样只清 `_engine` / `_loadedPath`——它触发时本次调用未成功写过字段，清掉会把“最近一次成功加载”语义改成“最近一次加载尝试”，是语义变更，超出本缺陷范围）；`dispose()`（`:630–642`，清 `_engine` / `_loadedPath` / `_projectorPath`，不清 metrics 字段——dispose 是主动卸载，保留最后一次加载读数符合 `metrics` 注释“最近一次加载/请求的真实资源读数”）。
- 验证：`flutter analyze` 0 issues（改动仅为 2 行赋值 + 1 条 2 行注释，无新 import、无新符号）；读码核对 `:302–309` 的 `identical` 块内含 `_lastLoadMs = null;` 与 `_lastLoadProfile = null;`，其余行未动（尤其外层 catch 与 `dispose()` 未动）；全量回归与 round44 基线数字逐项持平（见实施记录 `run_2026-12-11_0500_impl_r44.md` §4）；无任何测试引用这两个字段（`frontend/test/` 全文 grep 为 0 处；`local_inference_live_test.dart` 仅在 `:58` 打印 `inference.metrics`，不断言 `last_load_ms` / `last_load_profile`）。远程 breakage 零：改动在失败分支内加 2 行赋值，成功路径（`return true`）与 `metrics` 的 key 集合均未变；不触后端、不触路由、不触品牌资产、不新增操作页面。
- **未写 Dart VM 断言脚本**：`local_inference.dart` 本身无 `flutter` import，但经 `store.dart` 传递 import `package:path_provider/path_provider.dart`（Flutter 插件，`store.dart:12`），且直接 import `package:llamadart`（FFI 原生库，arm64 `.so` 与 x64 宿主不匹配，`flutter test` 跑不起来的同一根因）；纯 Dart VM 无法加载此文件，未写假断言。
- 手动验证本机做不了（见 §40.6）：真机上放一个带 mmproj 的模型目录并注入投影器加载失败，确认 `metrics` 不再含失败加载的 `last_load_ms` / `last_load_profile`——需真机 + 真实模型 + 注入手段；且因触发条件更正，该验证的前提是先让 `_attachProjector` 可抛错（或在其后加可抛错调用），否则验证本身无意义。

### 40.3 D3/D4/D6/D7/D8/D9 沿用注记（cosmo 新提交未动相关文件，状态未变）

- **D3**：3 个未引用品牌资产（`tga_mascot_avatar_white.webp` 7,878 字节、`tga_mascot_dark.webp` 14,080 字节、`tga_mascot_fullbody.webp` 35,398 字节，合计 57,356 字节）仍零引用（`frontend/lib` + `frontend/test` 全文 grep 文件名为 0 处）；无自然落点，不发明 UI：cosmo 未给它们指定槽位，硬接线等于替他做 UI 决策。去留由 cosmo 定（接入或删除）。
- **D4**：`design-tokens.md` §10.13（`:371–387`）仍称 Muse 资产“已入 `assets/muse/` 备用”“资产集中在 `frontend/assets/muse/`，pubspec 已声明”（该目录不存在、pubspec 无此声明）；§10.14（`:389–409`）仍称资产“均由用户原图本地处理，非 AI 生成”且“现有全身图是原素材（到腰部）的竖版构图，未伪造不存在的身体部分”——新 fullbody 已是完整全身（双腿+皮鞋）且来源已改为 GLB 渲染，该“诚实边界”仍被证伪。cosmo 未自修；§10.14 的品牌来源表述涉及品牌决策，应由 cosmo 自修或用户定夺，本轮不静默改 cosmo 的文档。
- **D6**：`tangram_deer_192.png`（`frontend/assets/logo/`）仍零引用（`frontend/lib` + `frontend/test` 全文 grep 为 0 处）；推送路径无可靠删文件操作（contents API 写文件有 POST/PUT，删除无已验证路径；分支守卫对删除提交的处理未验证过），且死文件仅随包发布、无运行影响。请 cosmo 在网页端删或下轮再定。
- **D7**：`tga_persona_page.dart` 其余“鹿标”注释仍有 4 处（`:274`、`:316`、`:324`、`:346`——r43 称“3 处”实为 4 行，此处更正计数；其中 `:503` 一处已随 D-5 在 r43 修掉）。纯注释措辞，跨文件，与 A-1 同轮会超切片，留待以后轮次。
- **D8**：`home_screen.dart:626` 仍为 `padding: EdgeInsets.all(size * 0.06)`（原 0.17）；不是缺陷：头像显示更大是 cosmo 有意的视觉调整（与新 3D 头像构图有关），无证据表明是错误。不动，请 cosmo 说明即可。
- **D9**：`tga_calls_page.dart:612` 仍无条件使用白底 `tga_mascot_white.webp`，深色模式下不切换（与 `empty_chat_state.dart:87–88` 按主题切换不一致）。既有问题，非本轮引入；改动涉及主题切换逻辑，需确认深色通话空态的设计意图——用 `transparent` 还是未引用的 `dark`，是品牌/UI 决策，非一处兜底可比。留待以后轮次。

### 40.4 N-1/N-2/N-3 新发现小项

- **N-1**：`_iconTile` 头注释“圆角 14”（`muse_tab_page.dart:163`）与实际 `BorderRadius.circular(DshR.lg)`、`DshR.lg = 16`（`dsh_tokens.dart:451`）不符——半径未变（旧图标砖同样用 `DshR.lg`），纯注释笔误，请 cosmo 顺手改。
- **N-2**：空态 5 条文案“实测”出处待 cosmo 确认（见 §40.1）：5 条中文 fallback（暂无动态 / 暂无目标 / 暂无网络 / 暂无资源 / 暂无内容）是否确为 Muse strings.xml 原文，需 cosmo 用 strings.xml 逐条确认或改写。本轮不替他改文案。
- **N-3**（本轮实施时新发现）：① `muse_tab_page.dart` 文件头注释 `:15`“导航强调色是唯一的 `#0064D4`（§10.6）”只在浅色成立——深色品牌强调色是 `#007FFD`（`dsh_tokens.dart:211`），浅色才是 `#0064D4`（`:165`）；单色结论本身不受影响（每主题下只有一个强调色），请 cosmo 改注释措辞或补“浅色”限定。② 切片报告行号小偏差（实施时复核）：grid 判断实际在 `:47`（切片写 `:46`）；`_iconTile` 注释 `:163–164`、函数体 `:165–177`（切片写 `:163–176` 为注释+函数体起止的混写）。以本节实测行号为准。

### 40.5 行号更正

- §39 实际在 `:3097`（r43 记录的 `:3096` 为空行，标题在 `:3097`；文件字节未变，系 r43 计数偏差）。§40 从 `:3314` 起文末追加（切片写 `:3313`，实测 `:3313` 为空行、标题在 `:3314`，与 §39 同款 1 行偏差）。
- A-1 catch 分支实际为 `:294–308`（r43 写 `:296–310`，有 2 行偏差）。
- D-5 `errorBuilder` 本体在 `tga_settings_page.dart:515–519`（基线已更正；`:511` 是 `Image.asset(` 行）。
- D7 其余“鹿标”注释实为 4 处（见 §40.3），非 r43 的 3 处。
- A-1 改动行数实测 **+4/−0**（2 行清零 + 2 行注释），非切片预估的 +3/−0。

### 40.6 诚实边界

- 基线首次完全干净（2026-12-11 05:00 基线轮）：pytest 287/6、flutter analyze 0 issues、conformance 本地 53/0 与远程 30/0、VM sweep 31/31（backends 224/0，期望已翻转为 8）、round31 47/0、round32 38/0、restore 106/0、既有 Dart 测试 7/7、7/7、6/6、16/16、14/0、routine_schedule 26/26、F-15 守卫 17/0；cosmo 的 16 个 Dart 测试本机仍跑不起来（plain dart rc=254，`dart:ui` 不可用；flutter test rc=1，llamadart arm64 `.so` 与 x64 宿主不匹配，环境限制，非源码失败）。
- 本轮全量回归与基线数字逐项持平（见实施记录 `run_2026-12-11_0500_impl_r44.md` §4）；`card_perf_guard` 本轮不需重跑（未动相关文件；基线已实跑通过，退出码 0、10 项、runtimeBlur=3，已顶格，零余量——下轮若再有新增 `BackdropFilter` 即超限）。
- Dart 未编译、未真机运行；`flutter test` 未跑（llamadart arm64 原生库与 x64 宿主不匹配，历史环境问题）；cosmo 的 16 个 Dart 测试本机跑不起来，未重验（新增 5 个中 `model_selector_glass` 是唯一非 live 门控的真实 widget 测试，本机仍未被实际执行过）。
- A-1 未手动验证：需真机 + 真实模型 + 注入手段，且前提是先让 `_attachProjector` 可抛错（见 §40.2）；A-1 无可执行复现（当前代码下残留状态不可达），本轮只做静态验证（analyze + 读码 + 全量回归）。
- A-1 未写 Dart VM 断言脚本（见 §40.2：经 `path_provider` 的 Flutter 插件依赖 + llamadart FFI，纯 Dart VM 无法加载此文件，未写假断言）。
- cosmo 的全部环境实测数（§10.6 等引用的 APK 侧数据、“空态实测文案” 5/7 条）均无法从仓库静态验证，仅标注非证伪；新品牌资产与新 Tab 分化 UI 只核了代码与文件，未在真机 UI 上看过渲染效果。
- F-13 的 60 秒成功 TTL 仍未实测（无 AT-SPI），仅读码核对（沿用基线结论）。
- B 档 5 工具本轮绝对不做（仍待 cosmo 改 5 处远程测试断言）；GoRoute 仍 4 个；`TgaKernelPage` / `TgaSuperAgentPage` 已被 cosmo 删除（见 §38.1），本轮不恢复。
- 本轮未推送、未建分支/PR、未调 Gitee API 写操作、未碰任何密钥/令牌、未发真实消息、未扫码；全程无 429。
- 补丁：2 个文件（`local_inference.dart` + CODE-AUDIT §40），零测试文件；全新 scratch 仓库 `git apply --check --index` 通过，应用后 2 文件 blob SHA 与 -impl 树逐一一致；范围核实：基线树 vs -impl 树恰 2 个补丁文件不同（构建缓存除外）。上传顺序建议：先传 CODE-AUDIT（§40），再传 `local_inference.dart`。

## 41. Round45：桌面运行库缓存就绪判定修复（P-1）+ 4 提交审查

### 41.1 本轮 4 提交审查结论（只读核查，未改 cosmo / Codex 的代码与文档）

- HEAD `6efd3bcc`（cosmo，2026-12-11 18:48「修复推理裁剪并增强沙箱」），自上一轮终点 `7b609c6e`（round44 合并提交）起恰 4 个新提交：`04f43ee0`（Codex「优化鹿灵桌宠、液态玻璃与本地推理」，30 文件 +590/−288）、`a3e489ea`（cosmo「强化沙箱计量并完善大屏无障碍」，14 文件 +550/−84，VERSION→0.0.45）、`47a8ca38`（cosmo「fix(ci): APK补v1(JAR)签名」，4 文件 +48/−13）、`6efd3bcc`（17 文件 +736/−93，VERSION→0.0.46）。合计 +1924/−478，added 8 / removed 0 / modified 43，树 739→747 blobs；4 条提交消息均仅标题一行，无正文、无测试数宣称；数字宣称只出现在 `docs/sandbox-benchmark.md` 追加章节（环境实测，本机无法独立复核，见 §41.6）。被删文件 0 个；`liquid_glass` / `LgSurface` 引用 0 处；lib 内相对 import 527 条、悬空 0。
- **04f43ee0 鹿灵桌宠属实**（`tga_deer_pet.dart` +132/−177）：删常驻 idle 动画与 `_Zzz` 循环（改静态 bedtime 图标）、点击轻跃改单次 hop 且遵循减少动态效果、长按菜单经 `navigatorKey` 的 overlay context 打开（修全局浮层在 Navigator 之外 `showModalBottomSheet` 的 context 问题）、新增「停靠到最近的屏幕边缘」、菜单打开期间隐藏桌宠防重复长按（`_menuOpen` + finally 复位）、气泡按可用空间选上下方向并限高滚动、窄屏宽度 clamp、`onPanCancel` 补 `_dragging` 复位、安全区计入键盘 `viewInsets`。读码未发现逻辑错误；附带修掉旧注释乱码。
- **04f43ee0 液态玻璃属实**（`composer_v2.dart` +15/−4）：输入框 BackdropFilter 接入 BackgroundStore——`enabled` 随开关与高对比度、blur/saturation 随强度档、底色 alpha 按 darkness 计算；标准档 alpha 浅色 0.34+0.50×0.42=0.55、深色 0.03+0.10×0.42≈0.07，与旧固定值一致，blurSigma 标准档由旧固定 18 变为 26（强度档表既有值，属有意的玻璃加强）。runtimeBlur 仍 3 处（tga_glass / composer_v2 / sidebar_drawer 各 1），未新增 BackdropFilter，card_perf_guard 顶格通过（基线实跑退出码 0、10 项）。文案注记：设置页与桌宠提示改为描述输入框通透度，基本属实，但强度档同时影响背景光晕（`tga_background_layer.dart` strength 0.55/1.0/1.35），文案未提，属不完整而非不实。
- **04f43ee0 本地推理属实**：`deep_infer.py` 线程数改读 CPU affinity + `OMP_NUM_THREADS` 预算、单核允许 1 线程（旧下限 2）；`local_llm.py` 空路径先判后 abspath（旧代码 `os.path.abspath('')` 返回 cwd、`if not path` 永假——真缺陷修复）、`load()` 全程持 `_gen_lock`、`dispose()` 改持双锁走 `_release_model_locked`（锁序 gen→lock 与 generate/stream/_model_obj 一致，未见死锁环；stream 生成器持 `_gen_lock` 跨 yield 为既有行为，dispose 会等到流耗尽/关闭）、`_int` 补 OverflowError。`deep_infer.dart` `defaultThreads({availableCores})` 可注入便于测试；`proot_sandbox.dart` `sandboxThreads` 对非法覆盖值（0/负/非数字/超 int32）回退 '1'，不再把垃圾值透传给 OpenMP。
- **04f43ee0 路径正确性一批属实**：`artifacts.dart` 用 `path.relative`+分段拼 '/' 替代 substring 截断、`.browser-profiles` 检查改分段 contains 且 Windows 大小写不敏感；`delivery_versions.dart` 用 `path.isWithin` 替代前缀字符串比较；`embedded_backend.dart` Windows shell 改 `cmd /d /c raw` + `workingDirectory`（不再把 cwd 拼进命令串，含空格/引号路径更安全，/d 禁 AutoRun）；模型 activate 改精确路径匹配优先于 tag/name 匹配。观察项：`workingDirectory` 不存在时 `Process.start` 抛错，旧 `cd /d` 是 shell 内失败，调用方 cwd 来源未逐一核。
- **04f43ee0 桌面运行库方向正确但有缺陷**：新增 `scripts/prepare_desktop_runtime.py`（+70）、pubspec `llamadart_native_path` 改到 `tool/native/llamadart/v0.9.0`、.gitignore 忽略 windows-*/linux-*/.prepare-*、`build_frontend.sh` 桌面平台先跑 prepare；下载锁定 tag、SHA-256 校验后才 `extractall(filter="data")`。缓存就绪判定三处缺陷即本轮切片 P-1，见 §41.2。README 沙箱描述改「Android 新安装默认 PRoot + Ubuntu 24.04 base，已有 Alpine 保留 apk」与 `proot_sandbox.dart` 既有代码一致，是文档纠错；但 `README.md:7` 版本仍写 0.0.41（陈旧 prose，本提交未改）。
- **a3e489ea 沙箱计量属实**（`proot_sandbox.dart` +138/−4）：新增 `SandboxProcessResources`（每 100ms 汇总根进程及 /proc 子孙 VmRSS，返回 peak/samples/scope）与 `SandboxProcessTree`（/proc stat 解析 ppid，正确处理 comm 含空格/右括号——取最后一个 ')' 之后字段；killTree 先收集后统一 SIGKILL）；`run()` 超时改杀整棵树、固定 `exit_code=124`+`timed_out=true`、残留结束 marker 不再覆盖超时判定。文档口径诚实（采样峰值非 wait4 maxrss、可能为 0 不得解释为零内存、RSS 求和非 PSS 共享页重复计入，benchmark 章节均写明）。
- **a3e489ea 弱点（注记，不在本轮修）**：① `descendants()` 是「反复全表扫描至不变」的 O(深度×进程数)，且 `_sample()` 每 100ms 在 UI isolate 同步 listSync+逐进程读 stat/status——进程多的桌面 Linux 上是周期性同步 IO；② `stop()` 在进程退出后补采一次，samples 计数含这次空采样（peak 不受影响）；③ killTree 收集与 kill 之间有 PID 复用竞态窗口（极小）；④ 双 fork 脱离父子链的守护进程不在树内（文档已按「父子关系」如实限定）。
- **a3e489ea apk 缓存与 learning_rate 属实**：`apk update/cache download/add` 三步带 `--cache-dir /workspace/cache/apk`，update 与 download 失败 `|| true` 不阻断 add（代码内 add 未带 `--no-network`，benchmark 的离线实测是手动命令，有网时仍可能刷新，行为不算错）。`train_sft` 的 learning_rate 经 embedded_backend `_asDouble(p['learning_rate'], 0.0001)` 传入 LocalTrainer 并校验 `(0, 0.1]`（NaN/无穷拒绝），不再写死 1e-4；校验在 GGUF magic 检查之后、下载/安装之前，benchmark「在下载和安装前直接拒绝」属实；报告新增 `learning_rate`/`sampled_peak_rss_kib`/`rss_source`/`timed_out`，exact 与 sampled 严格分开、不冒充。
- **a3e489ea 大屏无障碍属实**（`muse_tab_page.dart` +108/−68）：Library 网格由固定 childAspectRatio 改为按真实标题文案+文字缩放+可用宽度用 TextPainter 计算 mainAxisExtent（公式 84+painter.height+2，与 `_FeatureCard` 实际布局核对一致；文本宽 cardWidth−48 与卡内 padding 28+chevron 16+间距 4 精确对齐）、菜单按钮补 Semantics label「打开侧栏」+ ValueKey、功能项补 ValueKey。小浪费：非 Library 的 5 个 Tab 也跑一遍 TextPainter 循环算 gridHeight（结果不用），items 数量小、影响可忽略。N-1 / N-3 本提交均未修（见 §41.4）。
- **47a8ca38 APK v1 签名只读码、未执行**：build-all.yml / build-apk.yml 在校验前用同一把发布密钥 `apksigner sign --v1/v2/v3-signing-enabled true` 重签，再强校验三签均为 true + zipalign -c；keystore 路径与两 workflow 中还原位置对齐，alias `tangram` 与 keystore.properties 一致，密码经 `env:` 引用 secrets、未落盘未回显；build-all 把校验过的 APK 路径写入 GITHUB_ENV、Collect 优先用它，消除「校验 A、发布 B」漂移。build.gradle.kts 与 build_frontend.sh 注释同步说明 AGP 9 下 enableV1Signing 为 no-op、v1 由 CI 补齐——三处口径一致。未验证项：重签后 zipalign 对齐是否保持（CI 内 `zipalign -c` 会当场暴露，属自校验设计）；「国产 ROM/Edge 侧载只认 v1」的环境宣称无法从仓库静态验证；本机未跑 CI、未签名。
- **6efd3bcc 推理裁剪断链修复属实**（`local_inference.dart` +124/−46）：旧代码算了 `safeUser` 却把原始 `text` 发给引擎——真缺陷。现抽出 `prepareLocalPrompt`（预算：responseReserve/templateReserve 随小上下文收缩、user 占 prompt 预算 1/3 保尾、system 保头、历史段保尾且 marker token 计入预算）与 `buildLocalChatMessages`，plan 与 messages 共用 prepared 结果，metrics 新增 system_trimmed/user_trimmed。Round44 A-1 清零行仍在 `:414–415`（写入点现 `:390–391`），与本提交无冲突覆盖。弱点（注记）：极小预算时 systemBudget 可为 0，历史分支仍拼出只剩 marker 的 system，超出预算且无内容；128 ctx 常规路径不受影响（其测试断言 used≤budget，公式复算成立）。
- **6efd3bcc 下载取消与完整性属实**（`downloader.dart` +103/−15）：cancel 强制关闭该任务全部 HttpClient、迟到响应不能把 cancelled 改回 done、合并/校验各阶段 `_throwIfCancelled`、取消或长度不符不保留完整目标、终态写 finishedAt、启动建 downloads/、分片必须精确区间长度（超长删重下）、expectedBytes 不再误当 Range 能力。残留弱点（注记）：① 服务器 HEAD 宣称 accept-ranges 但 GET 忽略 Range 返回 200 全文时，分片写入全文→长度必不符→重试 4 次每次重下全文后失败（旧代码合并出损坏文件，现改为诚实失败，但仍不可用；修法需流式切片，请 cosmo 跟进或在能跑 flutter test 的环境做）；② HEAD 探测阶段 client 未注册、job 未入表，探测期（≤15s）无法取消；③ 单流 206/未知总长时截断仍可能被接受（既有行为）。
- **6efd3bcc 可移植 CPU 后端属实**（`local_trainer.dart` + `proot_sandbox.dart`）：GGML_NATIVE=OFF + BACKEND_DL + CPU_ALL_VARIANTS、toolchainRevision `cpu-dispatch-r1` 写进 BUILD_INFO 两字段、trainerInstalled 严格校验 commit+revision（旧单字段不再就绪）、后端 .so 同时复制到 tools/ 与 tools/lib/ 且无后端时脚本失败、ccache 持久化到 /workspace/cache/ccache（无 ccache 走原路径），方向与 SIGILL 根因对齐。弱点（注记）：未来再升 revision 时 tools/ 下旧 `libggml-cpu-*.so` 不清理，可能被动态后端搜索误载；BUILD_INFO 非 UTF-8 时 readAsStringSync 抛错而非返回未就绪（概率极低）。附件菜单玻璃（`attachment_menu.dart` +42/−21）为真实 UI 改动、无新页面；tga_glass 引用者 8→9，未新增 BackdropFilter。
- **7 个新增 Dart 测试读码结论**（本机全部跑不起来，plain dart rc=254 / flutter test rc=1，llamadart arm64 与 x64 宿主不匹配）：local_gguf_runtime（opt-in，无 TGA_TEST_GGUF 跳过，断言真实）、muse_tab_accessibility（六 Tab 菜单 key/回调、320px+1.6 倍字体滚动可达无溢出；弱点：feature 为空时回调断言被 `if isNotEmpty` 静默跳过，`library.length==3` 为写死计数属有意锁定）、sandbox_process_tree（/proc fixture 含空格/右括号 comm、递归子孙集合、VmRSS 解析）、attachment_menu_glass（TgaLiquidGlass 存在、文案与点击回调真实）、download_cancel_integrity（本地 HttpServer 慢速流取消、Range 分片合并、截断判失败；写死的 SHA-256 `b057f26f…` 已用 Python 独立复算一致）、sandbox_toolchain_revision（旧单字段判未就绪、两字段判就绪、安装命令含 GGML_NATIVE=OFF/ALL_VARIANTS）、sandbox_toolchain_live（TGA_LIVE=1 opt-in，默认跳过）。改动的既有测试均为配合新行为的真实断言更新；无假断言、无恒真断言。
- **VERSION 两度升版** 0.0.44→0.0.45（a3e489ea）→0.0.46（6efd3bcc），5 锚点全为 0.0.46：`VERSION:1`、`frontend/pubspec.yaml:4`（`0.0.46+1`）、`frontend/lib/app_version.dart:9`、`backend/app/__init__.py:7`、`backend/pyproject.toml:3`；04f43ee0 与 47a8ca38 未升版，与其内容性质相符。`README.md:7` 仍写 0.0.41，陈旧 prose 未变（真源是 VERSION 文件，不在本轮改）。

### 41.2 P-1：`prepare_desktop_runtime.py` 缓存就绪判定三处缺陷

- 缺陷（04f43ee0 新增，70 行）：① `:31` `tempfile.TemporaryDirectory(dir=base, ...)` 假定 `base`（`frontend/tool/native/llamadart/v0.9.0/`）已存在，不存在时直接抛 FileNotFoundError——当前仓库因 android-arm64 被跟踪而恰好存在，清理/稀疏检出后即触发；② target 已存在且非空（旧 digest 缓存）时 `staged.rename(target)` 必抛 `OSError: Directory not empty`，`:55–57` 判定 marker 不符后原样抛出——将来同 TAG 更新 DIGESTS 钉值（或缓存损坏）后每次桌面构建都失败，只能手动删目录；③ `:28` 缓存命中只验 `sha256` marker 文本，`extracted/` 被删或为空仍判定就绪、静默返回，后续构建缺原生库且报错位置远离根因。
- 复现（本地脚本，不进补丁；构造小 tar.gz 并在模块内覆盖 DIGESTS，案例 3 以 monkeypatch 的 urlopen 供归档字节、无联网）：修前 2/5——① base 不存在抛 FileNotFoundError ✔、② 旧 digest target 抛 `OSError: [Errno 39] Directory not empty` ✔、③ marker 对但 extracted 已删时静默返回、extracted 未恢复 ✔；④ 正常缓存命中与 ⑤ digest 不符 archive 抛 ValueError 且不破坏既有就绪缓存，修前即通过（对照组）。
- 修法（本轮实施，唯一源码改动，**+17/−4**）：新增 `_is_ready(target, digest)`（marker 文本相符且 `extracted/` 存在且非空）；缓存命中改 `if archive is None and _is_ready(target, digest): return`；建临时目录前 `base.mkdir(parents=True, exist_ok=True)`；rename 冲突时若 `_is_ready(target, digest)`（并发 prepare 已先完成）直接返回，否则 `shutil.rmtree(target)` 后重试 rename（stale/损坏缓存被新校验产物替换；权限等其它 OSError 时 rmtree 会再次抛错，不掩盖）。不改下载 URL、DIGESTS、SHA-256 校验顺序、`filter="data"` 与 CLI 参数。
- 验证：同一复现脚本修后 **5/5 全过**（① 建目录落位、② 旧缓存被替换且 old.so 不残留、③ extracted 恢复、④ 命中不重下、⑤ 不符仍拒绝且缓存完好）；`python3 -m py_compile` 通过。全仓引用仅 `scripts/build_frontend.sh:91` 与 `README.md:152`，无任何测试文件引用该脚本，CLI 接口不变，远程 breakage 为零；行为变化仅限此前必失败/误判就绪的路径。
- 边界：未真实联网下载 llamadart-native 归档、未在 Windows/Linux 桌面真机构建验证；DIGESTS 四个钉值未独立核对上游（注释称引自 llamadart 0.19.0 native_release_pins.dart，仓库内无此文件）；复现用构造归档与改过的 DIGESTS。本切片为 Python 脚本、无 Dart 面，未写 Dart VM 断言、不写假断言。

### 41.3 本轮验证（基线 vs 实施后，零回归）

- 基线（HEAD `6efd3bcc`）：pytest 289/6、flutter analyze 0 issues、conformance 本地 53/0 与远程 30/0、round31 47/0、round32 38/0、VM sweep 31/31（backends 224/0，tga_glass 引用者期望已翻转 8→9）、既有 Dart 测试 7/7、7/7、6/6、16/16、memory_layers 14/0、restore 106/0（computer_list 断言行号期望已翻转 :472→:473）、routine_schedule 26/26、F-15 守卫 17/0、card_perf_guard 实跑通过（退出码 0、10 项、runtimeBlur=3 顶格）。
- 实施后全量回归（-impl 树，15 节驱动 rc 全为 0）：pytest **289 passed / 6 skipped**、flutter analyze **No issues found!**、conformance 本地 **53/0**、远程 **30/0**、VM sweep **31 脚本全 rc=0、OVERALL fail=0**（backends 224/0、kokoro 56 assertions）、round31 **47/0**、round32 **38/0**、restore **106/0**、Dart 既有 **7/7、7/7、6/6、16/16**、memory_layers **14/0**、routine_schedule **26/26**、F-15 守卫 **17/0**——与基线逐项持平，零回归。card_perf_guard 本轮未重跑（未动相关文件，引用基线实跑结果）。
- 补丁：2 个文件（`prepare_desktop_runtime.py` +17/−4、CODE-AUDIT §41），零测试文件；GoRoute 仍 4 个，无新增操作页面，未碰 TgaKernelPage/TgaSuperAgentPage。上传顺序建议：先传 CODE-AUDIT（§41），再传 `prepare_desktop_runtime.py`。

### 41.4 遗留注记（状态与基线核查一致，本轮均未动）

- **B 档 5 工具仍锁定**：embedded_backend（现 9878 行）中 5 名 grep 均为 0，35 工具在位（`_registerTools` 现 `:4230`）；5 处远程断言内容未变，仅 computer_list 因 04f43ee0 加 path import 行号 `:472→:473`（标题 `:464→:465`），其余 4 处行号/sha 与上轮逐字节相同。仍待 cosmo 改 5 处断言，本轮绝对不做。
- **N-1 / N-3 未修**：`muse_tab_page.dart:203` 注释仍「圆角 14」，实际 `BorderRadius.circular(DshR.lg)` 且 `DshR.lg = 16`（dsh_tokens.dart:451）；`:17` 仍「导航强调色是唯一的 `#0064D4`」（只在浅色成立）。a3e489ea 改了该文件但未改此二注释，注释纠错应由 cosmo 顺手带。
- **runtimeBlur=3 顶格、tga_glass 引用者 9 个**：`BackdropFilter(` 全 lib 仍 3 处（tga_glass、composer_v2、sidebar_drawer 各 1），预算零余量，后续再加一处 card_perf_guard 立即变红；引用者为 empty_chat_state、attachment_menu、composer_v2、model_selector_sheet、doubao_bottom_nav、muse_tab_page、sidebar_drawer、home_screen、tga_deer_pet。attachment_menu 新增 import 未新增 BackdropFilter。
- **A-1 仍在**：round44 清零行在 `local_inference.dart:414–415`，6efd3bcc 改同文件未覆盖；其降级结论（潜伏时序隐患、触发路径当前不可达）不变，见 §40.2。
- **本轮新发现弱点清单**（均记注记、未修，理由见各条）：downloader 服务器忽略 Range 返回 200 时分片必失败（§41.1，修法需流式切片且验证只能靠 flutter test 环境）；prepareLocalPrompt 极小预算只剩历史 marker（触发需 systemBudget≈0，128 ctx 常规路径不受影响）；SandboxProcessTree 每 100ms 全 /proc 同步扫描 O(深度×进程数)；trainer 升 revision 时旧 `libggml-cpu-*.so` 不清理、BUILD_INFO 非 UTF-8 抛错；muse_tab 非 Library 也跑 TextPainter 循环；README:7 版本 0.0.41 陈旧；embedded_backend workingDirectory 不存在时 Process.start 抛错的调用方未逐一核。
- **其余锁定/待拍板项状态未变**：S2/S4/S6（F-02/F-03/F-04）、E1/E2（注：6efd3bcc benchmark 称激活闭环实测 activated:true，但 E1 口径问题本身未见代码改动，不视为已解）、F-06/F-12（注：04f43ee0 让 composer 真正消费 BackgroundStore 强度档，F-12 范围进一步缩小，但仍待定性）、D3/D4/D6/D7/D8/D9、SubAgentRecord、im/audit.py、Pages #1、Rakazo 其余——均按既有拒掉结论排队。F-01～F-15 无翻转；TgaKernelPage/TgaSuperAgentPage 代码引用各 0 处，不删不恢复（删除与用户 2026-11-16 决定的冲突仍待追认，见 §38.1）。

### 41.5 诚实边界

- Dart 未编译、未真机运行；7 个新增 + 16 个既有 cosmo Dart 测试本机跑不起来（plain dart rc=254 / flutter test rc=1，llamadart arm64 与 x64 宿主不匹配），测试真实性为读码结论，未被实际执行。
- 4 提交的环境实测数（sandbox-benchmark 沙箱计量/推理/训练/ccache、Codex 单核 PRoot 回归、CI 签名效果）均未独立复核，仅标注与代码方向一致/不矛盾；本机口径不同（pytest 289/6、Dart 测试跑不起来），无矛盾证据。
- P-1 未真实联网下载上游归档、未桌面真机构建、DIGESTS 钉值未核上游（见 §41.2）；card_perf_guard 本轮未重跑，引用基线结果。
- 本轮未推送、未建分支/PR、未调 Gitee API 写操作、未碰任何密钥/令牌、未发真实消息、未扫码；全程无 429。

## 42. Round46：GGUF 预检判定修复（Q-1）+ 1 提交审查

### 42.1 本轮 1 提交审查结论（只读核查，未改 cosmo 的代码与文档，Q-1 除外）

- HEAD `3c7edfb2`（cosmo，2026-12-12 04:13「识别MTP权重并完善模型预检」），自上一轮终点 `88fc4874`（round45 合并提交）起恰 1 个新提交：19 文件 +1244/−78，added 4（全为 Dart 测试）/ removed 0 / modified 15，树 747→751 blobs；提交消息仅标题一行，无正文。标题两项（MTP 权重识别、模型预检）属实，无假功能/占位；无新增页面/路由（GoRoute 仍 4 个，本提交未触路由文件）；未碰 TgaKernelPage/TgaSuperAgentPage（代码引用仍各 0 处）。VERSION 0.0.46→**0.0.47**，5 锚点（`VERSION:1`、`frontend/pubspec.yaml:4` 的 `0.0.47+1`、`frontend/lib/app_version.dart:9`、`backend/app/__init__.py:7`、`backend/pyproject.toml:3`）全对；`README.md:7` 仍写 0.0.41，陈旧 prose 未变。
- **`gguf_probe.dart` 方向正确**（+479/−4，34→509 行）：新增 `GgufFileRole`（primary/draft/projector/continuation）、`classifyGgufPath`（mmproj 子串、5 位分片模式、`mtp` 目录段、`mtp|dflash` 文件名段）、`inspectGgufFile`（1 MiB 缓冲同步解析 GGUF 元数据、≤128 张量时读张量名、大数组 skip 不分配）、`validateMainGguf`（魔数→投影器/续片→首片兄弟存在性→元数据解析→路径/内容草稿判定）、`oversizedModelError`。读码确认无误：`_GgufReader.skip` 大数组 seek 的位置账目与 `_filePosition` 对齐、字符串超长 skip 保对齐、未知元数据类型抛 FormatException 被 validate 转成可读错误；内容草稿判定要求「有 nextn 张量 + 全部张量只在最后一层」，带 nextn 的完整主模型（张量数 >128 或多层张量）不会被误判，这条防线是对的。判定漏洞六处即本轮切片 Q-1，见 §42.2。
- **`local_inference.dart` 属实**（+85/−19，现 791 行）：`load()` 改走 `validateMainGguf` + 内存预检（分片累加体积、`/proc/meminfo` MemTotal、未知不猜），预检失败写 `_lastError`；失败原因分类细化（架构不支持/内存/结构损坏/读不到分开给建议，不再凭 registeredBackends 猜内存），运算符优先级混写处读码无误。弱点（注记，不在本轮修）：① `_totalWeightBytes` 按「同前缀 + 分片后缀」累加、**不核对分片总数**，同前缀不同总数的另一组分片（如 -of-00002 与 -of-00003 并存）会被重复计入、体积虚高、可能误报超内存拦截，其目录列举异常同样未捕获；② 内存检查仅 Linux/Android（iOS/Windows/macOS 返回 null 不查），benchmark「设备/沙箱可见内存」口径在桌面端不成立；③ MemTotal 是物理内存而非 cgroup/App 上限，属保守口径（只拦「权重 > 物理内存」，设计上已声明）。Round44 A-1 清零行随本文件改动位移至 `:426–427`（写入点现 `:402–403`），仍在，未被覆盖；prepareLocalPrompt 本提交未动，极小预算 marker 边缘原样保留。
- **`model_registry.dart` 属实**（+19/−3）：`ModelEntry.fileRole` + `entries` 过滤辅助文件、`refresh` 恢复选择与 `setSelected` 双重拒绝辅助文件为当前模型，`localEntries` 保留全部；`byId` 路径优先分支仍可返回辅助条目，但 refresh 处有 `canRunAlone` 复核兜底，`selected` getter 不会被辅助条目劫持。弱点：分类只看路径，改名辅助权重仍进选择器、到 load 时才被内容判定拦下（同步扫描改异步逐文件 inspect 的改动面跨 registry + 调用方，记注记待后续专项）；`.bin` 文件也走 GGUF 路径分类（无害，恒 primary 除非名字带 mtp/mmproj）。
- **`tga_hf_panel.dart`（+106/−29）/ `tga_store_page.dart`（+27/−5）属实**：HF 文件列表按「主模型优先、大小升序」排序，文件卡抽成 `HfModelFileCard` 并显示角色标签，辅助文件下载完成不再给「运行」按钮；商店页本地条目/ModelScope 文件同样标角色、排序、辅助文件不给运行入口。真实 UI 改动，无新页面；排序在 build 内每次重算 classify，文件数小可忽略。**性能注记**：HF 卡片改用 `TgaLiquidGlass`（真 BackdropFilter、blurSigma 18），且列表是 Column 全量构建，文件多的仓库同屏可有数十个 BackdropFilter；benchmark 称「统一轻量液态玻璃」，但 `TgaLiquidGlass` 是重玻璃（轻量的是 `TgaGlass.surface` 纯 paint，tga_glass.dart:67 注释明示多实例场景用后者）。tga_glass 引用者 9→**10**（新增 tga_hf_panel），runtimeBlur 源码点仍 3 处（tga_glass/composer_v2/sidebar_drawer），card_perf_guard 基线实跑退出码 0、10 项、runtimeBlur=3 顶格。本轮不改：cosmo 新测试 `model_file_glass_test` 断言 `find.byType(TgaLiquidGlass)`，改轻量会打红远程测试且属玻璃设计取舍，请 cosmo 定夺。
- **`downloader.dart`（+12/−9）/ `local_trainer.dart`（+2/−2）属实**：downloader 失败/取消统一删除 target（旧代码只删取消路径），`.partN` 保留续传，属真实修复；取舍是同名重下载失败会删掉上一份完好文件（新测试明确断言此行为，属有意设计）。**200-Range 弱点未修**（服务器忽略 Range 返回 200 全文时分片长度必不符、重试后失败），与 §41 注记一致。local_trainer 训练基底改走 `validateMainGguf`（MTP/mmproj/续片不能当训练基底），learning_rate 校验仍在预检之前；分片首片作训练基底需兄弟齐全，与推理口径一致。
- **`docs/sandbox-benchmark.md`（+105/−1）口径总体诚实**：新增 0.0.47 章节（截图故障定位、预检性能、沙箱冷构建/训练/推理数据、回归数字 Python 165/4、conformance 30/30、Flutter 620/7/0、analyze 13 文件 0 issues），明示不能宣称超过 PocketPal、未做真机、累计 loss 非末批。本机无法独立复核：无真实 MTP 样本、无沙箱环境数字对照；Python 165/4 与本机 pytest 289/6 口径不同（疑为 backend 子集），不视为矛盾；真实 MTP 预检 133ms/59ms 与同步缓冲解析的设计方向一致，未获独立复核。
- **6 个测试文件读码均为真实断言**（4 新增 + 2 改动，本机全部跑不起来，plain dart rc=254 / flutter test rc=1，llamadart arm64 与 x64 宿主不匹配）：gguf_probe_test（路径分类、真实 MTP opt-in、合成主模型/草稿、截断、mmproj/续片、首片缺口、超内存）、model_registry_roles_test（辅助保留但不进选择器、setSelected 拒绝）、model_file_glass_test（玻璃卡 + 无运行按钮 + 主模型回调）、local_model_role_guard_live_test（opt-in 真实 MTP 被 load 拦截）、download_cancel_integrity 新增分片失败删目标用例（本地 HttpServer 真实构造）、gguf_magic 仅改名。弱点：gguf_probe_test 首片用例在兄弟补齐后只断言 `isNot(contains('缺少或为空'))`，而当时合成文件零张量、修前 `validateMainGguf` 实际返回 null（Q-1①），该弱断言掩盖了零张量通过的问题；真实样本用例默认 skip/return。Q-1 对 6 文件断言逐条核对零 breakage（见 §42.3）。

### 42.2 Q-1：`gguf_probe.dart` 预检判定六处漏洞

- 缺陷（3c7edfb2 引入，post-image 行号）：① **零张量通过**——`validateMainGguf`（:232-311）从不校验 tensorCount/metadataCount/architecture，魔数正确 + 头部可解析的空壳 GGUF（0 张量 0 元数据）返回 null 放行引擎；② **版本不校验**——`inspectGgufFile` 读 version（:176）后从不判断，文档宣称「GGUF v2/v3」但 v99 照样按 v3 布局解析并放行，真正的 v1 文件（计数为 u32 布局）会被误解析出垃圾结论而非明确报错，tensorCount 为 u64 最大值时 Dart int 回绕为负同样放行；③ **改名 mmproj 漏判**——投影器只按文件名含 `mmproj` 判定（:108、:237），内容级只查草稿，改名的 mmproj（架构 `clip`）通过预检，benchmark 称「改名后的辅助权重仍需内容级识别」实际只覆盖了草稿；④ **草稿 allowlist 过窄**——`onlySingleBlock`（:292-300）只允许 `output.weight`/`token_embd.weight`/`blk.<末层>.*`，多一个 `output_norm.weight`（常见导出）即整条判定失效，且 `nextnPredictLayers` 已解析（:182、:200-201）却从未参与判定，张量名不含 `nextn.` 的草稿变体也漏；⑤ **分片编号不合法**——`classifyGgufPath` 只把 `shardIndex > 1` 判续片（:127），`Model-00000-of-00002.gguf` 被判 primary 且 canRunAlone、兄弟齐全时 validate 放行，`Model-00001-of-00000.gguf` 的 shardCount=0 使 `isSharded` 为假、被当完整主模型；⑥ **`mtp` 目录段误杀本地主模型**——`inDraftDirectory`（:114-116）对完整路径任意段判等，本地绝对路径下用户把主模型放进名为 `mtp` 的文件夹即被判草稿（load 被拒、注册表选择器隐藏），仓库相对路径的 `MTP/` 目录才是原意。另：分片分支 `dir.listSync()`（:257）未捕获异常，目录不可读时异常穿透到 `LocalInference.load()` 调用方（load 的 try 在预检之后才开始），本轮顺带修。
- 复现（本地脚本 `repro_r46_slice_gguf.dart`，不进补丁；合成 GGUF 纯 Dart 跑 post-image 副本，无 Flutter 依赖）：修前 2 对照正确（正常主模型 PASS、改名草稿 REJECT），漏洞例全错——A 零张量+零元数据 PASS、B 版本 99 PASS、C 改名 mmproj（arch clip）PASS、D 草稿 + output_norm.weight PASS、E2 00000 号分片兄弟齐全后 PASS、F 主模型在 `mtp/` 目录下被 REJECT 草稿、H tensorCount u64 最大值 PASS，classify 两例亦错（00000-of-00002 为 primary/canRun=true、00001-of-00000 为 primary/sharded=false）；实施轮扩展例修前同样全错（metadataCount 负数 PASS、架构为空 PASS、仅 nextnPredictLayers 标记的草稿 PASS、版本 1 PASS、00001-of-00000 PASS、绝对路径 `/x/mtp/model.gguf` 与 `C:\mtp\model.gguf` 均判 draft），对照例（nextnPredictLayers>0 但多层张量的主模型、版本 2 正常文件）修前即 PASS。首片 1 字节假兄弟通过（G2）为已知边界（benchmark 口径如实写了「存在且非空」），本轮不改、修后仍 PASS。
- 修法（本轮实施，唯一源码改动，`gguf_probe.dart` **+55/−11**，509→553 行；高于切片预估约 +38/−7，因 `originalName`/`match` 计算上移与结构校验逐项展开）：① `mtp` 目录段仅对相对（仓库）路径生效——`isAbsolutePath` 判 `/` 开头或盘符 `^[a-zA-Z]:/`，`inDraftDirectory = !isAbsolutePath && ...`（原逻辑不变），本地绝对路径仍受文件名 `mtp|dflash` 段与 mmproj 判定约束；② 分片不合法判续片——`shardIndex > 1` 改为 `shardIndex != 1 || shardCount < 1`（覆盖 0 号、超总数、总数 0，合法首片与续片行为不变）；③ `validateMainGguf` 把 `originalName`/`match` 上移到角色 return 之前，编号不合法（index<1 或 count<1 或 index>count）返回「分片编号不合法（index/count）」明确报错，下方首片完整性分支复用同一 `match`；④ 分片目录 `listSync()` 包 try/catch，失败返回可读错误字符串，不再穿透异常；⑤ inspect 后结构校验依次为版本 ∈{2,3}、tensorCount>0、metadataCount≥0、architecture 非空，各返回明确损坏/不支持文案；⑥ 内容级投影器——`architecture == 'clip'` 返回与路径 mmproj 相同口径的投影器文案，改名不能绕过；⑦ 草稿 allowlist 增加 `output_norm.weight` 与 `rope_freqs.weight`，`contentDraft` 改为 `(hasNextnTensor || nextnPredictLayers > 0) && onlySingleBlock`——仍要求全部张量只在最后一层 + embd/output(+norm)，结构上缺失其余层的主模型不存在，误判面不扩大到完整模型。不改：路径文件名草稿判定（含 `-MTP-` 完整模型误杀的已知取舍，内容豁免会削弱大张量数草稿的拦截）、首片兄弟存在性口径、oversizedModelError、reader 解析逻辑、公开 API 签名；既有调用方（local_inference/local_trainer/model_registry/tga_hf_panel/tga_store_page）无需改动。
- 验证：同一复现脚本修后**全翻转**——A/B/C/D/E2/H 与扩展例 I（metadataCount 负数）/J（架构为空）/K（仅 nextnPredictLayers + output_norm/rope_freqs 草稿）/L2（版本 1）/M（00003-of-00002 改报编号不合法）/N（00001-of-00000）全部 REJECT 且文案对症，F（绝对路径 `mtp/` 下主模型）改 PASS，classify 相对 `MTP/model.gguf` 仍 draft、绝对 `/x/mtp/model.gguf` 与 `C:\mtp\model.gguf` 改 primary、绝对路径下 `mtp-model.gguf` 文件名仍 draft、00000/00001-of-00000/超总数均 continuation 且 canRunAlone=false；2 原对照 + K2/L 对照不变，G2 已知边界仍 PASS。`dart analyze` 对改动文件 No issues found。远程 breakage 逐条核对为零：gguf_probe_test 路径分类四例（相对 `MTP/` 仍 draft、dflash/mmproj/续片/首片不变）、真实 MTP opt-in（v3、32 张量、arch qwen4exp，validate 仍草稿文案）、合成主模型仍 PASS/合成草稿仍 REJECT、截断仍「元数据读取失败」、mmproj/中间分片路径早退不变、首片缺口文案不变且补齐后零张量改报张量数错误（断言 `isNot(contains('缺少或为空'))` 仍成立）、oversized 不变；model_registry_roles_test 文件名判定不变（临时目录绝对路径不含 `mtp` 段）；model_file_glass_test 相对 `MTP/` 分类不变；local_model_role_guard_live_test 真实 MTP 内容判定不变；download_cancel_integrity/gguf_magic 未触。不触后端、路由、操作页面、B 档锁定断言。`listSync` 兜底未做执行复现（本机以 root 运行，目录权限不可读场景无法构造），为读码 + analyze 验证。
- 边界：无真实 MTP/mmproj 样本复核（合成构造 + 读码），clip 架构判定基于 llama.cpp mmproj 惯例读码；张量**数据区**截断仍不验（元数据完好但权重数据被截断的文件仍通过预检交给引擎，完整 extent 校验需张量类型尺寸表 + alignment，改动面大，记注记待专项）；首片兄弟只验存在且非空、1 字节假分片也通过（已知边界）；文件名带 `-MTP-` 的完整主模型仍被路径判定误杀（命名本身歧义，已知取舍）；注册表扫描只按路径分类、改名辅助权重仍进选择器（load 时内容判定兜底）。

### 42.3 本轮验证（基线 vs 实施后，零回归）

- 基线（HEAD `3c7edfb2`）：pytest 289/6、flutter analyze 0 issues、conformance 本地 53/0 与远程 30/0、round31 47/0、round32 38/0、VM sweep 31/31（backends 224/0，tga_glass 引用者期望已翻转 9→10）、既有 Dart 测试 7/7、7/7、6/6、16/16、memory_layers 14/0、restore 106/0、routine_schedule 26/26、F-15 守卫 17/0、card_perf_guard 实跑通过（退出码 0、10 项、runtimeBlur=3 顶格）。
- 实施后全量回归（-impl 树，15 节驱动 rc 全为 0）：pytest **289 passed / 6 skipped**、flutter analyze **No issues found!**、conformance 本地 **53/0**、远程 **30/0**、VM sweep **31 脚本全 rc=0、OVERALL fail=0**（backends 224/0）、round31 **47/0**、round32 **38/0**、restore **106/0**、Dart 既有 **7/7、7/7、6/6、16/16**、memory_layers **14/0**、routine_schedule **26/26**、F-15 守卫 **17/0**——与基线逐项持平，零回归。card_perf_guard 本轮未重跑（未动相关文件，引用基线实跑结果）。
- 补丁：2 个文件（`gguf_probe.dart` +55/−11、CODE-AUDIT §42），零测试文件；GoRoute 仍 4 个，无新增操作页面，未碰 TgaKernelPage/TgaSuperAgentPage。上传顺序建议：先传 CODE-AUDIT（§42），再传 `gguf_probe.dart`。

### 42.4 遗留注记（状态与基线核查一致，本轮均未动）

- **B 档 5 工具仍锁定**：embedded_backend（现 9878 行，本提交未触动）中 5 名 grep 均为 0，35 工具在位（`_registerTools` 现 `:4230`）；5 处远程断言行号与 blob 均未变（routine_list :73、computer_list :473、integration_list :439、call_history :208、memory_save :62）。仍待 cosmo 改 5 处断言，本轮绝对不做。
- **N-1 / N-3 未修**：`muse_tab_page.dart:203` 注释仍「圆角 14」，实际 `DshR.lg = 16`（dsh_tokens.dart:451）；`:17` 仍「导航强调色是唯一的 `#0064D4`」。该文件本提交未触动，注释纠错应由 cosmo 顺手带。
- **runtimeBlur=3 顶格、tga_glass 引用者 10 个**：`BackdropFilter(` 全 lib 仍 3 处（tga_glass、composer_v2、sidebar_drawer 各 1），预算零余量；引用者为 empty_chat_state、attachment_menu、composer_v2、model_selector_sheet、doubao_bottom_nav、muse_tab_page、sidebar_drawer、home_screen、tga_deer_pet、tga_hf_panel（本提交新增）。HF 卡片多实例真玻璃为新性能注记（见 §42.1），请 cosmo 定夺是否改 `TgaGlass.surface`。
- **A-1 仍在**：round44 清零行位移至 `local_inference.dart:426–427`，3c7edfb2 改同文件未覆盖；其降级结论（潜伏时序隐患、触发路径当前不可达）不变，见 §40.2。
- **本轮新发现弱点清单**（均记注记、未修，理由见各条）：张量数据区截断不验（extent/alignment 校验待专项）；首片兄弟存在性口径（1 字节假分片通过）；`-MTP-` 文件名完整模型误杀取舍；注册表路径分类（改名辅助进选择器、load 兜底）；`_totalWeightBytes` 跨组分片重复计数 + 目录列举异常未捕获；桌面端无内存检查（仅 Linux/Android）；downloader 同名重下载失败删旧文件（有意设计）且 200-Range 未修；README:7 版本 0.0.41 陈旧。
- **其余锁定/待拍板项状态未变**：S2/S4/S6（F-02/F-03/F-04）、E1/E2、F-06/F-12、D3/D4/D6/D7/D8/D9、SubAgentRecord、im/audit.py、Pages #1、Rakazo 其余、descendants 性能、prepareLocalPrompt marker——相关文件均不在本提交 19 文件清单内，按既有拒掉结论排队。F-01～F-15 无翻转（抽查 F-01/F-05/F-07/F-15 均在位）；TgaKernelPage/TgaSuperAgentPage 代码引用各 0 处，不删不恢复（删除与用户 2026-11-16 决定的冲突仍待追认，见 §38.1）。

### 42.5 诚实边界

- Dart 未编译、未真机运行；4 个新增 + 23 个既有 cosmo Dart 测试本机跑不起来（plain dart rc=254 / flutter test rc=1，llamadart arm64 与 x64 宿主不匹配），测试真实性与 Q-1 兼容性为读码结论，未被实际执行；Q-1 本身在纯 Dart 合成文件上实测（gguf_probe 无 Flutter 依赖），不含真实权重数据。
- 本提交的环境实测数（benchmark 真实 MTP 预检耗时、沙箱冷构建/训练/推理、Flutter 620 项回归）均未独立复核，仅标注与代码方向一致/口径自洽；clip 架构判定无真实 mmproj 样本验证；`listSync` 兜底未执行复现（root 环境无法构造不可读目录）；card_perf_guard 本轮未重跑，引用基线结果。
- 本轮未推送、未建分支/PR、未调 Gitee API 写操作、未碰任何密钥/令牌、未发真实消息、未扫码；全程无 429。
