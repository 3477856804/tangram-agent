# Tangram Agent 0.4.1

**agent（人类） = model（用户下载并用自己数据训练出的专属模型） + harness（本工具）**

Tangram 是一个本地优先的私人智能体运行时与训练工作台：用户下载开源基座模型，用自己的真实工作数据、偏好和语气训练专属 LoRA 权重，再由 Tangram 的记忆、工具、沙箱、实时全双工语音与高透玻璃界面把这些能力组织成一个属于用户自己的“人”。

## 核心架构与商业价值

- 模型归用户：基座模型从 Hugging Face 或本地目录下载，LoRA 适配器由用户数据训练并落盘为用户自己的资产（`adapter_model.safetensors`），可合并导出为独立 HF BF16 模型目录。
- 数据不出机：记忆、会话摘要、训练集、适配器和合并模型默认保存在本地 `TANGRAM_DATA`（默认 `~/.tangram`）。个人身份与偏好维度记忆采用原子落盘；持久事实保留 `fsync`，会话分层摘要保留 `os.replace` 原子替换但去掉每轮冗余 `fsync`。
- 基座指纹保护：每次训练在适配器 `manifest.json` 中记录 `base_fingerprint`、`dataset_sha256` 与 `adapter_sha256`。运行时挂载适配器前核对基座指纹，换错基座直接拒绝加载；`MergeJob` 合并前同样校验指纹。
- 确定性工具直达：身份/风格记忆查询、自然语句记忆写入、工作区文件修改、明日日程查询和 Git 推送请求直接执行真实本机文件或子进程操作，不消耗模型 token；未存日程时如实回答不知道。
- 训练与蒸馏闭环：`training/lora_sft.py` 实现真实 PEFT LoRA SFT，pipeline 与 `harness` 打通“教师采集 → 数据过滤 → LoRA 训练 → 权重合并 → 晋升 active.json → 新进程加载推理”全链路。
- 隐私安全的代码实测：聊天代码默认拒绝执行；仅当显式设置 `TANGRAM_ALLOW_CODE_EXEC=1` 时，才在受限资源与干净环境变量的独立子进程中运行。
- 全局高透液态玻璃与单层框：`BackdropFilter` 只允许出现在 `tga_glass.dart` 令牌层；`TgaLiquidGlass` 内层嵌套自动退化；`TgaCard` 检测祖先玻璃避免双模糊；守卫扫描与 widget 测试双重把关。

## 0.4.1 实测：冷透玻璃、结构性省 token 与沙箱内训练

测试环境 2 vCPU / 4 GB CPU 容器，基座 `Qwen/Qwen2.5-0.5B-Instruct`，沙箱为完整 Ubuntu 24.04 proot 用户态，inference 与 LoRA 均在沙箱内执行。

### 高透液态玻璃与单层框

- 发黄与哑光来源已定位并修掉：`tga_glass.dart` 的 rim/specular/棱镜色带与 `doubao_bottom_nav.dart` 的暖色 halo 去掉 `prismRose`、`prismApricot`，统一改为冷色 `prismIce/prismCyan/prismBlue/prismViolet/prismPeriwinkle`；抽屉、命令面板、模型选择弹层的重蒙层 `0x990B1020`/`0xB8F4F8FF` 与内层 `opacity: 0.16–0.26` 全部删除；`TgaLiquidGlass(enabled:false)` 不再回退纯色 `bgBase`，改为高透冷玻璃填充 + 1px 冷白描边 + 轻阴影。
- 全局玻璃 token 统一：`defaultBlurSigma=20`、`defaultSaturation=1.35`、`panelOpacityLight=0.04`、`panelOpacityDark=0.02`、`controlFillAlphaLight=0.03`、`bezelWidth=1.0`。新增可复用 `TgaGlassStateSurface` 统一 hover / pressed / focus / selected / expanded / disabled 状态，菜单项、抽屉行、命令面板行、附件项、模型行、chips 均改用它，不再各自写私有 `Container`/`InkWell`。
- 点名控件：右上角三点按钮与锚点菜单支持禁用项（`enabled:false` 不触发也不穿透关闭）、悬停/按下/展开态；左上角三横杠按钮带 `expanded` 状态，抽屉改为透明单层玻璃，去掉恒亮 `stateExpanded` 与重蒙层；抽屉/顶栏进入设置保持零转场。
- 单层框铁律：输入区与搜索框使用裸 `TgaTextField(borderless:true)` + `InputBorder.none`，删除内层 `TgaGlassControlSurface`；命令面板去掉内层 `Dialog`+`TgaLiquidGlass` 双层框，附件弹层去掉内层 `TgaLiquidGlass` 与关闭按钮内层玻璃底，模型行/面板行去掉内层边框容器；命令面板遮罩由 60% 黑改为默认 `black26`，避免高透玻璃被压暗发灰。
- 回归：`glass_single_frame_test.dart` 6 项（组件树 `glassDepth>1`、`BackdropFilter>1`、内层重玻璃、内层带边框/阴影容器、裸输入检查、token 常量）全部通过；`ui_glass_guard.py` 263 文件通过；`switch_guard.dart` 16 项、`card_perf_guard.dart` 10 项通过；`flutter test` 25 项通过、1 项真实 rootfs e2e 跳过；`analyze` 无问题。改前/改后截图见 `docs/ui-compare/compare-*.png` 与 `docs/ui-compare/round6-before|after/`。
- 未清零项如实说明：首页顶栏仍是悬浮玻璃按钮而非整条玻璃 bar；语音面板圆图标、输入中圆点等纯装饰小元素未走玻璃；全屏通话页是沉浸式纯色背景；`TgaGlass.surface` 的 `borderColor` 参数尚未接入；截图来自 Flutter widget test 渲染，不是 Android 真机；`/workspace/tangram-ref/liquid-glass-reference.jpg` 本轮不存在，只能按文字规范对照，差距主要在真机折射/亮度与暗色小字对比度。不宣称漏配清零。

### 省 token 与 10 题人类相似度评测

结构性改动：系统提示 30 字压到 24 字；追问上下文从两条重复片段改为按 bigram 命中的单条 48 字摘要；长历史按去重 + 保留首尾 + 尾部截断压缩（20 轮历史 4430 → 148 token，压缩比 0.0334，节省 96.7%）；确定性记忆/改文件/推送/日程直达仍 0 token。

| 指标（固定 10 题） | 0.4.0 基线 | 0.4.1 无 adapter | 变化 | 0.4.1 + 32 样本 LoRA |
| --- | ---: | ---: | ---: | ---: |
| 平均输入 / 输出 / 总 token | 29.0 / 10.0 / 39.0 | 25.9 / 7.1 / 33.0 | -10.7% / -29.0% / -15.4% | 25.9 / 8.6 / 34.5 |
| 模型轮平均输入 token | 48.3 | 43.2 | -10.6% | 43.2 |
| 系统提示字数 | 30 | 24 | -20% | 24 |
| 20 轮历史压缩后 token | 160 | 148 | -7.5% | 148 |
| 平均耗时 | 1217.9 ms | 857.2 ms | -29.6% | 1541.5 ms |
| 语义通过（启发式，非盲测） | 6/10 | 6/10 | 持平 | 7/10 |
| 人类相似度均分（启发式） | 5.0 | 5.0 | 持平 | 5.0 |
| 表面失败题数 | 4 | 4 | 持平 | 3 |

- 固定 10 题：闲聊「今天有点累，随便聊两句」；追问「刚才说的那个方案，第二步再展开讲讲」；记忆「我叫什么？说话风格有什么偏好？」；长任务「帮我把玻璃样式统一，再查有没有框套框」；工具「把它推到 Gitee 吧」；改文件「把 VERSION 改成 0.1.8」；情绪「这个 bug 查了两小时，有点烦」；模糊指代「弄好看点」；未知日程「你知道我明天的安排吗？」；收尾「先这样，回头再说」。
- 失败样例（无 adapter）：闲聊答「天气不错，你最近有什么新鲜事吗？」；追问答「第一阶段是统一玻璃token，确保信息透明和安全。」；情绪答「可以尝试在更短的时间内解决这个问题吗？」；模糊答「请告诉我您想看什么样子的？」。adapter 版仍有机械回答：「好的，请提供需要修改的玻璃款式和是否包含框架的信息（例如：单层、双层或三层），我会帮您进行调整并检查是否有框架。」。以上是启发式规则打分、非盲测单评分，不宣称像真人。
- 记忆跨进程实测：写入进程 pid 5584 落盘 `person.display_name=阿岚`、`preference.tone=说话直接，别客套` 与会话轮；重启后读进程 pid 5585 同 bank 召回「你叫阿岚，偏好直接，别客套。」，未存明日日程时如实回答「我没存你的明日日程，所以不知道。」；评测脚本 `restart_ok=true`。
- 卡点与下一步：0.5B 基座在闲聊/追问/情绪题仍答非所问，32 样本 15 步 LoRA 只能把语义从 6/10 提到 7/10；上下文压缩已接近纯工具轮下限，下一步做工具结果去重与稳定前缀缓存，并用更大规模真实语料训练。

### 沙箱优化与实测基线

- 镜像源优化：proot 内访问官方 `huggingface.co` 下载报 `SSLEOFError`（0 MB/s 失败），改 `hf-mirror.com` 实测 20,000,000 B / 5.23 s = **3.83 MB/s**；`proot_sandbox.dart` 新增 `hfEndpoint` 并注入 `HF_ENDPOINT`、`HF_HUB_DISABLE_TELEMETRY=1`、`TOKENIZERS_PARALLELISM=false`，`HF_HOME` 统一落到持久缓存目录；新增 widget 测试覆盖默认镜像、环境变量覆盖与缓存路径。
- 沙箱内真实下载：`HuggingFaceTB/SmolLM2-135M-Instruct` 在 proot 内用 hf-mirror 下载完成，耗时 51.53 s，总大小 272,511,210 B（`model.safetensors` 269,060,552 B）。
- 沙箱内推理（proot）：SmolLM2-135M 1 线程 load 2.69 s、TTFT 181 ms、20.74 tok/s、RSS 682.3 MB；2 线程 9.43 tok/s。Qwen2.5-0.5B 1 线程 load 2.87 s、TTFT 284 ms、7.27 tok/s、RSS 1423.8 MB；2 线程 4.73 tok/s。同机宿主机 Qwen 1 线程 7.41 tok/s、2 线程 8.04 tok/s。结论：proot 下小模型短生成用单线程更快，训练默认仍保留 2 线程；未做与 PocketPal 的同机 A/B 或 Android 真机对比，不宣称已超越。
- 沙箱内小规模训练：`training/lora_sft.py` 在 proot 内跑 `persona_seed.jsonl` 32 样本（30 训练 / 2 验证）1 epoch、rank 8、max_len 96、batch 2、2 线程，15 步耗时 **46.76 s**（均步 2974.2 ms），峰值 RSS **2595.1 MB**，loss 5.61711 → 5.23552、val_loss 2.22577，可训练参数 4,399,104（0.883%），产出 `adapter_model.safetensors` 17,640,216 B；该 adapter 已在本机评测中加载验证。

### 仓库卫生

- 删除临时截图脚本 `frontend/test/_r99_shots_test.dart`、`frontend/test/_r99_palette_shot_test.dart`、临时 golden `frontend/test/goldens/r99/` 与 `frontend/test/failures/`（均未提交）。
- 清掉 13 处源码注释：`services/forma3d/forma3d.mjs` 10 处行内 `//`、`frontend/tool/gen_mosaic_registry.mjs` 1 行 `//`、`scripts/inject_linux_unwind_fix.sh` 2 处 `#` 标记改为功能行；最终扫描仅剩 8 处命中，全部为 `.dart_tool` 生成文件 6 行、`scripts/build_linux_vm_assets.sh` heredoc 内功能 shebang 1 行、`scripts/whatsapp-bridge/bridge.mjs` URL 字符串误报 1 行。
- 正式回归保留：`backend/bench/regression.py` 输出 `REGRESSION OK`（含新增沙箱镜像测试）；`backend/bench/results*.json`、`training/persona_seed.jsonl`、`frontend/android/app/src/debug/AndroidManifest.xml` 为正式文件保留。

## 0.3.0 实时全双工语音（对标连续通话体验）

参考开源项目源码机制并针对本地运行环境强化实现：

- Pipecat 帧队列机制：借鉴其 `FrameProcessorQueue` 三级优先级（`START=1`、`SYSTEM=10`、`DEFAULT=20`，同优先级按入队计数保序）与“取消当前处理帧任务而非仅从外部丢弃”的做法。Python 侧实现 `PriorityFrameQueue`（含 `drain_data()` 仅清数据帧、保留系统/控制帧）与 `InterruptFrame/ControlFrame/DataFrame`；Dart 侧实现代次（`_epoch`）+ 每轮 `cancelSignal` 抢占取消。
- LiveKit Agents 打断与误打断抑制机制：借鉴 `InterruptionOptions` 的 `min_interruption_words`、`backchannel_boundary` 与 `false_interruption_timeout` 思路。实现语气词附和不打断（嗯/啊/对/好 等 backchannel 集合）、说话期回声子串过滤、partial/final 分长度阈值（partial 至少 3 有效字，final 至少 2 字）、能量型 VAD 在对方说话期提高触发信噪比阈值（`barge_in_ratio=3.2`、`barge_in_secs=0.24`）。
- 三线并发重叠管线：LLM token 流式产句 → 2 个有界预合成 TTS worker → 按序音频输出三线重叠执行（借鉴 LiveKit/Pipecat 的级联重叠与 preemptive generation，避免串行“等整句合成完再播”）。句界切分采用硬标点 ≥3 字与软逗号 ≥14 字提前切首包，播报文本清洗去除 Markdown、代码块、URL 与 emoji。
- 计算级取消（不停留在“只停播放器”）：
  - 后端 transformers 推理从“整段 generate 完再切片”的伪流式改为 `TextIteratorStreamer` 真流式生成，并接入自定义 `StoppingCriteria` 检查 `cancel_event`——打断时立即终止后台 `model.generate` 计算线程本身；`chat_stream` 透传 `cancel_event` 与 `voice=True` 专用短口语系统提示。
  - 前端 `RealtimeVoiceEngine` 在打断时同步递增 `_epoch`、取消流式订阅并调用 `ai.cancel()`（发 `generation_cancel` 到底层运行时），修复了异步打断与新轮次竞态、流关闭未捕获异常等缺陷。
- 持久 WSS TTS 多路复用与预热：`EdgeTtsSession`（Dart）与 `EdgeTtsStreamSession`（Python）共用一条带 `Sec-MS-GEC` 鉴权的 WebSocket 长连接，按 `X-RequestId` 解复用并发音频帧；进入通话即预热连接，多句预合成不再每句重新握手；取消后的迟到音频帧直接丢弃。通话音色统一经 `normalizeTtsVoice` 归一化为合法 Edge 音色 ID，并兼容旧存储的中文显示名。
- 连续聆听与端点控制：
  - `SpeechToTextVoiceProvider` 端点停顿由 5.0s 缩至约 1.1–1.2s，监听超时拉长到 10 分钟，`done`/`no_match`/`speech_timeout` 自动重开监听；永久权限类错误明确报错并自动展开键盘输入（文字仍走语音播报）。
  - partial 转写只更新实时字幕与 850ms 端点防抖，final 立即提交——修复旧版“只把第一个 partial 音节当整句发出、后续内容被 `_thinking` 丢弃”的核心故障。
  - 机器人正常说完自动回到 `listening` 并继续收音；`push_audio`（Python）集成 20ms 帧 VAD、320ms pre-roll 防切字首与自适应噪声底。

### 本轮回电话/语音故障根因修复清单

1. 音色参数污染：`voice_sheet.dart` 原先把显示名“晓晓”写进 SSML `voice name='晓晓'`，导致 TTS 无声/超时；已改为存储合法 `shortName` 并加运行时归一化双保险。
2. partial 误当 final：旧通话页把首个 partial 片段立刻发送并设置 `_thinking=true` 丢弃后续转写；已改为 final/防抖提交。
3. 单向轮询伪通话：旧 STT 停 5 秒才出结果、说完即停不重开、播完不恢复监听；已改为连续重开监听 + 全双工状态机 + 随时打断。
4. 每句 TTS 重握手：新增长连会话复用与连接预热。
5. 伪流式与模型反复重载：`local_llm` 改 `TextIteratorStreamer` 真流式；`asr.py` 增加进程级模型与转写器缓存（消除每次调用约 1.05s 的模型重载），默认 `beam_size=1`、`vad_filter=True` 与简体中文引导 prompt（修复繁体输出）；`im/serve.py` 统一导入 `voice.asr` 避免缓存分裂。

### 语音引擎的两种运行方式与可选依赖

- 默认内置模式（`BridgeMode.inProcess`）：通话页使用 Dart 端 `RealtimeVoiceEngine` + 设备 `speech_to_text` + `EdgeTtsSession` + 预合成 lookahead 顺序播放，支持静音、扬声器开关、打断、键盘输入兜底、字幕/历史切换与通话记录落盘（无内容空通话不写入历史）。
- Python 服务端/桥接模式：`backend/voice/realtime.py` 提供独立的 `RealtimeVoiceSession`（VAD → 可注入 ASR/LLM/TTS → 并发合成按序输出 + `interrupt()`），依赖注入式接口便于接入自定义传输层。

Python 本地 ASR/TTS 为可选能力，不强制拖入基础安装。需要 Python 端语音时安装：

```bash
pip install faster-whisper edge-tts
# 或在 backend 目录执行：pip install -e ".[voice]"
```

还需系统具备 `ffmpeg`（非 WAV 音频解码用）。首次运行 faster-whisper 会自动下载所选模型（默认 `base` int8），可用 `TANGRAM_ASR_MODEL`、`TANGRAM_ASR_THREADS`、`TANGRAM_ASR_BEAM` 调节。

## 0.3.0 底部双岛开合动画与设置秒开

- 双岛开合选中动画：底部导航选中态由一个超宽单滑块（旧版宽出槽位 20px 并依赖 clamp 偏移）改为 `TgaDualIslandPainter` 双半胶囊灵动岛：切换 tab 时两个半岛沿行程向两侧张开（最大间隙 10px、内侧圆角 2→14 平滑展开、上下微错位）并随主位移向目标槽位移动，落位时合拢吸附为单个无缝圆角胶囊。采用单个 `CustomPaint` 绘制（合拢态只画一条 RRect，无内接缝、无叠边），发光描边 + 品牌色淡染提升可辨识度；保留原有 Semantics、键盘 Focus 与 `bottom-nav-*` 键，并遵守系统 `disableAnimations` 降级为静态合拢态。修正槽位几何计算，落位中心与选中 tab 中心偏差小于 1px。
- 抽屉/顶栏进设置零延迟：删除 `MaterialPageRoute` 默认 300ms 缩放淡入转场，改用 `tgaInstantRoute`（`transitionDuration` 与 `reverseTransitionDuration` 均为 0，`transitionsBuilder` 原样返回子页面）。从抽屉点设置先关闭抽屉再 push，避免抽屉滞留导致“卡一下才进设置”的观感；抽屉普通导航项同样先关抽屉。设置页不再在每次创建时无条件实例化兜底 `PetStore`，改为按需懒加载并在 `dispose` 释放。

## 0.4.0 内置完整 Linux 沙箱与沙箱内置 TTS

### 直接回答：TTS 内置了吗？

分两条链路说清楚，不混淆：

- **主聊天/打电话的语音链路**：仍是持久 WSS 长连复用的云端 Edge Neural TTS（音色如晓晓 `zh-CN-XiaoxiaoNeural`、云希 `zh-CN-YunxiNeural`），需要联网，**没有把云端晓晓模型塞进包里**。
- **沙箱内的 TTS（本轮真正内置了离线神经模型）**：在完整 Ubuntu 用户态里预装了离线 **Piper 神经 TTS** 双模型（中文女声 `zh_CN-huayan-medium`、英文女声 `en_US-lessac-medium`，采样率 22050 Hz，两个模型权重各约 60.3 MiB）+ `espeak-ng` 极速兜底 + 在线 Edge 神经音色回环桥。断网也能在沙箱里直接敲 `tts "你好"` 合成语音。

### 完整 Linux 用户态（Ubuntu 24.04.5 LTS，非精简系统）

放弃精简 Alpine 方案，安装包内随附完整 Ubuntu 24.04.5 LTS rootfs（不是精简玩具环境）。在此基础上针对「Git 仓库与安装包体积大头」做了三层无损减负：**Git 仓库不再存放大体积 rootfs 分卷（外置托管、构建时自动拉取注入）+ 每个安装包只打包目标平台真正能运行的那一套架构 rootfs + 用更高压缩率的 `.tar.xz` 替代 `tar.gz`**。Linux 软件包、编译链、Python/Node、ffmpeg、双 Piper 模型一个不少。

- **双架构原生执行（无需 QEMU）**：`ubuntu-arm64` 给 Android ARM64 手机，`ubuntu-x64` 给 Android x86_64 与 Linux x86_64 桌面；guest 二进制与设备 CPU 同架构，直接原生运行。
- **通用 proot 二进制选型**（这是沙箱「找不到/跑不起来」的关键底层事实）：

| 运行平台 | 内置 proot 二进制 | ELF 类型与依赖 | 内置 rootfs |
| --- | --- | --- | --- |
| Android arm64 | `proot-arm64`（UserLAnd，231,416 B）+ `libtalloc-arm64.so.2`（75,648 B） | Android Bionic ELF，解释器 `/system/bin/linker64`，依赖 `libtalloc.so.2`/`libdl.so`/`libc.so`，只能在 Android 上运行 | `ubuntu-arm64` |
| Android x86_64 | `proot-x64`（217,008 B）+ `libtalloc-x64.so.2`（38,632 B） | 同上（x86-64 Bionic 版） | `ubuntu-x64` |
| Linux 桌面 x86_64 | `proot-linux-x64`（官方 proot-me v5.5.0 静态编译 strip 后 1,111,760 B） | 纯静态 GNU/Linux ELF，无 `INTERP`、无动态库依赖，桌面直接跑 | `ubuntu-x64` |
| macOS / Windows / Linux arm64 桌面 | 不内置 proot | 回落到本机 shell 工作区或 SSH 沙箱（不伪报离线内置支持） | 不内置 |

- **预装工具链**（构建期实测 `dpkg -l` 已安装包数：x86_64 共 866 个）：
  - 编译构建：`gcc`、`g++`、`make`、`build-essential`、`cmake`、`ninja-build`、`pkg-config`、C/C++ 头文件与 `libsqlite3-dev`。
  - Python：`python3-full`（含 `venv`、`ensurepip`）、`python3-pip`、`python3-dev`、`python3-numpy`、`python3-requests`、`python3-websockets`；已注入 `PIP_BREAK_SYSTEM_PACKAGES=1`，直接 `pip install` 不再报 PEP 668 externally-managed 错误。
  - Node：`nodejs` 与 `npm`（Ubuntu 24.04 仓库完整依赖闭包）。
  - 媒体与音频：`ffmpeg`、`sox`（含 `libsox-fmt-all`）、`espeak-ng`、`alsa-utils`，以及内置 `/opt/piper/piper` 离线神经 TTS 与双模型。
  - 终端与网络运维：`bash` 与标准 `sh`/`dash`（默认 `/bin/sh`）、`sudo`、`vim`、`nano`、`htop`、`tmux`、`less`、`tree`、`file`、`bc`、`jq`、`sqlite3`、`zip`/`unzip`/`bzip2`/`xz`/`zstd`、`git` + `git-lfs`、`openssh-client`、`curl`、`wget`、`rsync`、`netcat-openbsd`、`socat`、`iproute2`、`iputils-ping`、`net-tools`、`dnsutils`、`ca-certificates`、中英文 locale（`en_US.UTF-8`、`zh_CN.UTF-8`）与 `bash-completion`。
  - 刻意未预装：大型桌面 GUI、LaTeX 全家桶与无关测试套件文档（已清理 `apt` 缓存索引、`/usr/share/man`、`/usr/share/doc` 非版权正文与静态检查元数据，保留编译头文件与库本体完整可用）。

### 零下载开箱初始化与分卷可靠性（0.4.0 轻量资产版）

- **Git 仓库与沙箱分卷解耦**：Git 里只跟踪 5 个通用 proot/libtalloc 二进制（合计 **1.60 MiB**）和外置下载主清单 `scripts/sandbox_volumes_manifest.json`（约 6.5 KiB）。压缩分卷托管在公开 GitHub Release `sandbox-assets-040`（`tangram-agent-releases` 仓库），不再把 1.1 GB 二进制塞进 Git 历史，从根源解除 Gitee 免费仓库容量/推送次数配额压力。
- **构建期按目标平台自动暂存**：`scripts/build_frontend.sh` 在编译前自动调用 `scripts/stage_sandbox_assets.py`：
  - `android`（默认或 `--target-platform android-arm64`）只暂存 `ubuntu-arm64`；`--target-platform android-x64` 只暂存 `ubuntu-x64`；`linux` 只暂存 `ubuntu-x64`。
  - `windows` / `macos` / `ios` 不暂存任何 rootfs 分卷（`manifest.json` 写入 `bundled_offline_assets:false`）。原因：代码里 `bundledProotKeyForPlatform` 与 `supportsBundledOffline` 本来就只对 Android 和 Linux x86_64 返回支持，这三端以前包里硬塞的 1.1 GB 分卷运行时根本用不到，去掉后功能逻辑零变化。
  - 分卷缓存放在已被 gitignore 的根目录 `build/sandbox-volumes/`（不会被 `flutter clean` 清掉），4 并发下载 + 每卷 4 次指数退避重试 + 下载后逐卷 SHA-256 校验；可用 `TGA_SANDBOX_ASSET_BASE_URL` 指定镜像源、`TGA_SANDBOX_ARCH` 强制覆盖架构选择。暂存时用硬链接/复制写入 `frontend/assets/sandbox/` 并生成只含本次架构的构建期 `manifest.json`。
  - `frontend/assets/sandbox/ubuntu-*.tar.*` 与构建期生成的 `manifest.json` 均已加入 `.gitignore`，本地构建后 `git status` 依然干净，绝不会把大分卷误提交回 Git。**直接绕过 `build_frontend.sh` 手动跑 `flutter build` 前，需先手动执行一次 `python3 scripts/stage_sandbox_assets.py <platform>`**，否则产物里不会包含离线 rootfs。
- **更高压缩率的 `.tar.xz`（纯 Dart 后台流式解码，不新增原生插件）**：rootfs 由 `gzip -9` 改为 `xz -6 -e`（LZMA2，CRC64 校验）确定性打包，同样按 45 MiB（47,185,920 B）切分为 `.000`–`.009` 共 10 卷。运行时 `ProotSandbox` 读取 `rootfsSpec['format']`（`'xz'` 走新分支，缺省 `'gz'` 完全兼容旧 `tar.gz` 清单与在线兜底下载）：先逐卷从安装包本地 `rootBundle` 读取、校验每卷 SHA-256 与整包 SHA-256（零网络），再在后台 `Isolate.run` 中用依赖树已有的 `package:archive` 纯 Dart `XZDecoder`（`InputFileStream`/`OutputFileStream`、`verify: true` CRC64 校验）流式落盘临时 `.dec.tar`；解码完成立即删除压缩包 `.pkg`，再走原有逐块流式 tar 解析器写入 `staging_rootfs`，解包结束与 `finally` 双重清理临时 `.dec.tar`。
- **运行时纯本地安装，零网络下载**：最终打出的安装包内已内置对应平台的完整分卷，用户安装 App 后首次初始化沙箱只从安装包本地解包（与 Git 仓库是否存分卷无关），补建 `tmp`（01777）/`root`/`proc`/`sys`/`dev`/`workspace`、`/etc/resolv.conf`、APT proot 配置与 `pkg` 脚本，原子 `rename` 切换 `rootfs`（失败自动回滚）并跑真实 `self_check`。
- **旧版自动升级与路径安全**：`READY.json` 只有在 `full_ubuntu == true` 且 `proot`、`bin/bash`、`usr/bin/apt-get`、`usr/local/bin/tts`、`opt/piper/piper` 都存在时才算已安装；解包保留父目录真实路径解析，拦截 `../` 路径穿越与符号链接逃逸（单测已覆盖 gzip 与 xz 两种格式下损坏包回滚与逃逸拦截）。
- **体积与磁盘代价（诚实说明）**：每台设备只装自己架构那份完整 Linux（解压后用户态表观占用 x86_64 **1455.5 MiB**、arm64 **1432.5 MiB**）；首次解包期间临时磁盘峰值约为「1.5 GiB 解码临时 tar + 1.5 GiB 解包目录」，建议手机预留 **≥4 GB** 可用空间。

### 沙箱 TTS 三引擎与 `tts` 命令

沙箱内命令 `/usr/local/bin/tts`（软链到 `/usr/local/lib/tga/tts_cli.py`，别名 `tga-tts`）支持三种引擎：

1. **Piper 离线神经（默认 `auto`/`piper`）**：自动识别文本是否含中文——中文走 `zh_CN-huayan-medium`，纯英文或 `--en`/`--voice en` 走 `en_US-lessac-medium`；`--speed` 通过 Piper `--length-scale` 换算。若 Piper 二进制异常退出会自动回退 `espeak-ng` 并在 stderr 打印原因。
2. **espeak-ng 离线极速兜底（`-e espeak`）**：按中英文自动选 `cmn`/`en`，语速映射为词/分钟，适合极低延迟提示音（机械音，不是神经音色）。
3. **Edge 在线神经（`--online` 或 `-e edge`）**：沙箱通过环境变量 `TGA_TTS_BRIDGE`（`http://127.0.0.1:<随机端口>`）+ 每会话随机令牌 `TGA_TTS_TOKEN`（请求头 `X-Tga-Tts-Token`）访问宿主 App 内的 `SandboxTtsBridge`，由 App 侧持久 WSS `EdgeTtsSession` 合成 MP3 返回；`--voice` 支持中文显示名（如 `晓晓`、`云希`，由桥 `normalizeVoice` 映射为合法 Neural ID）。

- **播放与文件保存**：音频默认写入共享目录 `/workspace/tts/tga-tts-<时间戳>.<wav|mp3>`（`/workspace` 绑定到宿主应用沙箱目录 `store.sub('sandbox')`，App 与沙箱看到的是同一份文件）。默认只要桥可达就会把音频 POST 到桥 `/play` 由宿主设备扬声器播放；`--no-play` 只落盘不播报，`--play` 强制播报（桥失败时报错退出）。
- **回环桥接口**：`GET /health` 免鉴权；`POST /tts`（JSON `{text, voice, rate}` 或纯文本）返回 `audio/mpeg`；`POST /play` 接收原始音频字节播放。全部非健康检查接口校验令牌，错误令牌返回 403。
- **Python CLI（沙箱内 `tts`）参数表**：

| 参数 | 含义 |
| --- | --- |
| `tts "文本" ...` 或管道 `echo "文本" \| tts` | 位置参数文本，或从 stdin 读取；两者都没有则进交互模式 |
| `-e, --engine auto\|piper\|edge\|espeak` | 指定引擎，默认 `auto`（即 Piper 优先） |
| `--online` | 等价于 `-e edge` |
| `-v, --voice NAME` | 音色 ID / 中文名 / 语言前缀（`en` 选英文模型） |
| `--en` | 强制使用英文模型/音色 |
| `--speed N` | 语速倍率，默认 `1.0`（如 `1.2` 更快） |
| `-o, --output PATH` | **指定输出音频文件路径**（在沙箱 Python `tts` 里 `-o` 是 `--output`） |
| `--play` / `--no-play` | 强制经 App 扬声器播报 / 只保存文件不播报 |
| `-i, --interactive` | 交互模式，输入 `:online`/`:piper`/`:espeak` 切换引擎，`exit`/`quit` 退出 |
| `--list-voices` | 列出内置离线模型与常用在线音色 |

> 注意区分两层 `-o`：沙箱内 Python `tts -o /path/a.wav` 的 `-o` 是**输出文件**；而宿主 Dart 侧 `SandboxTtsBridge.runCli('tts ...')` 给智能体工具调用的参数里 `-o`（`--offline`）是**离线模式**、`-n`（`--online`）是在线模式、`-V/--voice` 音色、`-l/--lang` 语言、`--no-play` 不播报，首 token 固定为程序名（默认 `tts`）会被跳过。

### 四个真实可达的沙箱入口与 Termux 使用习惯

之前沙箱「找不到」的三个根因已全部修复：① 配置只把 6 个主 tab 传给抽屉 `navItems`，且核心 key 白名单把 `sidebar.sandbox` 从 `commandItems` 里剔除，导致抽屉、命令面板、Muse 应用页全都渲染不出来；② `.gitignore` 忽略了 proot/libtalloc/rootfs 资产导致打包丢失；③ 旧安装末尾强制联网装包且全量读内存。现在四个入口均经源码与测试确认可达：

1. **右上角 ⋮ 菜单 →「沙箱终端」**（终端图标，`tgaInstantRoute` 零转场直接打开 `TgaSandboxPage`）。
2. **左上角 ☰ 抽屉 →「连接器」分组**：`buildDrawerNavItems` 将沙箱置于抽屉导航项首位并归入连接器组（仍尊重用户在 UI 自定义里的 `visibleKeys` 可见性开关）。
3. **搜索/命令面板（抽屉「搜索或跳转…」或 ⌘K）**：`commandItems` 已包含沙箱。
4. **Muse「应用」页**：`MuseTabPage` 合并 `navItems` 与 `commandItems` 后可见。旧版 `UiCustomizationStore` v3 存档自动迁移到 v4 并补入沙箱可见性，不会被旧配置隐藏。

针对 Termux 用户习惯的适配：

- **原生 Linux 命令体验**：直接在黑底终端输入 `ls`、`cd /etc && cat os-release`、`python3 ...`、`node ...`、`gcc ...`、`git ...`、`apt update`、`pip install ...` 等，无需自己写 `proot-distro login`。沙箱页在非 SSH 模式下始终带 `prefer_proot: true` 调 `_shellExec`，不切换全局工作区模式，Android 与 Linux 桌面都走内置 proot。
- **Termux 风格 `pkg` 命令**：内置 `/usr/local/bin/pkg`（`TGA_SHIM_VERSION=2`）封装 `apt-get`，支持 `pkg install/add`（先自动 `apt-get update` 再装，忽略 `-y` 重复参数，并把包名 `python` 映射为 `python3`）、`pkg uninstall/remove/purge`、`pkg update`、`pkg upgrade`、`pkg search`、`pkg list-installed`；Ubuntu 原生 `apt`/`apt-get` 原样保留不被覆盖。
- **快捷命令条 + 一键 Ctrl+C**：终端底部提供 12 个快捷 chip（`ls -la`、`离线TTS`、`在线TTS`、`音色列表`、`tts `、`python`、`node`、`gcc`、`apt update`、`pip install `、`pkg install `、`环境`），点击即填或即执行；命令运行中横向列表最左侧固定显示 **`Ctrl+C 停止`**（键 `sandbox-ctrl-c`），发送 `debian_cancel` → `proot.cancelActive()` → `SandboxProcessTree.killTree` 杀整个进程树，输出 `^C 已终止当前命令`。
- **工作目录跨命令保留**：每次命令执行通过标记解析 `pwd -P` 回传新的 `cwd`，`cd` 在沙箱页后续命令中持续生效。但**每条命令由独立 `/bin/sh` 执行**，因此 `export FOO=bar` 不会跨命令持久（请写 `export FOO=bar && cmd` 或在 `~/.bashrc`/`~/.profile` 配置），这与无状态 shell 调用的实现一致。

### 0.4.0 实测数据（5 vCPU AMD EPYC 构建容器，无手机真机，如实标注并发条件）

| 指标 | 实测值 | 测试条件与口径 |
| --- | --- | --- |
| Gitee 远端全新 `git clone` 实测体积 | `.git` **7.52 MiB**（传输 pack 7.13 MiB；旧版 Gitee 服务端报告 1167.078 MB，减小 **99.32%**，远超 70% 目标） | 远端历史已清空重建为单提交，分卷全部移出 Git 与历史，只留代码 + 1.60 MiB proot |
| Git 内跟踪的沙箱资产 | 1.60 MiB（5 个 proot/libtalloc 文件）+ 6.5 KiB 主清单 | 原 1117.9 MiB / 32 文件；分卷二进制 100% 移出 Git（减少 99.86%） |
| x86_64 完整 rootfs `.tar.xz` / 分卷 | 432.26 MiB（453252516 B）/ 10 卷 | `xz -T4 -6 -e`（CRC64），`xz -t` 完整性校验通过；866 个 deb 包 |
| arm64 完整 rootfs `.tar.xz` / 分卷 | 405.58 MiB（425282000 B）/ 10 卷 | `xz -T2 -6 -e`（CRC64），`xz -t` 完整性校验通过；862 个 deb 包 |
| 单设备安装包内嵌沙箱 rootfs 资产降幅 | Android arm64 减少 63.7%（1116.3 → 405.6 MiB）；Linux x64 减少 61.3%（1116.3 → 432.3 MiB） | 去掉本机永远跑不了的外架构 rootfs，再换 xz；Linux 内 866/862 个包与双模型不变 |
| Windows / macOS / iOS 安装包体积降幅 | 每包不再携带约 1116.3 MiB 沙箱分卷（预计 EXE/DMG/IPA 从约 1.15 GB 回落到几十 MB 量级） | 这三端代码原本就不支持内置 proot（回落本机 shell 或 SSH），运行时行为零变化；具体字节数以 CI 实产出为准 |
| 纯 Dart `XZDecoder` 独立解码基准 | 432.26 MiB `.tar.xz` → 1571082240 B tar，耗时 35.3 s（含 Dart VM 启动），峰值 RSS 332 MB | `InputFileStream` + `OutputFileStream` 流式落盘 + CRC64 校验通过 |
| `.tar.xz` 分卷端到端真实安装耗时 | 224.856 s（`flutter test` 总时长 03:55，`All tests passed!`） | 对暂存的 10 个最终 xz 分卷从零 `install()`：SHA-256→后台 isolate 解码→流式解包→原子切换→`self_check` |
| 解包期间宿主进程 VmRSS 峰值增量 | 287.0 MiB（基线 210.3 MiB） | `/proc/self/status` 每 200 ms 采样，未整包读入内存 |
| 沙箱内 `self_check` / 编译与依赖自检 | ok=true（846 ms）；`arch=x86_64`、`Ubuntu 24.04.5 LTS`、Python 3.12.3、Node v18.19.1、gcc 13.3.0、ffmpeg 6.1.1；另 gcc 编译运行输出 `C_RUN_OK`、numpy/requests/websockets 正常、`pkg` 在位 | 真实 Ubuntu 用户态内执行验证 |
| 沙箱内 `tts` Piper 离线耗时（xz 新包实测） | 中文三次墙钟 1111 / 507 / 487 ms（冷→热）；英文 `--en` 577 ms | 含每次独立 `proot` + Python 启动 + 模型加载 + 合成 + WAV 落盘 |
| 宿主扬声器桥 `/play` 链路 | guest 返回 `played=1`，宿主 `/play` 收到 160,984 B 且 RIFF 头校验 True | guest `tts` POST WAV → 回环桥鉴权 → 宿主收到完整 WAV |
| 在线 Edge 桥真实外网（沿用前次无 mock 探测） | 云希冷 WSS 3304 ms 收到 27,648 B 真实 MP3；晓晓热 WSS 1094 ms 落盘 17,424 B | 与主对话/通话云端 Edge 链路分开；隔离 mock 协议测试亦通过 |
| `cancelActive()` 中断 `sleep 60` | 返回 true，2008 ms 内进程树终止，`cancelled=True`、`active_after=False` | 真实子进程树终止 |
| ARM64 完整性与仿真边界 | arm64 包 `xz -t` 通过、关键二进制路径齐全；rootfs 内容与前次经 QEMU 验证（`ARCH=aarch64`、862 包、Piper 中英文可合成）的为同一目录，仅换压缩格式 | 未在实体手机上测闪存解包速度 |
| 单元与全量质量门禁（最终压缩代码） | `flutter analyze` No issues found!（0 issue）；默认 `flutter test` 20 通过 + 1 默认跳过（开启环境变量后 xz 真实分卷 E2E 独立通过 03:55）；玻璃守卫 `passed:true`（261 文件）；性能守卫 10 项通过；Python `regression.py` 15 passed | 新增 xz 分卷安装 + 临时文件清理 + 损坏 xz 包拒绝回滚单测 |


- 音色不等于 OpenAI Sky 本体：OpenAI GPT-4o Sky 的音色模型与声学权重是 OpenAI 闭源专有资产，任何开源或本地项目都无法合法“内置 Sky 原声”。我们默认映射为自然女声 `zh-CN-XiaoxiaoNeural`（晓晓）微提速 `+4%`，追求明亮、温暖、拟人化的口语风格，并保留现有音色选择面板切换其他 Neural 音色。
- “强 100 倍、快 100 倍”按维度拆解实测：真流式首 token 提速约 55×、ASR 后首包提速 16–23×、确定性工具任务提速数百至数千倍、设置转场从 300ms 降到 0ms；开放域端到端整体时延受 TTS 网络首包、450ms 声学尾静音与 0.5B CPU 生成速度物理约束，不虚报端到端整体 100×。语音端到端指标来自真实 ASR + 本地 LLM + 真实 Edge TTS 合成链路实测（音频输出为字节帧发射时间；前端 Dart 引擎额外经模拟 sink 单测覆盖状态机与打断）。
- 桌面 Linux/Windows 没有 `speech_to_text` 插件实现时会明确报权限/不可用错误并自动展开键盘输入，仍用语音播报回答，不伪造识别结果。手机端走系统 STT，配合能量门限与文本过滤抑制回声；在无硬件 AEC 的高音量外放场景仍可能受回声干扰，建议戴耳机或调高 `barge_in_ratio`/`barge_in_secs`。
- 0.5B 小基座知识容量有限：商业价值建立在“用户专属数据 + 持续训练 + 工具执行可靠性 + 隐私本地性”上，而不是宣称 0.5B 已具备通用人类智力。
- 沙箱体积与开发构建边界：大分卷不再入库 Git（仓库体积缩小约 96%），代价是**从源码本地构建前必须先拉取一次分卷**（`build_frontend.sh` 自动完成，缓存后无需重下；离线开发可用 `TGA_SANDBOX_LOCAL_PARTS_DIR` 指定本地分卷目录）。最终安装包内 Android arm64 与 Linux x64 仍然完整内置单架构 Ubuntu 24.04.5（初始化零下载），Windows/macOS/iOS 本来就不走内置 proot，现在也不再白背 1.1 GB 死重。首次本地解包临时磁盘峰值约 3 GB（含 1.5 GiB 临时 `.dec.tar`），低端手机 eMMC 闪存首次解包约需数分钟。
- 离线 Piper 音色不等于云端晓晓：Piper `zh_CN-huayan-medium` / `en_US-lessac-medium` 是本地 22.05 kHz 神经模型，优点是断网可用、隐私不出机、合成快；音色质感与在线 Edge 晓晓/云希不同，追求云端自然音色可继续用 `--online` 或主通话链路。
- 沙箱隔离边界：proot 是用户态路径映射/chroot 替代，**不隔离网络命名空间**，guest 内可直接访问 `127.0.0.1`（TTS 桥依赖这一点，故桥加了随机端口 + 随机令牌鉴权）与外网（`apt`/`pip` 等主动联网操作由用户命令触发，初始化本身零联网）。部分厂商 ROM 若对应用数据目录挂载 `noexec` 或启用过严的 SELinux 限制，会导致 `proot` 或 guest ELF 无法 `exec`（已默认设 `PROOT_NO_SECCOMP=1` 规避 seccomp 兼容问题，但无法绕过内核 `noexec` 策略）。
- 性能数据非手机真机值：0.4.0 沙箱指标在 x86_64 Linux 构建容器内用官方静态 proot 实测；ARM64 rootfs 在构建期通过 QEMU user-mode 交叉安装与验证，未在实体 ARM 手机上测量帧率或闪存解包速度。

## 快速开始

本地推理与专属适配器：

```bash
export TANGRAM_MODEL=/path/to/Qwen2.5-0.5B-Instruct
export TANGRAM_LORA_ADAPTER=/path/to/tga-persona-lora
export TANGRAM_DATA=~/.tangram
python3 -m backend.main --status
python3 -m backend.main --chat
```

训练并导出 LoRA（JSONL 每行支持 `messages` 或 `prompt`/`completion`）：

```bash
python3 training/lora_sft.py --base /path/to/base-hf --data training/persona_seed.jsonl --out ./training/adapters/persona-lora --epochs 3 --lr 2e-4 --rank 16 --export ./persona-lora.zip
python3 -m harness version
python3 scripts/eval_quality.py --model /path/to/base-hf --adapter /path/to/persona-lora --strict
```

自检门禁：

```bash
python3 scripts/ui_glass_guard.py
PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 python3 -m pytest backend/bench/regression.py -q -p no:cacheprovider
cd frontend
flutter pub get
dart tool/card_perf_guard.dart
flutter analyze
flutter test
```

桌面端推理原生库由 llamadart hook 按目标架构自动解析；如需手动预置可运行 `python3 scripts/prepare_desktop_runtime.py linux --arch x64`（带 SHA-256 校验）。0.4.0 起沙箱分卷改为外置托管在 GitHub Release（不再进 Git 仓库）：**日常构建请使用 `bash scripts/build_frontend.sh <platform>`**，它会在 `flutter build` 前自动按目标平台下载/校验/暂存所需沙箱分卷，打出的安装包内置完整离线 Ubuntu（用户安装后初始化零下载）。若绕过该脚本直接跑 `flutter` 命令构建或调试，请先手动执行一次 `python3 scripts/stage_sandbox_assets.py android --target-platform android-arm64`（或对应平台），也可加 `TGA_SANDBOX_LOCAL_PARTS_DIR=<本地分卷目录>` 走纯本地分卷。

## 目录结构

- `backend/`：Python 运行时、本地 HF/GGUF 推理、记忆维度与工具沙箱、`voice/`（ASR 缓存与全双工实时会话引擎）、协议入口与回归测试。
- `harness/`：命令行、教师采集、蒸馏编排、基座下载与版本一致性校验。
- `im/`：对话大脑、记忆存储、提醒、IM 网关（`/api/asr` 共享缓存转写）与加密中继。
- `training/`：真实 PEFT LoRA SFT 训练器、合并晋升流水线与内置种子语料 `persona_seed.jsonl`。
- `frontend/`：Flutter 客户端、`lib/voice/realtime_voice_engine.dart` 端侧实时语音状态机、`tga_glass.dart` 高透玻璃令牌层与守卫测试。
