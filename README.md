# Tangram Agent（TGA）

个人专属 AI Agent 全平台运行时：手机/桌面 App + 本地 Dart 后端 + 隔离沙箱，
可接云端 API 或本地 GGUF 模型，支持在微信/QQ/飞书对话，带工作轨迹、知识库、
蒸馏管理、定时任务与桌面吉祥物。版本由 CI 从已发布 Release 自动递增。

## 组成

- `frontend/` — Flutter App（Android/Windows/Linux/macOS/iOS），内置纯 Dart 后端、
  受限 Isolate 沙箱、端侧 GGUF 真推理（llamadart）与全部业务页面；7 大分区
  （聊天/动态/点子/目标/网络/连接器/资源库）按 Muse 信息架构组织。
- `backend/` — Python 后端运行时，应答内核、GGUF/HF 推理、持久记忆、模型检索。
- `training/` — 真实梯度下降训练与权重合并/晋升。
- `im/` — 微信/QQ/飞书三渠道扫码接入与消息网关。
- `harness/` `schema/` `shared/` — 能力契约、协议与共享定义。
- `skills/` `scripts/` — 内置技能清单与构建脚本。
- `.github/workflows/` — 全平台云端构建（v1/v2/v3 三签），产物发到 Release 供 OTA。

## 核心能力（均为真实实现）

- **沙箱**：Android 默认 PRoot 跑 Ubuntu base，apt 装工具；目录映射、只读挂载与体积上限。
- **端侧推理**：前缀复用、分块预填充、投机起草、预算化生成，硬件不足如实降级。
- **知识库**：多库隔离、BM25+向量混合检索、引用溯源、版本快照。
- **3D 桌宠**：自有吉祥物，glbview 原生 OpenGL ES/Metal 真 3D 渲染，可旋转、
  自动待机、拖拽互动，加载失败降级静态图；模型经减面+纹理优化由 93MB→5MB。
- **玻璃质感与动效**：全局统一玻璃配方，锚点弹窗从触发点展开收回，遵循减少动态效果。
- **工作流/快照/群聊**：可视化编排定时触发、逐文件 SHA256 快照、多模型并发裁决。
- **创作与协作**：声明式插件包激活、经验迁移、账号草稿人工审批、团队空间权限审计。
- **IM/视频/解析**：三渠道真实发消息、ffmpeg 视频剪辑、PDF/DOCX/OCR 全类型解析。
- **OTA**：镜像吞吐竞速 + Range 分片 + 断点续传，自有分发。

## 快速开始

```bash
# 依赖：Flutter 3.50+（Dart 3.12+；CI 固定 3.50.0）
cd frontend && flutter pub get && flutter analyze
bash ../scripts/build_frontend.sh android    # 出 APK
```

无头对话：`bash scripts/run_headless.sh --data ~/.tangram`
本地模型：`TANGRAM_MODEL=/path/model.gguf python3 backend/main.py --chat`
推送 `main` 自动触发全平台构建，产物汇总到一个 Release。

### Linux 桌面：界面绘制异常（黑屏 / 只画一角的排查）

2026-12-19 实测结论：在本机（RTX 5060Ti / Debian 13 / X11-Cinnamon）用最新代码
构建的 Linux 版，默认 NVIDIA EGL 下界面完整铺满；启动与多轮 resize 压力测试均
无黑屏、无裁切、无多窗口叠加。早期把问题归因于 flutter/flutter#196476 并强制
切换 Mesa + zink 的做法经 A/B 对照被证实**有害**：强制 zink 会使窗口
`IsUnMapped`（黑屏不可用），且两种模式的 Flutter 日志同为 Impeller OpenGLESSDF，
说明这两个环境变量并不改变引擎后端选择。因此官方 `AppRun` 与启动器
`scripts/tga_linux_launcher.sh` **默认不注入任何 EGL 变量**。

若你的环境仍出现界面只绘制在左下角/大面积黑屏，请按以下顺序排查：
1. 确认运行的是最新版 AppImage；旧版可能含已废弃的绕开逻辑。
2. 检查是否被外部设置了 `__EGL_VENDOR_LIBRARY_FILENAMES` /
   `MESA_LOADER_DRIVER_OVERRIDE` 等变量；如有，`unset` 后重试。
3. 更新 NVIDIA 驱动与 Mesa；必要时切换 X11 / Wayland 会话对比。
4. 诊断性绕开（默认关闭，风险自负、可能反而黑屏）：
   `TGA_EGL_WORKAROUND=1 bash scripts/tga_linux_launcher.sh ./tangram`。
   如 ICD 路径不同，用 `find /usr -name 50_mesa.json 2>/dev/null` 定位。

## 隐私与许可

API Key、凭据、人格仅本机加密存储；对话与轨迹落在 App 私有目录，不上传第三方。
Copyright © 2026 檀阁瑞木 / COSMOn — 闭源专有软件，保留所有权利，见 `LICENSE`。
第三方归属见 `third_party/`（Rakazo、build123d 等，许可证文件完整保留）。

最后更新：2026-12-17（0.1.6）— 玻璃 token 统一冷白并覆盖卡片、输入框、下拉、菜单、抽屉、对话框、消息条与顶栏；明确进展记忆可跨会话沿用和归档，重复事实去重，本地端点增加温和重复惩罚及兼容回退。固定 12 题、15 轮真实 Qwen2.5-0.5B 对话：13 次模型调用，输入 3,784 / 输出 540 / 总计 4,324 tokens，较 0.1.5 的 5,500 降 21.38%；输出反而由 267 升至 540，总分 44/60（非盲单评分），SQLite 长答和两周计划仍不合格。40 条合成历史压缩估算 12,306→2,627（0.2135，省 78.65%），短对话未触发压缩。独立进程记忆写入、退出、重启、召回通过。沙箱默认线程按可用 CPU 取 1–2：同一 Qwen 宿主机干净 A/B 1→2 线程 wall 6.71→3.51s、8.6→11.8 tok/s、RSS 约 960→959MiB；proot 三轮 wall 13.89–17.55s、生成 5.7–10.4 tok/s（中位 14.55s/6.3 tok/s）、RSS 约 959MiB。真实全参数 SFT（非 LoRA）宿主机 9.66s/25,136KiB、loss 4.32713→3.69929，proot 111.67s/25,084KiB，GGUF 可回载但文本无意义。Flutter 55 通过/1 跳过、Python 165 通过/4 跳过、Node 31 通过；无 Android 真机与 PocketPal 同机 A/B，x86_64 数据不外推手机。
