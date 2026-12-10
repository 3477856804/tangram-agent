# 内置沙箱推理 / 训练实测基线（2026-12-10 更新）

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
