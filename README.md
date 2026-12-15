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

## 隐私与许可

API Key、凭据、人格仅本机加密存储；对话与轨迹落在 App 私有目录，不上传第三方。
Copyright © 2026 檀阁瑞木 / COSMOn — 闭源专有软件，保留所有权利，见 `LICENSE`。
第三方归属见 `third_party/`（Rakazo、build123d 等，许可证文件完整保留）。

最后更新：2026-12-15（0.1.2）— 普通对话按任务减少工具/知识库注入，长期事实改为相关召回；Tooltip、二级顶栏与输入区接入统一玻璃 token，构建依赖修正为 Flutter 3.50+/Dart 3.12+。本机 x86_64/proot 实测：Qwen2.5-0.5B Q4 推理 8.20s、峰值 RSS 968,304KiB；260K 模型全参数 SFT 37.49s/416 step，loss 4.327→3.699，GGUF 回载成功；ccache 单文件重编 4.67s→0.85s。12 题真实模型回归仅证明状态、诚实拦截和上下文成本，小模型在情绪、长任务与取舍表达上仍有明显机器感，不能据此宣称通过真人图灵测试。未做 Android 真机或 PocketPal 同机 A/B，x86_64 数据不能外推为手机成绩。
