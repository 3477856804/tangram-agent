# 内置沙箱推理 / 训练实测基线（2026-12-06）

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
