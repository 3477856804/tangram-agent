# 内置沙箱推理 / 训练实测基线（2026-12-12 更新）

## 0.0.48：可停止生成、训练后换权重与沙箱启动缓存（2026-12-12）

环境与 0.0.46 相同：云电脑 x86_64、2 vCPU 配额、约 3.8 GiB RAM、
proot 5.1.0、Alpine 3.20.3。原固定目录和 rootfs 在本轮开始时随云电脑
重建丢失；已重新克隆仓库、从缓存恢复 rootfs，并复用 `/workspace` 中的
llama.cpp 工具链与 ccache。下列数据均为本轮真实执行，不是理论估算。

### 本轮修复

- 聊天“停止”不再只取消 UI 订阅：新增独立 `generation_cancel` 控制域，
  直接调用 `LlamaEngine.cancelGeneration()`；Provider 不等待原 chat 请求
  即关闭事件流，控制器保留已生成文本并落盘。零 token 时移除空助手占位，
  取消的残缺回复不进入长期记忆。
- `LocalInferenceResult.cancelled` 区分主动停止和推理故障；原生流抛出的
  取消异常也按停止处理。生成期间拒绝并发第二轮，`dispose()` 等待旧流退出，
  加载纪元防止失效加载在模型切换后写回旧路径。
- `model_route.activate` 与 `train_sft(activate:true)` 在注册表切换后释放
  已加载的旧 GGUF；下一轮聊天按新路径重新加载，不会继续复用旧引擎。
- 沙箱工作区绑定按 `workspace_mappings.json` 的 mtime+size 缓存，六个持久
  缓存目录与基础目录每进程只确保一次；映射保存后签名变化即失效。
  ccache 是否存在仍动态检查，避免首次安装后漏用。
- 输入区生成中显示统一品牌玻璃停止键；未给 Super Agent、插件或沙箱新增页面。
- 全量回归发现下载失败状态可能早于坏目标清理发布。现改为先删除未完成
  合并文件，再发布 `failed` 终态；清理期间收到取消则保留 `cancelled`。

### 下载与推理

- 在 Alpine 内通过 curl + HTTP/1.1、经可用代理和 hf-mirror 重新下载
  `stories260K-r48.gguf`：**1,185,376 B**，墙钟 **6,677 ms**，RUSAGE
  峰值 **12,820 KiB**；SHA-256
  `270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d`。
  首次直连 Hugging Face 出现 TLS EOF，未计为成功样本。
- 同一可移植工具链，prompt 5 tokens、生成上限 64（实际 63）、ctx512、
  batch/ubatch 128、1 线程、`--no-warmup`，连续 5 次：

| 次数 | 整进程墙钟 | 加载 | prompt | 生成速度 | RUSAGE 峰值 |
|---|---:|---:|---:|---:|---:|
| 1（冷） | 315.42 ms | 10.92 ms | 7.62 ms | 1,673.62 tok/s | 19,188 KiB |
| 2 | 164.82 ms | 2.07 ms | 1.58 ms | 2,529.10 tok/s | 19,420 KiB |
| 3 | 114.33 ms | 2.18 ms | 1.55 ms | 2,415.00 tok/s | 19,420 KiB |
| 4 | 114.30 ms | 2.09 ms | 1.45 ms | 2,337.23 tok/s | 19,520 KiB |
| 5 | 114.27 ms | 2.02 ms | 1.25 ms | 2,253.06 tok/s | 19,520 KiB |

  后四次墙钟中位数 **114.32 ms**，生成速度中位数 **2,376.12 tok/s**。
  该 CLI 数字只包含短 prompt/短生成，不代表 App 首 token 或长对话速度。

### 训练、回载与激活闭环

- 与 0.0.46 同口径：`corpus-small.txt` **30,580 B / 140 条**，ctx256、
  batch/ubatch16、1 线程、1 epoch、学习率 0.0001，经项目
  `LocalTrainer.run()` 执行。训练器耗时 **49,235 ms**，安装 **0 ms**，
  final loss **0.47306**，`/proc` 进程树 25 ms 采样峰值 **25,912 KiB**。
  外层 Flutter live 测试总墙钟 **63,591 ms**，其 RUSAGE 峰值
  **712,844 KiB** 包含 Dart 测试进程，不能当作训练器内存。
- 产物 `sft-1797068671589.gguf`：**1,202,400 B**，SHA-256
  `25e6f05593a6745e242f042be5a4a0ef63e4b5d97f1064a4440c433422b1be86`。
  llamadart 真实回载：load **248 ms**，引擎 TTFT **32.143 ms**，
  prompt **4,564.29 tok/s**，生成 **1,971.41 tok/s**（48 tokens），
  Dart 进程当前 RSS **203,337,728 B**。
- 另用 24 条样本执行 `train_sft → activate:true → 释放旧引擎 → 重新加载
  新产物 → 推理`：训练 **7,588 ms**，采样峰值 **25,188 KiB**，
  final loss **1.26774**，产物 `sft-1797069101446.gguf`；激活后
  `loadedPath` 先清空，重新加载/推理返回的 `modelPath` 与产物完全一致。
  这次 8-token 首次推理含新权重加载，外层记录 **2,274 ms / 258.58 tok/s**，
  不能与上述已加载后的 48-token 解码速度混用。

### 停止生成实测

- 真实 260K GGUF、最大 512 tokens：生成 300 ms 后调用
  `LocalInference.cancelGeneration()`，请求在 **307 ms** 内以
  `cancelled:true` 返回，保留 **350 字符 / 22 个增量块**；随后同一引擎
  普通请求成功，未被取消状态污染。
- 真实 `EmbeddedBackend` 并发 `agent_command` 与 `generation_cancel`：
  控制响应 **169 ms**，聊天返回 `cancelled:true`、
  `engine:local-cancelled`，证明取消没有排在原 chat 请求之后。
- 沙箱连续 12 次 `proot /bin/sh -c true`（预热 2 次、统计 10 次）：
  中位数 **12.65 ms**、均值 **11.57 ms**、范围 **3.82–20.31 ms**。
  该数据只覆盖 proot 轻量命令，不含 Dart 初始化、模型加载或软件安装；
  本轮没有同机旧实现的逐项对照，因此不把缓存声明为具体百分比提速。

### 最终回归

- Python：**165 passed / 4 skipped**；架构一致性 conformance：**30/30**。
- `flutter analyze --no-pub`：**No issues found**。
- Flutter 全量：**627 passed / 7 skipped / 0 failed**。首轮为 626 passed、
  1 failed，定位到上述下载终态竞态；修复后相关 55 项定向测试及完整套件
  均通过。真实模型取消、冷启动和训练激活 live 测试另行显式开启执行，
  不计入默认 opt-in skip 数量。

当前上游训练仍是**全参数 SFT GGUF，不是 LoRA adapter**。以上均为云电脑
x86_64/proot 数据，不是 Android 真机；本轮未做 PocketPal 同设备 A/B，
因此不宣称启动、首 token、生成速度或内存已超越对方。

## 0.0.47：主/辅 GGUF 识别、分片完整性与真实训练复核（2026-12-12）

### 截图故障定位

- 用户截图加载失败的文件为 `Qwen4-35B-A3B-GGUF-mtp-Qwen4-35B-A3B-Q5_K.gguf`，
  **1,685,523,936 B**。该大小与 unsloth/Qwen4-35B-A3B-GGUF 仓库
  `MTP/mtp-Qwen4-35B-A3B-Q5_K.gguf` 完全一致。
- 下载真实文件头并解析：GGUF v3、架构 `qwen4exp`、**32 个张量**、
  `block_count=41`、`nextn_predict_layers=1`，张量仅含 `token_embd`、
  `output`、`blk.40` 及 `blk.40.nextn.*`。这是 **MTP 多 token 预测辅助权重**，
  不是可独立聊天的完整主模型；不是简单的下载长度错误。
- 同仓库主模型即使最小的 IQ1 量化，两个分片合计也约 **21 GB**；Q8 两个分片
  合计约 **60 GB**。多数手机首先会遇到权重内存/映射门槛，不能只靠降低
  batch 或上下文解决。
- 检查 App 内置 llamadart v0.9.0 的 Android ARM64 与 Linux x64 `libllama.so`，
  均含 `llama_model_qwen4exp` 符号；沙箱固定 llama.cpp 也包含该架构。
  因此不能把这次 MTP 误选直接归因为“引擎完全不支持 Qwen4”。

### 代码修复与实测

- 新增纯 Dart GGUF v2/v3 元数据/张量名预检：区分主模型、MTP/DFlash、
  mmproj、后续分片；中间分片直接拒绝，首片会核对全部分片存在且非空。
- 注册表保留辅助文件用于投影/后续投机解码，但不放入聊天主模型选择器，
  也不能被 `setSelected` 保存为当前模型。模型商店和 Hugging Face 列表将
  主模型排在前面，显示真实用途；MTP 下载完成后不再显示“运行”。
- 权重超过设备/沙箱可见总内存时，在反复加载前给出明确建议；分片模型按
  全部同组分片累加体积。未知内存不猜测，仍交给 mmap/引擎尝试。
- 修复失败下载可能遗留同名完整目标的问题：非 `done` 任务删除 target，
  `.partN` 保留续传。普通单流/Range 长度、SHA-256 校验保持启用。
- 预检初版逐个异步读取 tokenizer 字符串，真实 MTP 在约 25 万词表上超过
  45 秒。改为 1 MiB 缓冲的同步解析、无关大数组跳读后，同一真实文件
  **首次预检 133 ms、第二次 `LocalInference.load()` 59 ms**，均在启动引擎前
  返回“辅助草稿，不是完整主模型”。调试探针已移除。
- Hugging Face 文件卡片改为统一轻量液态玻璃，320 px 窄屏组件测试无溢出；
  插件内核、Super Agent、沙箱未新增操作页。

### 沙箱优化与推理数据

环境与前两轮一致：Ubuntu 24.04 x86_64、**2 vCPU / 4 GiB cgroup**、
proot 5.1.0、Alpine 3.20.3；llama.cpp 固定
`2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737`，`GGML_NATIVE=OFF`、
CPU 全变体、`-j1`。本轮重新构建 **407/407** 目标，含下载/解包墙钟
**3,332.75 s**，GNU time 峰值 **615,240 KiB**；这是冷构建，不是增量耗时。

- 继续使用清华 Alpine 镜像和持久 APK 缓存：**53 包 / 105,140,862 B**。
  删除 `cmake/ninja` 后 `apk add --no-network` 成功，**3.66 s / 55,624 KiB**。
- 持久 ccache：删除单个 `finetune.cpp.o` 后重建，**1/1 direct hit、0 miss**，
  含重链接 **0.88 s**。
- `stories260K`，1,185,376 B，SHA-256
  `270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d`。
  prompt `Once upon a time`、请求 64 tokens、ctx 512、batch/ubatch 128、
  1 线程、seed 42、temp 0、关闭 warmup/prompt 回显，5 次独立进程中位数：

| 指标 | 0.0.47 | 0.0.45 同口径参考 |
|---|---:|---:|
| 整进程墙钟 | **118.749 ms** | 111.74 ms |
| TTFT（启动到首个生成字节） | **73.058 ms** | 40.45 ms |
| prompt 处理 | **3,311.26 tok/s** | 3,467.41 tok/s |
| 生成速度 | **2,162.27 tok/s** | 1,053.48 tok/s |
| 宿主 GNU time 峰值 RSS | **19,704 KiB** | 16,796 KiB |

  本轮 5 次范围：墙钟 113.165–169.167 ms、TTFT 70.666–106.104 ms、
  生成 1,686.93–2,418.43 tok/s、RSS 19,688–19,988 KiB。每次在 **63 个
  生成 runs** 后遇 EOS，并非都生成 64 token。跨轮调度差异较大，不能把
  单次中位数提升解释为代码优化；TTFT 含 proot/加载/prompt/管道调度。

### 真实训练与 App 内推理

- 语料为 TinyShakespeare 前 **30,580 B / 18,931 tokens**；260K 基底、
  ctx 256、batch/ubatch 16、1 线程、1 epoch、lr `1e-4`、无验证集。
- 两次独立 SFT 均成功：墙钟 **38.074 s / 37.420 s**，宿主峰值
  **24,172 / 24,320 KiB**；各解析 **2,320** 个训练回调，最终累计 loss
  **3.89023 ± 0.01419**、accuracy **16.69 ± 0.19%**。累计值不是最后一个
  微批的独立 loss/acc。
- 两次产物均 **1,202,400 B** 且 SHA-256 相同：
  `1453ad001ad51b323d4c6670351c206016a75a24fcb8b790ca851fa270370354`。
  第一次产物已回载并生成 63 runs，约 **2,093.23 tok/s**；只证明可训练、
  可落盘、可加载，不证明小语料带来质量提升。当前仍是全参数 SFT GGUF，
  不是 LoRA adapter。
- 另用项目自己的 `LocalInference` 和 llamadart Linux x64 运行时加载
  `stories260K-r47.gguf`：加载墙钟 **641 ms**（含测试初始化），随后
  **48 completion tokens / 7 delta chunks**，首 delta **141.793 ms**，
  引擎 TTFT **31.681 ms**、生成 **1,948.37 tok/s**、prompt
  **4,641.86 tok/s**，`token_source=engine_usage`。Flutter 测试进程
  max RSS **203,227,136 B（约 193.8 MiB）**，包含 Dart/测试/原生运行时，
  不能与沙箱 CLI 的 19.3 MiB 直接比较。
- 原始沙箱 JSON：`/home/trae/tga-sandbox/data/benchmark-0.0.47-sandbox.json`；
  App 日志：`/home/trae/tga-sandbox/data/local-inference-0.0.47.log`
  （均未入库）。BusyBox time 的 RSS 在本环境经 16 MiB 逐页写入探针确认
  放大 4 倍，报告采用宿主 GNU time/校正后的 wait4 口径。

### 回归与对标限制

- Python **165 passed / 4 skipped**；conformance **30/30**。
- 新增/更新 GGUF 预检、注册表角色、下载失败清理、模型玻璃卡片等测试；
  改动涉及的 13 个 Dart 文件 `flutter analyze` **0 issues**。
- Flutter 全量 **620 passed / 7 skipped / 0 failed**；其中 2 个 skip 是
  默认未开启的真实 MTP/模型样本 opt-in 测试，已在设置样本路径时实际运行。
  另以 `TGA_TEST_MTP_HEAD` 跑通真实 MTP `LocalInference.load()` 拦截，
  以 `TGA_LIVE=1` 跑通真实小模型加载、流式生成和 engine usage 校验。
- 尚未进行 Android 真机验证，也未做 PocketPal 同机、同模型、同量化 A/B；
  因此不能宣称启动、TTFT、速度或内存已超过 PocketPal。x86_64 云电脑
  小模型数据不能外推到手机 ARM64 或 35B 大模型。

## 0.0.46：可移植 CPU 后端、真实取消与精确请求裁剪（2026-12-11）

### 环境与本轮排障

- 云电脑 x86_64，cgroup **2 vCPU / 200000/100000**、约 **3.8 GiB RAM**；
  proot 5.1.0 + Alpine 3.20.3，Flutter 3.50.0 / Dart 3.14。
- 固定 llama.cpp 仍为 `2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737`。
  本轮开始时固定仓库目录再次丢失，重新克隆后确认远端已有 0.0.45；
  Python 基线 **165 passed / 4 skipped**，Flutter 基线 **600 passed / 5 skipped**。
- 旧工具在加载模型时 `SIGILL`（退出 132）。根因是 `GGML_NATIVE=ON`
  把编译机指令集写入产物。已改为 `GGML_NATIVE=OFF`、
  `GGML_BACKEND_DL=ON`、`GGML_CPU_ALL_VARIANTS=ON`，并加入
  `toolchainRevision=cpu-dispatch-r1`；旧的单字段 `BUILD_INFO` 不再被当作就绪。
  CPU 后端同时复制到工具目录和 `lib/`，因为上游默认从可执行文件目录/cwd
  搜索动态后端，而不是只查 `LD_LIBRARY_PATH`。

### 沙箱优化：持久 ccache 与真实冷热构建

安装脚本检测到 ccache 后设置 `CCACHE_DIR=/workspace/cache/ccache`、
`CCACHE_BASEDIR=/workspace`、`CCACHE_COMPILERCHECK=content` 和
`time_macros/include_file_mtime/include_file_ctime` sloppiness；没有 ccache
时仍走原构建路径。默认编译并发保持 **1**，`TANGRAM_SANDBOX_BUILD_JOBS`
仅用于显式覆盖。

| 构建场景 | 实测耗时 / 资源 | 说明 |
| --- | ---: | --- |
| 首次冷编译，单任务 | **1,806.17 s 后超时**，外层 RUSAGE 峰值 556,240 KiB | 403 个目标中完成 383 个；不是编译错误 |
| 双任务续跑 | **14.46 s 后失败** | `ccache` 子进程 signal 11；恢复单任务，未将并行作为优化成果 |
| 单任务续跑至成功 | **1,667.64 s**；外层墙钟 1,673.96 s、峰值 606,988 KiB | 完成剩余对象、14 个 x86 CPU 后端及四个工具，`TGA_TRAINER_READY` |
| ccache 命中恢复 1 个小对象并重链接 x64 后端 | **1.00 s**，外层峰值 12,772 KiB | 沙箱内计数 **1/1 direct hit、0 miss** |

首次全 variant 成本较高，但它是一次性重建；日常 `ensureTrainer` 命中
`BUILD_INFO` 后安装耗时为 **0 ms**。下轮应复用已验证工具链，只有修改
编译参数或上游 commit 时才支付重建成本。外层 RUSAGE 是测试/进程树口径，
不等于单个编译器内部峰值。

### 沙箱内下载、推理与训练

模型仍为 `stories260K-r46.gguf`，**1,185,376 B**，SHA-256
`270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d`。
以下耗时由宿主机 Python `resource/RUSAGE_CHILDREN` 包裹 proot 进程测得；
RSS 是该次外层子进程的历史最大值。

| 项目 | 结果 |
| --- | --- |
| proot 内 curl 下载 | **5.89 s / 13,048 KiB**，哈希一致 |
| 可移植工具推理，prompt 5、生成 32、1 线程 | load **2.15 ms**；prompt **2,732.24 tok/s**；生成 **2,501.82 tok/s**；整进程 **0.125 s / 19,652 KiB** |
| SFT 产物回载推理 | load **1.94 ms**；prompt **3,207.18 tok/s**；生成 **2,436.34 tok/s**；整进程 **0.104 s / 19,676 KiB** |
| 常规 SFT：30,580 B / 140 条、ctx 256、batch 16、1 线程、1 epoch | **42,570 ms**，安装 **0 ms**，最终 loss **0.47306**；`/proc` 进程树采样峰值 **26,496 KiB**，来源 `proc_tree_sampled` |
| 上述训练的 Flutter live 测试外层 | **49.70 s / RUSAGE 峰值 555,380 KiB**，包含 Dart 测试进程，不能当作训练器 RSS |
| 激活闭环：24 条样本、同上下文/轮次 | 训练 **4,213 ms**、loss **1.26774**、采样峰值 **26,000 KiB**；`activated:true`，注册表选中路径与报告一致 |

常规产物 `sft-1796985432943.gguf` 为 **1,202,400 B**，SHA-256
`25e6f05593a6745e242f042be5a4a0ef63e4b5d97f1064a4440c433422b1be86`；
激活产物 `sft-1796985600535.gguf` 的 SHA-256 为
`fc7dbcd0c029db79096f241d644353300eb5e0d2c1172d8fef680904b9026dfc`。
上游当前保存的仍是**全参数 SFT GGUF，不是 LoRA adapter**，不把它改称 LoRA。

### 真实化修复与实测

- **请求裁剪断链**：上轮计算了 `safeUser`，实际用户消息却仍发送原始
  `text`。本轮把预处理结果统一传入 `buildLocalChatMessages`，并返回
  `system_trimmed/user_trimmed`。真实 260K + 超长中文输入测得
  `user_trimmed=true`、引擎 usage **742 prompt tokens / 24 completion tokens**，
  请求成功，无 `prompt too long`；首 delta **247.97 ms**、引擎 TTFT
  **241.50 ms**、生成 **953.52 tok/s**，Dart 进程 RSS **212,385,792 B**。
  普通短请求首 delta **221.30 ms**、TTFT **48.10 ms**、
  **1,446.52 tok/s**、RSS **199,294,976 B**，`token_source=engine_usage`。
  128 ctx 下预留随上下文收缩，单元测试验证系统+用户文本不超过预算。
- **下载取消名不副实**：`cancel()` 现在强制关闭该任务的 HTTP 客户端，
  防止迟到的响应把 cancelled 改回 done；终态写 `finishedAt`，取消/长度
  失败不保留可误加载的完整目标。启动时创建 `downloads/`，修复新测试工作区
  sidecar 写入失败；已知总长度与合并文件不一致会判失败。
- **分片完整性**：分片必须达到精确区间长度，超长分片删除重下；只有探测到
  `Accept-Ranges: bytes` 才启用并行，`expectedBytes` 不再被误当成 Range 能力。
  本地真实 HTTP 测试覆盖慢速取消、截断响应和 2 MiB+17 B 的 Range 合并/SHA-256。
- **液态玻璃**：附件菜单改为透明路由 + `TgaLiquidGlass(radius:26)`，
  分区按钮、图片/文件项和关闭键统一玻璃表面与 InkWell；拍照真实回调测试通过。
  未新增插件、Super agent 或沙箱操作页。
- **回归**：Python 改后 **165 passed / 4 skipped**；Flutter 最终
  **607 passed / 6 skipped**，`flutter analyze` 无问题。新增的真实 HTTP、
  消息构造、128 ctx、玻璃附件菜单和工具链修订测试均包含在上述计数中；
  opt-in live 测试默认跳过，本轮分别实际运行了推理/长输入、训练、激活和
  工具链安装入口。
- **对标**：再次核对 PocketPal README，其重点是 GGUF/HF 下载、tokens/s 与
  内存基准、CPU/GPU/NPU 后端及工具调用。本轮补齐了真实取消、分片校验、
  请求级裁剪和可移植后端，但**没有同设备 PocketPal A/B，也没有 Android
  ARM64 数据，不能据此宣称启动、TTFT、速度或内存已超越对方**。

---

## 0.0.45：可恢复 apk 缓存、进程树资源计量与超时清理（2026-12-11）

### 环境与口径

- 新云电脑 x86_64，**2 vCPU / 4 GiB cgroup**，proot 5.1.0、Alpine 3.20.3；
  本轮重新克隆仓库、下载 Flutter 3.50.0，并重建沙箱和 llama.cpp 固定版
  `2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737`，未假定上轮磁盘缓存仍存在。
- `stories260K.gguf`：1,185,376 B，SHA-256
  `270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d`；
  `stories15M-q8_0.gguf`：SHA-256
  `2eda49203f2f044f3dddf29a7dd7cc861ef5a0340f518a19613d73ba6d9c06b6`。
  模型经 `hf-mirror.com` 下载并核对哈希。
- 推理统一为当前默认 **1 线程**、prompt `Once upon a time`、生成 64 tokens、
  ctx 512、batch/ubatch 128、seed 42、temp 0、关闭 warmup 和 prompt 回显；
  5 次中位数。TTFT 从启动到首个非空 stdout，包含进程/proot/模型加载；
  RSS 用宿主 `/usr/bin/time -v` 的整进程最大 RSS。原始结果保存在本机
  `/home/trae/tga-sandbox/data/benchmark-0.0.45-t1.json`（未入库）。

### 沙箱优化与真实资源数据

- 安装器把 apk 索引和依赖包放到 `/workspace/cache/apk`。实测
  `apk add --cache-dir` 本身**不会保存全部安装包**，因此增加
  `apk cache download`；完整工具链缓存为 **54 个 apk / 103 MiB**，
  首次填充约 **5.79 s**。
- 删除 `cmake + ninja` 后执行 `apk add --no-network`，可完全从持久缓存恢复；
  该次命令墙钟 **2.26 s**、宿主峰值 RSS **55,752 KiB（54.4 MiB）**。
  这证明缓存包可用，不代表每次完整工具链安装都只需 2.26 s。
- `ProotSandbox.run()` 每 100 ms 汇总根进程及 `/proc` 子孙 VmRSS，返回
  `resources.peak_rss_kib/samples/scope`。这是**进程树采样峰值**，可能漏掉
  采样间隙的瞬时分配，不是 wait4 精确 maxrss；进程退出过快或 `/proc`
  暂不可读时可能为 0，调用方不得解释成“零内存”。
- 超时不再只杀 proot 根进程，而是按 `/proc` 父子关系请求 SIGKILL 整棵树，
  并固定返回 `exit_code=124`、`timed_out=true`，避免残留结束 marker 把超时
  误判为 0。真实 `sleep 30 & child=$!; wait $child` 在 800 ms 后超时：
  请求终止 3 个进程，guest 子进程随后消失，采样峰值 1,276 KiB。
- proot `/bin/true` 15 次：中位 **4.06 ms**、p95 **4.21 ms**（上轮 3.6/4.0 ms，
  新实例略有波动，不视为退化结论）。

### 真实推理结果（1 线程、64 tokens、5 次中位数）

| 模型 | 整进程墙钟 | TTFT | prompt 处理 | 生成速度 | 峰值 RSS |
|---|---:|---:|---:|---:|---:|
| stories260K | 111.74 ms | 40.45 ms | 3,467.41 tok/s | **1,053.48 tok/s** | **16,796 KiB / 16.4 MiB** |
| stories15M Q8_0 | 431.91 ms | 202.91 ms | 869.11 tok/s | **305.06 tok/s** | **66,968 KiB / 65.4 MiB** |

同一环境早先按旧 2 线程口径跑过一轮，受宿主调度影响出现 56.42 tok/s 的中位数
和很大的 run 间差异；`cpu.stat` 显示 `nr_throttled=0`，因此不能归因于 cgroup
限流。该轮只作为异常波动记录，不用于宣称线程优化。上表是当前默认 1 线程、
无并行编译时的可比基线；与 0.0.44 的 32-token 测试不是同一生成长度，不能直接
作跨轮涨跌百分比。

### 真实训练、参数接通和产物回载

- 修复 `train_sft` 声明了 `learning_rate`、实际却固定 `1e-4` 的断链；现在参数
  从 API 传入并校验 `(0, 0.1]`，NaN/无穷/越界在下载和安装前直接拒绝。
- 使用项目自己的 `LocalTrainer.run()`：260K 基底、固定英文故事烟雾语料
  **1,039 B**、ctx 128、batch 16、1 epoch、**1 线程**、lr `1e-5`，
  安装耗时 0 ms。训练器墙钟 **209 ms**，返回 16 个 loss 记录点，
  最终 loss **1.85458**；进程树采样峰值 **22,280 KiB / 21.8 MiB**，
  `rss_source=proc_tree_sampled`。上游未输出精确 maxrss，因此
  `peak_rss_kib` 仍为 `null`，没有用采样值冒充精确值。
- 外层 Flutter live 测试 GNU time：墙钟 **3.13 s**、user 3.30 s / system 0.90 s、
  峰值 **554,872 KiB**；这是 Dart 测试进程树（含 Flutter VM），不能与训练器
  内部 RSS 直接比较。
- 产物 `sft-1796959966634.gguf`，**1,202,400 B**，SHA-256
  `28a918f6692908525b2aac86b1942bdbec1113427a758a3220bc175cf718a5ce`。
  已在 proot 内用 guest 路径 `/mnt/tga-data/...` 成功重新加载并生成 47 tokens；
  单次生成约 847.60 tok/s，只证明 GGUF 可回载执行。
- 这是**全参数 SFT GGUF，不是 LoRA adapter**；小语料、短训练只验证链路，
  不宣称模型已经学会内容或质量优于基底。

### UI 与验证

- Muse 六个功能 Tab 的 Library 网格不再固定宽高比：按真实文案、文字缩放和
  可用宽度计算卡片高度，最多两行；菜单和功能入口补 ValueKey/语义。
  新增测试覆盖六个 Tab 的真实菜单/回调，以及 320 px 宽、1.6 倍字体下资源库
  三个真实入口的滚动可达和无溢出。插件内核、Super Agent、沙箱仍未新增操作页。
- 合并远端 `04f43ee` 前 Python 为 **163 passed / 4 skipped**；合并后最终
  **165 passed / 4 skipped**；conformance **30/30**；合并后 Flutter 全量
  **600 passed / 5 skipped**（合并前本轮代码为 597 passed / 4 skipped）；
  玻璃性能守卫 **10/10**。本轮涉及的 9 个 Dart 文件 `flutter analyze`
  **0 issues**，`git diff --check` 通过。
- 参考 PocketPal 当前 README 的 tokens/s + memory benchmark、Hugging Face
  模型下载及 CPU/GPU/NPU 回退方向；本轮只落实可复现资源口径和真实训练闭环，
  未复制其界面或声称完成 GPU/NPU 适配。
- 尚未做 PocketPal 同机、同模型 A/B，因此不能宣称启动、TTFT、速度或内存已经
  超过对方；本机数据仅构成后续对比基线。`/proc` 按进程 RSS 求和而非 PSS，
  共享库页可能在多个进程间重复计入。

## 0.0.44：真流式、精确上下文与训练切换闭环（2026-12-10）

### 环境与本轮口径

- 云电脑 x86_64，cgroup 限制 **2 vCPU / 200000/100000**，约 **3.8 GiB RAM**；
  Flutter 3.50.0 / Dart 3.14，proot 5.1.0 + Alpine 3.20.3。
- llama.cpp 固定 `2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737`；Dart 端使用
  `llamadart 0.19.0`，Linux x64 原生运行时仅用于本机测试，未提交。
- 本轮重新下载 `stories260K.gguf`：**1,185,376 B**，SHA-256
  `270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d`。
  Hugging Face 直连 TLS 失败后改用 `hf-mirror.com`；宿主机下载 **3.89 s**、
  峰值 RSS **14,644 KiB**，随后在 proot 沙箱内再次下载同一文件 **3.39 s**、
  峰值 RSS **8,456 KiB**，两份哈希一致。下载/推理主口径均以沙箱内这份为准。
  另用 `stories15M-q8_0.gguf`（26,671,328 B）做隔离线程基准。
- 以下均为云电脑 x86_64 的小模型数据，**不是 Android/iOS 真机或大模型成绩**；
  Dart 进程 RSS 包含 Flutter 测试虚拟机，不能与 llama-cli 进程直接比较。

### 沙箱优化：proot 内默认单线程

无并行编译/测试干扰，使用同一 15M Q8_0、prompt 32 / generation 32、5 次重复：

| 推理线程 | prompt 处理 | 生成速度 | 整进程墙钟 / 峰值 RSS |
| ---: | ---: | ---: | ---: |
| **1** | **5,317.25 ± 104.13 tok/s** | **346.33 ± 7.54 tok/s** | **0.65 s / 63,968 KiB** |
| 2 | 884.56 ± 494.81 tok/s | 266.96 ± 141.69 tok/s | 1.47 s / 63,760 KiB |

因此 `TANGRAM_SANDBOX_THREADS` 未显式设置时默认 **1**；需要本机扫描时仍可覆盖。
训练线程继续由 `TANGRAM_SANDBOX_TRAIN_THREADS` 独立控制。早期与编译并发的
数据不作为本轮对比基线。依赖缓存、清华 apk/PyPI 与 npmmirror 沿用 0.0.43。

### 真实下载模型的沙箱推理

新下载的 260K 在 proot 内通过项目同一套 `llama-completion` 动态库执行，
prompt 5 tokens、生成 32 tokens、context 512、batch/ubatch 128、1 线程：

| 模型 | load time | prompt 处理 | 31 次生成 | 整进程墙钟 / 峰值 RSS |
| --- | ---: | ---: | ---: | ---: |
| stories260K（沙箱内下载） | 6.60 ms | 881.68 tok/s | **1,236.34 tok/s** | **0.12 s / 16,252 KiB** |
| 本轮 SFT 产物 | 3.68 ms | 1,571.34 tok/s | **502.79 tok/s** | **0.11 s / 15,860 KiB** |

宿主机下载的同哈希副本另测得 load 3.10 ms、prompt 1,941.75 tok/s、
生成 487.68 tok/s、整进程 0.11 s / 15,832 KiB；单次小模型计时受调度影响，
这些数值只作本轮基线，不代表稳定的跨轮提升。

### Dart 真流式与资源指标

`LocalInference.infer()` 改为消费引擎 `create()` 的真实 chunk，不再等
`complete()` 后模拟输出；`EmbeddedBackend` 收到本地 delta 立即发出
`stream_token`，且已发真实本地分片时不再补整段 24 字打字机。
usage 优先采用引擎值，其次 native perf，最后才明确标记为字符估算；指标包含
首 delta、引擎 TTFT、prompt/eval 耗时、真实 token 数、速率与进程 RSS。

真实 GGUF、最多 48 tokens 的 Dart 实测如下。测试期间存在其他编译负载，
只用于验证功能和记录下次同口径基线，不与隔离的 llama-bench 比快慢：

| 模型 / 配置 | 加载墙钟 | 首 delta | 引擎 TTFT | 生成速度 | Dart 进程峰值 RSS | delta 块数 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 15M Q8_0 / 2 线程 | 419 ms | 449.53 ms | 340.67 ms | 65.06 tok/s | 241,823,744 B | 7 |
| 15M Q8_0 / 1 线程 | 305 ms | 127.87 ms | 41.65 ms | 591.17 tok/s | 276,918,272 B | 8 |
| 已训练 SFT / 2 线程 | 366 ms | 223.27 ms | 89.28 ms | 1,563.72 tok/s | 198,041,600 B | 7 |
| 260K / 1 线程，最终无并行编译复测 | 189 ms | 120.65 ms | 29.96 ms | 3,274.66 tok/s | 198,430,720 B | 7 |

以上 `token_source` 均为 `engine_usage`。另通过真实 `chat` action 验证
**12 个 concise 流式事件**拼接与最终回复完全一致；完整中文默认系统提示 +
260K 曾因上下文超限失败，加入模型自身 tokenizer 的精确预算和聊天模板预留后，
真实长系统提示对话已成功。加载失败会释放引擎，fallback 到 512/128 后 planner
同步实际 context/threads，不再沿用过期预算。

### 真实训练、激活与产物回载

- 语料：`corpus-small.txt`，**30,580 B / 140 条**；基底为 260K。
  context 256、batch/ubatch 16、1 线程、1 epoch、学习率 `1e-4`。
- 首次冷准备：安装/编译 **911,768 ms**，训练 **20,687 ms**，最终 loss
  **0.47306**；整个 Flutter live 测试 GNU time 墙钟 **15 min 39.64 s**、
  user 593.69 s / system 165.46 s、峰值 **710,484 KiB**。
- 本轮缓存工具链复跑：训练器 **20,663 ms**、安装 **0 ms**、最终 loss
  **0.47306**，产物 `sft-1796896830071.gguf`，**1,202,400 B**，SHA-256
  `25e6f05593a6745e242f042be5a4a0ef63e4b5d97f1064a4440c433422b1be86`。
  外层 Flutter 测试墙钟 **26.67 s**、user 21.42 s / system 4.30 s、
  峰值 **814,968 KiB**；这是整个测试进程树读数，不是训练器内部 RSS。
- 另一次真实 `distill` → `train_sft` → `activate:true` 闭环：产物
  `sft-1796896313175.gguf`，训练 **2,235 ms**、最终 loss **1.26774**，
  `activated:true`、`selected_id=local:sft-1796896313175.gguf`。
  注册表选中路径与 `training/last_run.json.model_path` 一致；报告只在路径
  完全匹配且训练成功时回写激活状态，不会误标其他模型。
- 训练器没有从日志解析到自身峰值 RSS 时保持 `peak_rss_kib=null`，
  未虚构数值。当前上游保存的是**全参数 SFT GGUF，不是 LoRA adapter**；
  本轮证明真实训练、落盘、激活、切换和回载，不用 260K 的输出宣称回答质量。

### 液态玻璃、测试与对标

- 既有聊天模型选择弹层改为透明路由 + `TgaLiquidGlass(radius: 26)`，
  模型行使用统一玻璃表面、选中描边和动态高亮；真实选择与添加模型回调不变，
  新增 widget 回归验证选中图标与点击返回值。没有新增插件内核、Super agent
  或内置沙箱操作页。
- Python 基线 **163 passed / 4 skipped**，改后复跑 **163 passed / 4 skipped**；
  Flutter 初始全量 **589 passed / 2 failed / 2 skipped**（旧线程断言与当前
  策略不符），更新策略和断言后最终 **592 passed / 4 skipped**，
  `flutter analyze` **No issues found**。新增 4 个 opt-in live 测试文件，
  默认跳过且可编译；普通测试新增精确裁剪、激活报告和玻璃选择器覆盖。
- 参考 PocketPal 当前公开 README：其 GGUF 本地聊天、HF 下载、tokens/s 与
  内存基准、CPU/GPU/NPU 回退是成熟方向；本轮补齐真实流式用量和请求指标。
  TGA 的差异化仍是内置沙箱就地训练及训练后直接切换。**本轮未做同设备
  PocketPal A/B，也没有 Android ARM64 数据，因此不宣称启动、TTFT、速度或
  内存已优于对方**；下轮优先补真机同模型冷启动/首 token/峰值内存对照。

---

## 0.0.43：依赖恢复、玻璃点击修复与可复现指标（2026-12-10）

### 本轮环境与口径

- 云电脑 x86_64，cgroup 限制 **2 vCPU / 4 GiB RAM**；宿主机无 Flutter/proot/模型缓存，
  本轮重新安装 Flutter 3.50.0、proot 5.1.0、Alpine 3.20.3 与编译工具链。
- 沙箱：proot + Alpine rootfs，清华 TUNA apk 源；llama.cpp 固定
  `2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737`，GCC 13.2.1，单任务编译。
- 模型：`stories260K.gguf`（1,185,376 B，SHA-256
  `270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d`）与
  `stories15M-q8_0.gguf`（26,671,328 B，SHA-256
  `2eda49203f2f044f3dddf29a7dd7cc861ef5a0340f518a19613d73ba6d9c06b6`）。
- 推理统一：prompt `Once upon a time`（5 tokens），生成 64 tokens，2 线程，
  context 512、batch/ubatch 128，seed 42，temperature 0，关闭 warmup 与 prompt 回显。
  **TTFT 从启动 proot 子进程到 pty 首个非空输出**，包含进程启动、模型映射和
  prompt 处理，不是纯 decode 首 token；RSS 由 `/usr/bin/time -v` 计量整个进程树。
- 以下是云电脑 x86_64 小模型结果，**不能外推为 Android/iOS 或大模型成绩**。

### 沙箱优化与下载实测

- 修复安装器源顺序：`codeload.github.com` 优先，GitHub archive 其次，
  `ghproxy.net` 仅兜底。本轮同一 39 MB 源码包，慢速代理约 90 s 仅传输 2.8 MB
  后停止；codeload 约 **7 s** 完成，实测约 **5.8 MiB/s**。
- CMake 显式加入 `-DLLAMA_BUILD_EXAMPLES=ON`。固定版 llama.cpp 的训练器位于
  `examples/training`，旧参数只指定 `llama-finetune`，在未启用 examples 的新构建
  目录中不能可靠生成训练目标。
- 复用已有 `build-tga` 对象，只重新配置并编译剩余 78 个目标，耗时
  **795.6 s**；这不是干净构建时间。apk 工具链安装（50 个包）**23.9 s**。
- Flutter 依赖使用 `PUB_HOSTED_URL=https://pub.flutter-io.cn` 后完成；本机测试
  运行时使用与 `llamadart 0.19.0` 匹配并校验 SHA-256 的 Linux x64 原生包。
  该大二进制只位于本机未跟踪目录，未提交；Android 内置 ARM64 运行时不变。

### 启动与推理基线（5 次中位数）

proot 内执行 `/bin/true` 15 次：墙钟中位数 **3.6 ms**，p95 **4.0 ms**。

| 模型 | 整进程墙钟 | TTFT | llama load | prompt 处理 | 生成速度 | 峰值 RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stories260K | 98.9 ms | **51.8 ms** | 2.8 ms | 4,068.3 tok/s | **2,400.0 tok/s** | **15.7 MiB** |
| stories15M Q8_0 | 547.8 ms | **227.2 ms** | 6.0 ms | 1,169.9 tok/s | **238.8 tok/s** | **48.0 MiB** |

单次原始范围：260K TTFT 51.1–57.4 ms、生成 2,162.9–2,434.9 tok/s；
15M TTFT 167.4–322.2 ms、生成 159.6–447.9 tok/s。15M 有一次 prompt 处理受
共享 vCPU 影响降到 52.1 tok/s，故中位数比单次最好成绩更适合作为下轮对比基线。
测试期间仍有编译/测试进程争抢 CPU；下轮应在无并行编译时复测同命令。

### 真实训练与产物回载

- 数据：2,712 B 英文故事文本；模型：stories260K；1 epoch，112 个数据批次，
  context 128、batch/ubatch 16、2 线程、AdamW 学习率 `1e-5`、验证集比例 0。
- 墙钟 **1.449 s**，user 2.48 s / system 0.13 s，峰值 RSS **20,516 KiB（20.0 MiB）**。
- 日志末值：rolling loss `1.28758 ± 0.08295`，acc `69.98 ± 1.08%`。
- 产物：`tangram-smoke.gguf`，1.2 MB，SHA-256
  `b219d4364c16fe574ae33e06782cbc4dbbad8e9c999cb487ae24fb70460d92ce`。
- 已用 `llama-completion` 重新加载该产物并成功生成 48 tokens，不是只写日志或
  保存占位文件。该上游训练器保存的是**完整微调 GGUF**，不是 LoRA adapter；
  本轮只证明小规模训练与产物可加载，不用单次 loss 或风格变化宣称训练质量。

### 本轮回归与限制

- Python：基线 161 passed / 4 skipped；改后 **163 passed / 4 skipped**。
- 0.0.41 conformance：**30/30**；玻璃性能守卫修复后 **10/10**。
- Flutter：完整测试套件 **589 passed / 0 failed**（约 2 分 21 秒）；背景/训练器
  **15/15**，主导航/IA/背景 **3/3**；本轮涉及的 8 个 Dart 文件
  `flutter analyze` **0 issues**。
- 修复前 `card_perf_guard.dart` 读取已删除的 `liquid_glass.dart` 和
  `TgaGlassBackdrop`，无法运行；现指向 `tga_background_layer.dart` 并检查
  开关/强度确实进入 painter。
- 玻璃设置的“启用/强度”过去只保存状态，现实际控制氛围光晕：关闭跳过绘制，
  三档改变 alpha，变化触发重绘。没有新增沙箱、插件内核或 Super agent 操作页。
- 玻璃高光层此前会吞掉子组件点击，现由 `IgnorePointer` 排除；底部四个回归 Tab
  的真实点击回调已恢复。
- 后端 `load()` 现在强制重新探测依赖，避免沙箱内刚装好 `llama-cpp` 仍沿用首次
  “不可用”缓存；运行时状态增加真实引擎 timing/planner 指标，未创建引擎时明确
  返回 `available=false`。
- 参考 PocketPal 当前 README 的 GGUF 本地推理、硬件加速、基准测试和模型下载
  方向；其优势是成熟移动端与 GPU 后端。TGA 的差异化仍是内置沙箱就地训练和
  训练后切换。**本轮没有在同一台手机运行 PocketPal，因此不宣称启动、TTFT、
  速度或内存已超过对方**；下轮需补 ARM64 真机同模型 A/B。

---

## 第 36 轮：训练→激活→切换闭环（0.0.42）

### 环境与可比性

本轮云电脑为 x86_64、cgroup **2 CPU / 3.9 GiB RAM**，与上一节 5 vCPU / 9.8 GiB
不同，因此不直接比较绝对速度。仍使用 proot 5.1 + Alpine 3.20.3、GCC 13.2.1、
同一 llama.cpp 固定提交 `2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737`。
首轮并行编译在依赖生成阶段出现段错误；降为 `-j1` 并使用
`PROOT_NO_SECCOMP=1` 后完成，三个目标均真实编译成功。

### 本轮沙箱优化

- 训练线程与推理线程分离：2 核默认 1 线程，其他核心数最多 4 线程，可用
  `TANGRAM_SANDBOX_TRAIN_THREADS` 单独覆盖。
- pip / uv / npm / XDG / ccache 缓存目录统一落到 `sandbox/cache`，rootfs 重建后
  保留；CMake compiler launcher 默认关闭，只有确认需要并设置
  `TANGRAM_SANDBOX_CCACHE=1` 时启用。原因是本轮 proot 内 ccache 实际出现过
  SIGSEGV，不能为了缓存牺牲构建可靠性。镜像源继续使用清华 TUNA / npmmirror。
- 训练命令只在单次执行时额外绑定 harness 数据根到 `/mnt/tga-data`；普通 shell
  仍只挂载 `sandbox/`，不扩大日常命令可见范围。每个额外挂载显式生成 `-b`。
- proot `-l`（link2symlink）先读取帮助探测：UserLAnd 支持时保留，桌面 proot
  5.1 不支持时省略，不再因未知选项导致所有 shell 启动失败。
- 训练器按需安装：固定 llama.cpp 提交，缺 `finetune/tokenize/completion/lib`
  任一项即自动补齐编译依赖并构建；并发请求共享同一安装 Future。
- 训练前用同一 GGUF 的 `llama-tokenize --show-count` 真实计数。当前版本把
  `ctx-size 128` 对齐到 256，至少需要 385 tokens 才能形成一个训练块；不足时
  返回明确错误，不再触发 `ggml.c` 整数溢出断言。
- 修正当前 llama.cpp 的真实参数：`--output-file`、`--learning-rate`，且
  `llama-finetune` 不接受 `--no-warmup`。

### 真实推理与模型切换

模型：`stories15M-q8_0.gguf`（26,671,328 B）与 `stories260K.gguf`（1,157,xxx B）。
通过仓库 `LocalLLMInference` + 真实 `llama-cpp-python 0.3.16` 连续执行
15M 基底 → 训练后 SFT → 260K，各流式生成 24 token，上下文 128、1 生成线程。

| 当前模型 | 权重加载 | TTFT | 流式生成总耗时 | 实测速率 |
| --- | ---: | ---: | ---: | ---: |
| 15M 基底（本轮冷加载） | 364.0 ms | 429.9 ms | 603.6 ms | 39.76 tok/s |
| 15M SFT（引擎已热） | 60.2 ms | 76.8 ms | 168.2 ms | 142.71 tok/s |
| 260K（引擎已热） | 6.5 ms | 14.3 ms | 35.0 ms | 685.65 tok/s |

三模型进程峰值 RSS **89,356 KiB（约 87.3 MiB）**；最终 `VmRSS` 65,276 KiB。
GNU time 整个 Python 进程墙钟 **1.17 s**、user 1.15 s、sys 0.17 s。
第一轮包含进程初始化与首次模型加载，后两轮不能视作同条件热启动对比。
每次 `loaded_path` 均与目标一致，旧引擎在生成锁内释放。token 数优先取后端
usage，否则使用实际非空流 chunk；本轮来源为 `stream_chunks`，不再把英文
输出错误估算为 0 token。

CLI 交叉验证：15M 模型 5 prompt token 预填充 13.00 ms（384.62 tok/s），
31 次生成 153.48 ms（201.98 tok/s）；含 proot/进程启动墙钟 0.80 s，
GNU time 峰值 RSS 49,348 KiB。

### 真实训练

语料：2,052 B 真实格式英文小故事样本，12 次重复；上下文 128、batch/ubatch 16、
1 线程、1 epoch、学习率 1e-4、`--val-split 0`。

| 指标 | 本轮结果 |
| --- | ---: |
| 训练 batch | 32 |
| 墙钟 | **5.94 s**（user 5.58 s + sys 0.17 s） |
| 峰值 RSS | **63,204 KiB（61.7 MiB）** |
| 末步 loss | **1.81860 ± 0.14873** |
| 输出 | `stories15M-sft.gguf`，26 MiB |
| SHA-256 | `4e9b6fba2973f104d458c35c75cbcd6b5c712402cef7cb632e94c1fb5d21a810` |

训练后 GGUF 已再次真实加载并生成，含 proot 墙钟 0.27 s、峰值 RSS 47,500 KiB。
产物哈希与基底 `2eda4920...c06b6` 不同。当前版本保存的是**完整参数 SFT GGUF**，
不是独立 LoRA adapter，界面与报告均按 SFT 标注。

### 应用内真实闭环与回归

- 通过 Dart `EmbeddedBackend.dispatch('distill', train_sft)` + 真实 proot 完成
  训练：安装版工具复测 9,081 ms、32 步、末步 loss 4.04351、输出 26,688,352 B，
  自动激活成功；`selectedChatParamsForTest()` 返回新产物绝对路径，
  `active.json` 与注册表一致，loss 不重复。
- 短语料真实预检：3 条短问答共 59 tokens，低于 385 门槛，返回可读错误，
  未启动训练、未生成假模型，也未触发底层断言。
- 安装器已真实完成依赖检查、固定源码构建、四个目标链接与工具复制；成功状态
  返回和幂等路径均通过。保留对象后的增量安装耗时 1,685 ms。首次完整构建的
  墙钟受 proot/2 核影响较长，不能与训练的数秒混为一谈。
- 通用 `ProotSandbox.run()` 的结束标记拼接改为换行分隔，修复多行/末尾换行
  命令产生 `/bin/sh: syntax error: unexpected ";"` 的问题。
- 另测同名 GGUF 分处 `downloads/`、`models/`：激活完整路径后聊天仍选择该文件，
  不会按 basename 回退到另一份权重。
- 安装器首次实测发现 proot 清空了宿主代理，导致 apk 三源均失败；已改为只
  白名单转发 HTTP(S)/ALL/NO_PROXY，不转发 token、PATH 等其他环境变量。
  另实测到 ccache 在 proot 内 SIGSEGV，已默认关闭 compiler launcher；
  首次 C++ 构建默认单线程，可用 `TANGRAM_SANDBOX_BUILD_JOBS` 覆盖。
- Python 基线 158 passed / 4 skipped；改后全量 **161 passed / 4 skipped**。
- Dart `harness_test.dart` **44 项全部通过**；训练器、沙箱镜像/proot/代理与
  训练页测试通过；本轮修改文件 `dart analyze` 无问题。
- `/help` 旧断言只允许 `tga-shell` 且禁止 `page_publish`，与当前真实注册的
  `shell`、`page_publish` 及 45 个控制域不符，已更新为现行能力断言。
- 本轮没有新增“沙箱 / Super agent / 插件内核”操作页；训练入口位于既有
  训练设置页，沿用液态玻璃卡片、标签与主按钮体系。
- 限制：本环境是 x86_64 云电脑，不等同 Android/iOS 真机；尚未取得 PocketPal
  同设备同模型的对照数据。安装器的首次编译耗时以最终安装日志为准。

---

# 上一轮：2026-12-06


本文件记录第 10、11 条要求的真实沙箱实测数据、本轮落地优化与下次对比基线。
所有数字来自真实执行，未使用模拟或占位结果。

## 1. 环境

| 项 | 值 |
| --- | --- |
| 宿主机 | Debian 13 x86_64，5 vCPU，9.8 GB RAM，无 root/sudo |
| 沙箱 | proot 5.4（unprivileged）+ Alpine 3.20.3 x86_64 minirootfs |
| 工具链 | GCC 13.2.1 / musl，CMake Release，OpenMP=1，AVX2/AVX512 |
| 推理框架 | llama.cpp `2ed8d09`（`GGML_NATIVE=ON`，`LLAMA_CURL=OFF`） |
| 推理模型 | `stories15M-q8_0.gguf`，25.4 MB，24.41 M 参数（TinyLlama 15M 级别） |
| 训练模型 | `stories260K.gguf`，1.1 MB，F32（`llama-finetune` 要求 F32） |
| 训练语料 | `train.txt` 50,291 B，160 段重复小故事，切分后 374 个样本/epoch |

沙箱入口：`proot -0 -r rootfs -b /proc -b /dev -b /sys -w /root /bin/sh -c ...`。
推理与训练都在该用户态内真实执行，模型下载、编译、训练产物均落在沙箱 rootfs。

## 2. 推理基线

### 2.1 线程扫描（`llama-bench -p 32 -n 64 -r 5`）

| threads | pp32 (t/s) | tg64 (t/s) |
| ---: | ---: | ---: |
| 1 | 4,044.61 ± 637.07 | 796.36 ± 33.90 |
| 2 | 7,205.27 ± 203.15 | 1,225.33 ± 45.81 |
| 3 | 10,171.71 ± 266.28 | 1,632.90 ± 127.67 |
| 4 | 12,566.32 ± 498.31 | 1,983.65 ± 243.40 |
| 5 | 14,611.18 ± 282.06 | 2,129.02 ± 402.00 |

该机 5 线程（全部核）最快：相对 4 线程 **pp32 +16.3%、tg64 +7.3%**。
1→5 线程近似线性增长，说明瓶颈在 CPU 计算而非 proot 系统调用。

### 2.2 单次生成延迟（`stories15M-q8_0`，t=4，prompt 5 token）

- 后端初始化：2.1 ms
- 权重加载：3.5 ms 开始 → 约 72 ms 完成，**约 68 ms**（25.4 MB，mmap，约 374 MB/s）
- 上下文/线程池初始化：约 39 ms（至 111 ms）
- 首 token：prompt eval **2.33 ms / 5 token**（2,143 t/s）
- 生成：8.16 ms / 15 token（**1,838 t/s**）
- 进程内到首字约 **113.5 ms**；加上 proot 启动约 15 ms，端到端约 **129 ms**

## 3. 训练基线（`llama-finetune`，F32 全参数小规模微调）

命令：

```sh
llama-finetune -m stories260K.gguf -f train.txt -o lora-tga.gguf \
  -epochs 1 -lr 1e-4 -opt adamw -t 4 -c 128
```

结果（1 epoch，374 step）：

| 指标 | 值 |
| --- | --- |
| 墙钟耗时 | 5.95 s（user 21.99 s，CPU 379%） |
| 峰值 RSS | 116,256 KB（约 113.5 MiB） |
| 训练 loss | 0.30064 ± 0.01735（末步） |
| 验证 | loss 0.21094 ± 0.01333，acc 96.80% |
| 产物 | `lora-tga.gguf` 1.1 MB |

训练线程对比（同一命令，仅改 `-t`）：

| threads | 墙钟 | 峰值 RSS |
| ---: | ---: | ---: |
| 3 | 5.73 s | 116.1 MB |
| 4 | 5.95 s | 116.0 MB |
| 5 | 8.02 s | 114.6 MB |

小模型（260K）训练时线程过多反而因同步开销变慢，**3 线程最优**；这与推理
“吃满核”结论相反，后续训练调度默认值单独处理。

权重可加载性：`llama-finetune` 保存的是完整微调后 GGUF（不是 LoRA adapter，
用 `--lora` 加载会报 `expect general.type to be 'adapter'`）。直接用
`llama-completion -m lora-tga.gguf` 加载成功并生成：

```
Once upon a time, a time, a time, a time, a time, a small deer named Tang
```

说明训练确实把语料里的 “Tangram 小鹿” 写进了权重，产物可被加载推理。

## 4. 本轮优化

### 4.1 Alpine apk 源：官方 dl-cdn → 清华镜像（已落地）

同一测法（清空 `/var/cache/apk` 后 `apk update`）：

| 源 | 结果 |
| --- | --- |
| `dl-cdn.alpinelinux.org`（官方） | 90 s 超时被杀（rc=143），只打印 fetch，未拿到索引 |
| `mirrors.tuna.tsinghua.edu.cn` | **0.40 s**，24180 个包索引就绪 |

实现：`ProotSandbox.alpineRepoLines()` / `_ensureAlpineRepos()`（安装阶段与
首次执行命令时各检查一次；用户自定义过非官方源则不覆盖）。依赖安装路径从
“不可用（超时）”变为 0.4 s 可用。

### 4.2 推理线程默认值：固定 4 → 吃满物理核（已落地）

- `DeepInferPlanner.default_threads`：`cores-1`（上限 6）→ `cores`（上限 8）；
  小上下文（≤1024）仍降一档。
- `LLMConfig.threads`：固定 `4` → `0`（自动），`TANGRAM_LLM_THREADS` 仍可覆盖。
- 实测收益：5 核机器上 pp32 +16.3%、tg64 +7.3%（见 2.1）。

## 5. 其它实测记录（未落地，作为下轮候选）

- proot 启动（`/bin/true`，30 次中位数）：seccomp 加速 15.3 ms，
  `PROOT_NO_SECCOMP=1` 16.5 ms。本机反而略慢，但 Android ROM 可能阻止
  seccomp，故保留该开关，本轮不改。
- 沙箱 I/O（`dd 256MB conv=fsync`）：rootfs `/tmp` 192.2 MB/s，
  `/dev/shm` 2.8 GB/s（快约 14.6 倍）。tmpfs 挂载可加速 pip/apk 构建与
  训练临时文件，但 Android 不保证存在 `/dev/shm`，需按平台探测后再启用。

## 6. 下次对比基线

固定使用与本次相同的命令与参数：

```sh
# 推理（线程扫描）
llama-bench -m stories15M-q8_0.gguf -p 32 -n 64 -r 5 -t {1..5}

# 单次生成（记录 load / prompt eval / eval 三行）
llama-completion -m stories15M-q8_0.gguf -p "Once upon a time" -n 16 -t 4 --no-warmup

# 训练（1 epoch，记录 /usr/bin/time -v 的墙钟与 Max RSS）
/usr/bin/time -v llama-finetune -m stories260K.gguf -f train.txt \
  -o lora.gguf -epochs 1 -lr 1e-4 -opt adamw -t 3 -c 128

# 依赖安装
apk update   # 清空 /var/cache/apk 后计时
```

## 7. 单核 PRoot 回归（2026-12-06）

在 Docker Desktop 的 x86_64 Linux 中将容器固定到一个逻辑 CPU，使用
PRoot 5.4.0、Alpine 用户态、Python 3.14 和 llama-cpp-python 0.3.19。
测试经项目的 `LocalLLMInference.load` 与 `generate` 运行。PRoot 禁用
seccomp 加速，模型和测试脚本通过绑定目录读取。此处测的是 x86_64 用户态。

同一份 stories15M-q8_0.gguf，提示 `Once upon a time`，每次生成上限
24 token，temperature 0、seed 42。每组新开一个进程，先生成一次预热，
再计时连续 7 次，逐次校验文本与预热输出一致。按旧、新、新、旧交错执行。

| 代码 | 自动线程数 | 第一组热生成中位数 | 第二组热生成中位数 |
| --- | ---: | ---: | ---: |
| 主分支 `7b609c6` | 2 | 301.5 ms | 406.7 ms |
| 同一主分支加本轮修改 | 1 | 110.7 ms | 88.2 ms |

2026-12-11 复测使用相同 CPU 亲和性、模型和提示。沙箱只允许使用一个核，
原先的两线程下限会造成争用；当前规划器会读取进程可用 CPU 和
`OMP_NUM_THREADS`，显式设置的 `TANGRAM_LLM_THREADS` 仍优先。
四组均在同一引擎实例中依次加载 stories15M、stories260K、stories15M，
从第二个模型逐块读取输出，切回后断言生成文本与第一轮一致。

本次合并验证还覆盖 Linux Flutter 的输入框玻璃、桌宠菜单、GGUF 生成与释放。
前端全量串行测试通过 595 项，跳过 5 项；另以真实权重单独运行其中的本地
推理与聊天流式测试，两项均通过。首次四路并行时，Super Agent 的 Watchdog
与重试用例在固定的 200 ms 和 120 ms 等待后仍处于中间状态；单独及全量串行
复测均通过。后端通过 162 项，7 项因缺少可选依赖跳过。

在已配置上述依赖的单核 Linux 用户态中，可将以下代码保存为脚本，从仓库根目录
设置 `PYTHONPATH=backend`，并传入两个模型文件路径来复测。

```python
import statistics
import sys
import time
from app.runtime.local_llm import LocalLLMInference

first, second = sys.argv[1:]
engine = LocalLLMInference(first).load()
engine.config.temperature = 0
engine.config.seed = 42
prompt = "Once upon a time"
sample = engine.generate(prompt, max_tokens=24)
times = []
for _ in range(7):
    start = time.monotonic()
    output = engine.generate(prompt, max_tokens=24)
    times.append((time.monotonic() - start) * 1000)
    assert output == sample
print(engine.config.threads, statistics.median(times), "ms")
engine.load(second)
print("".join(engine.stream(prompt, max_tokens=24)))
engine.load(first)
assert engine.generate(prompt, max_tokens=24) == sample
```
