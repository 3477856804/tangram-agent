# TGA × Muse APK 界面改造对照

- **基准**：用户上传的 `Muse.apk`（`com.facebook.aura` 18.0.0.8.161），静态解包，证据见 [design-tokens.md](../ui-reference/design-tokens.md) 与 [assets/icons](../ui-reference/assets/icons/)。
- **改造对象**：`frontend/lib` 现有 Flutter UI（首页 / 底部导航 / 侧栏 / 会话 / 设置）。
- **截图方式**：Flutter widget 渲染，390×844 逻辑像素、2x 输出（`flutter test` + `RepaintBoundary.toImage`，未安装 Android SDK/模拟器，未构建 APK）。
- **字体**：Muse 的 Optimistic 为专有字体，未入库；截图与产品均使用系统字体（截图环境用 Noto Sans CJK 渲染中文）。字号按 APK 常量池推断的阶梯（34/40、28/34、17/22、15/20…）。

## 1. 首页

![首页](tga-home.png)

| 对照项 | APK 依据 | 改造结果 |
| --- | --- | --- |
| 画布 | theme 浅色 `#FFF5F5F5`、深色 `#FF000000` | 纯白 / 纯黑，取消径向渐变 |
| 主色 | 启动图标渐变 `#0082FB → #0064E0 → #0040DC` | 品牌渐变仅用于发送键/品牌位；主色 `#0064E0` |
| 大标题 | 字号常量 34/40，`largeTitle1` | 34/40、-0.4 字距，左对齐 |
| 顶栏 | 左侧 Menu、`Menu+`、`AuraFixedNavBar` | 左菜单圆形按钮 + 居中头像/名字 + 右「更多」 |
| 输入区 | `Ask anything` 单行输入 + `+` | 底部胶囊输入框，左 `+`、右渐变发送 |
| 快捷建议 | `Suggestions` / `Start a side chat` | 2×2 胶囊建议，点击走真实发送 |

> 顶栏“居中头像 + TGA 名字”是 TGA 的产品映射；Muse 原版居中为字标。此差异是有意保留品牌识别。

## 2. 底部导航

| 对照项 | APK 依据 | 改造结果 |
| --- | --- | --- |
| 入口 | `FixedTab`：CHAT / FEED / IDEAS / GOALS / LIBRARY | 对话 / 动态 / 灵感 / 目标 / 资料库，一一对应 |
| 形态 | `AuraFixedNavBar`：固定图标、角标、宽屏 `AuraTabRail`；无独立 TabLabel 组件 | 5 个图标，无可见文字；文字仅作语义标签 |
| 尺寸 | 常量 60/48/6；图标 24dp | 64dp 胶囊、44dp 选中圆、23dp 图标 |
| 选中态 | 高对比实心图标（filled / outline 双套资源） | 黑色实心圆 + 反色图标（浅色），深色反之 |

APK 的 filled/outline 双套图标已拷入参考目录，但 Meta 图标版权不进入产品代码；产品使用 Material 近似图标。

## 3. 侧栏抽屉

![侧栏](tga-drawer.png)

| 对照项 | APK 依据 | 改造结果 |
| --- | --- | --- |
| 宽度 | 抽屉 + `sidebarchevronclosed_filled_24` | 约 86% 屏宽，右侧留主界面预览 |
| 顶部 | `Menu+`、字标 | TGA 字标 + 收起按钮 |
| 主操作 | `New chat` / `Start a side chat` | 黑色胶囊「新会话」 |
| 搜索 | `Search…` / `Voice search` | 「搜索或跳转…」圆角搜索框 |
| 会话 | `Recent chats and files`、`Archived chats` | 「会话」分组 + 时间 + 更多菜单 |
| 底部 | `Settings`、账号区 | 设置 + 个人入口 |

## 4. 会话页

![会话](tga-chat.png)

| 对照项 | APK 依据 | 改造结果 |
| --- | --- | --- |
| 用户消息 | 品牌蓝浅底、右对齐（推断自 Muse 配色） | `#D6E9FF` 气泡、右对齐、圆角 20 |
| AI 消息 | 无气泡、正文左对齐（`Aura` 消息列表实现推断） | 平铺正文、左对齐、无头像占位 |
| 消息操作 | `Edit message`、`Copy` | 复制按钮 + 语义标签 |
| 输入区 | `+` / 相机 / 图片 / 语音 / 发送 | 保留全部入口，发送键用品牌渐变 |
| 导航 | 会话页保留底部 `AuraFixedNavBar` | 底部导航常驻，选中「对话」 |

## 5. 设置页

![设置](tga-settings.png)

| 对照项 | APK 依据 | 改造结果 |
| --- | --- | --- |
| 标题 | `Settings`，largeTitle | 34/40「设置」大标题 |
| 搜索 | `Search settings` | 页内搜索入口（保留原功能） |
| 分组 | `Notifications` / `Activity` / `About` / `Privacy Policy` | 通用设置 / 模型与服务等分组卡片 |
| 行样式 | iOS 分组列表、右侧 chevron、52–56 行高（推断） | 18–20 圆角卡片、56 行高、彩色图标底 |
| 控件 | 开关 / 单选段控件 | `跟随系统 / 浅色 / 深色` 段控件、开关 |

## 6. 本轮明确“照资源对齐”与“只能推断”的分界

**照 APK 实际资源对齐**

- 品牌渐变三色与停靠点（`res/g0.xml` 实测）。
- 浅色 `#F5F5F5` / 深色 `#000000` 画布、`#47A5FA` theme 强调色。
- 底部 5 个 FixedTab 的枚举、顺序、可读标签、navigationId、24dp filled/outline 图标。
- 420 个 VectorDrawable 的 24dp / 填充式图标风格。
- Optimistic App / Caveat / Roboto Mono 字体家族与字号常量池。
- 会话、侧栏、设置的真实英文文案与 IA（`Main chat`、`New side chat`、`Archived chats`、`Search settings` 等）。

**只能推断**

- 精确字号↔行高配对、圆角、阴影与间距数值（Compose 常量无法逐字段还原）。
- 首页/设置页的像素级布局（APK 无 layout XML）。
- 底部导航是否显示文字标签（APK 无 TabLabel 组件，按图标主导处理）。
- 深色模式完整语义色板（theme 仅暴露画布/文本/强调色）。
- 顶栏居中字标改为 TGA 头像/名字，属于产品映射而非原样复刻。

---

## 7. 本轮 DEX 反编译校正（2026-12-08）

用 jadx 1.5.7（纯 Java，未装 Android SDK、未构建 APK）从链接1 的 APK
（`com.facebook.aura`，即 `1.txt`）反编译 `AuraColorsPaletteKt`/`AuraDimensionsKt`/
`AuraShapesKt`/`AuraOptimisticAi2TypographyImpl`/`AuraFixedNavBarKt`/`FixedTab`，
拿到此前「只能推断」的实测数值。完整证据见 [design-tokens.md §10](../ui-reference/design-tokens.md)。

### 7.1 已按反编译证据修改（实测值，非推断）

| 位置 | 文件 | 旧值 | 新值（实测） | 证据 |
| --- | --- | --- | --- | --- |
| 强调蓝·浅 | flai_colors / tangram_palette / dsh_tokens | `#0064E0` | `#0064D4` | `auraColorsPaletteLight.button.primaryButtonBackground` |
| 强调蓝·深 | 同上 | `#0082FB` | `#007FFD` | `auraColorsPaletteDark.semantic.accent` |
| 主文字·浅 | 同上 | `#111111` | `#111112` | `textAndIcon.textPrimary` |
| 画布·浅 | 同上 | `#FFFFFF` | `#FCFCFC` | `surface.background` |
| 画布·深 | 同上 | `#000000` | `#050505` | `surface.background` |
| 表面·深 | 同上 | `#1C1C1E` | `#1C2B33` | `surface.secondaryElevated` |
| 次级表面·浅 | 同上 | `#F2F2F7` | `#F1F4F7` | `surface.highlight` |
| 错误·浅 | 同上 | `#FF3B30` | `#FF3040` | `semantic.error` |
| 成功·浅/深 | 同上 | `#34C759`/`#30D158` | `#25B159`/`#00EA57` | `semantic.success` |
| 警告·浅/深 | 同上 | `#FF9F0A` | `#DBB257`/`#F0D18A` | `semantic.warning` |
| 底部导航图标 | doubao_bottom_nav.dart | 23 | 24 | `COLLAPSED_GLYPH_SIZE=24.0f` |

品牌渐变（`#0082FB→#0064E0→#0040DC`）保持不变——它来自启动图标 `res/g0.xml`，
与语义强调色是不同来源，两者不冲突。

### 7.2 有实测数值、但本轮未改动（待确认）

以下是 DEX 实测值，但 TGA 对应实现的产品语义不同，改动会波及面过大，列出待确认：

| 项 | Muse 实测 | TGA 现状 | 待确认原因 |
| --- | --- | --- | --- |
| largeTitle1 字号/行高 | 48 / 52 | display34 = 34 / 40 | TGA 首页为 390px 移动端，48sp 大标题可能溢出；是否放大待设计确认 |
| largeTitle2 / 3 | 40/46、34/40 | 仅一档 display34 | 需要新增两档标题角色，涉及所有页面标题重构 |
| 卡片圆角 | card=22、chip=20、pill=500 | FlaiRadius.xl=16、full=9999 | 改全局圆角影响所有卡片/胶囊，需视觉回归 |
| 按钮 minSize | small36 / medium40 / large48 | 各处控件不统一 | 需逐控件核对，非集中令牌 |
| 底部导航槽宽/轨宽 | 64 / 56、槽高 52 | 高 64、选中圆 44 | TGA 为底部胶囊形态，Muse 含宽屏侧轨，形态不同 |
| Switch 尺寸 | 64×28、thumb24 | Material 默认 | 需替换自定义 Switch，涉及命中测试（历史 bug 点） |
| 图标尺寸阶梯 | 13 档 8…796，导航 24 | 多处硬编码 | 需统一到令牌，工作量较大 |
| 用户气泡底色 | bubble=`#EEEFF0`/`#2D2E30` | `#D6E9FF`/`#1E3A5F` | Muse 气泡为中性灰，TGA 为浅蓝；是品牌识别差异，倾向保留 |

### 7.3 素材来源说明

- 链接1（`GLV9baJUFodT8txAFJgccSeknkf`，标题 `1.txt`）：下载成功，64 MB，是 APK（`com.facebook.aura`）。
- 链接2（`RQz5b6mPDoKOTqxPJ9FcUb1anCb`，标题 `2.txt`）：服务端 `code:4 无权限 / Forbidden`，
  页面要求登录，**未能拉取**。本轮若存在仅能由链接2 提供的数值，一律未编造，全部列入上表待确认。
