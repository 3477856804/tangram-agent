# 檀阁瑞木 Tangram Agent

个人专属 AI Agent 全平台运行时（Flutter / Android）。目标是把大模型、端侧推理、工具沙箱与桌面吉祥物整合为一个可离线、可扩展的本地智能体。

## 能力

- **多后端对话**：OpenAI 兼容 API 与端侧 GGUF 真推理（llama.cpp FFI），可切换模型与人格。
- **7 大分区**：聊天、动态、点子、目标、网络、连接器、资源库；侧栏按 Muse 信息架构组织，功能入口完整保留。
- **端侧沙箱**：Debian 用户态（proot）、本地终端、文件映射、插件内核与热更新。
- **系统集成**：语音输入/朗读、通话、IM 网关（飞书/QQ/微信）、模型下载保活、通知栏进度。
- **OTA 更新**：自有分发通道，镜像吞吐竞速 + Range 分片 + 断点续传。
- **3D 桌宠**：自有吉祥物，真 3D 模型（glbview 原生 OpenGL ES/Metal 渲染），可旋转、自动待机、拖拽互动；加载失败降级为静态图。

## 技术栈

Flutter 3.50 / Dart 3.10+，Provider 状态管理，go_router 路由。原生侧 Kotlin（Android 插件、保活服务），端侧推理用 llamadart（预置 llama.cpp v0.9.0，SHA256 校验，构建可离线复现）。3D 桌宠用 glbview，模型经 gltf-transform 减面 + 纹理优化，由 93 MB 压至 5 MB。

## 目录

```
lib/
  main.dart            入口
  flai/                UI 框架：设计令牌、主题、7 Tab、侧栏、聊天/ onboarding / auth 流程
  design/              玻璃质感、动效、Muse IA 单一数据源、锚点菜单
  harness/             智能体内核：沙箱、插件、模型、IM、调度、Super Agent
  services/            存储、模型注册、人格、桌宠、OTA、密钥库
  ui/                  功能页面、面板、桌宠组件、国际化
android/               Android 工程与原生插件
assets/brand/          吉祥物 3D 模型与 WebP 资产
tool/native/           llama.cpp 预编译运行时
```

## 构建与运行

需 Flutter ≥ 3.41、Dart ≥ 3.10.7、Android SDK（compileSdk 36，minSdk 24）。

```bash
flutter pub get
flutter analyze
flutter run                 # 调试
flutter build apk --release # 发布包
```

> 发布包由 GitHub Actions 自动构建（v1/v2/v3 三签，`--min-sdk-version 23`），推送到产物仓库供 OTA 下载；本仓库只存源码与资源。

## 说明

本仓库为私有项目源码，未附开源许可证。吉祥物形象与 3D 模型为自有资产，请勿外用。

最后一次更新：2026-12-13（接入真 3D 桌宠，模型 93 MB→5 MB；清理测试与死代码）。
