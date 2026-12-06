# Muse / Meta AI APK 设计基准（TGA 前端对齐用）

> 基准包：`Muse.apk`（用户上传，`/workspace/.uploads/…_Muse.apk.1`）
> 解包时间：2026-12-06。本文件只记录**能从包内直接读到**的事实，以及明确标注为「推断」的部分。
> 素材位置：`docs/ui-reference/assets/icons/`（原始 VectorDrawable 已转为可读 XML）。

## 1. 包信息（实测）

| 项 | 值 |
| --- | --- |
| package | `com.facebook.aura` |
| 应用名 | `Muse` |
| versionName | `18.0.0.8.161` |
| versionCode | `1062301896` |
| minSdk / targetSdk | 29 / 37 |
| 主 Activity | `com.facebook.aura.main.AuraMainActivity`（`screenOrientation=portrait`） |
| 资源规模 | 2019 个文件；`res/` 下 1820 个文件；420 个 VectorDrawable；157 张位图 |
| 屏幕实现 | Jetpack Compose（`res/layout*` 为 0，页面不在 XML 布局里） |

## 2. 颜色

### 2.1 能直接读到的颜色

- **启动图标渐变（`res/g0.xml`，用于前景 M 字形）**
  - `#0082FB` @ 25.48%
  - `#0064E0` @ 69.71%
  - `#0040DC` @ 100%
  - 线性渐变，角度 0°，108dp 画布；背景为纯白 `#FFFFFF`，另有单色 `#000000` 变体。
- **Android theme 默认值（theme `0x7F1300C9`）**：`#FFF5F5F5`（浅色画布）、`#FF000000`（深色画布）、`#FFFFFFFF`、`#FF212121`（主文字）、`#FF47A5FA`（强调蓝）。
- **Vector 图标填充色频率（420 个图标）**：`#FF000000` 661 处、`#FFFFFFFF` 60 处、`#00000000` 21 处、`#FF111112` 11 处、`#FF0082FB` 10 处、`#FFF5F5F5` 8 处、`#FF0064E0` 8 处、`#FF7F00E0` 5 处、`#FF1C2B33` 4 处。
- **渐变其它用色**：`#0064E0`、`#0082FB`、`#2694FE`、`#0040DC`、`#7F00E0`（紫）、`#008577`（青绿）。
- 包内 `color` 资源共 13,315 条，但资源名被构建工具抹除（`(name removed)`），**无法从 ARSC 还原语义命名**。

### 2.2 落地为 TGA tokens（照实际资源）

| token | 浅色 | 深色 | 依据 |
| --- | --- | --- | --- |
| 画布 `bgBase` | `#FFFFFF` | `#000000` | theme 深色画布实测；浅色卡面/图标底为白 |
| 次级表面 `bgLayer3` | `#F5F5F5` | `#1C1C1E` | theme 浅色 `#FFF5F5F5` |
| 主文字 | `#111112` | `#FFFFFF` | 图标高频 `#FF111112` + theme 文本色 |
| 强调蓝 `brandPrimary` | `#0064E0` | `#0082FB` | 启动图标渐变中段/亮段 |
| 品牌渐变 | `#0082FB → #0064E0 → #0040DC` | 同左 | `res/g0.xml` 实测 |
| 辅助紫 | `#7F00E0` | `#7F00E0` | 图标渐变用色 |
| 辅助青绿 | `#008577` | `#008577` | 图标渐变用色 |

> 「主文字 `#111112`」是图标用色 + theme `#212121` 的折中；Muse 的 Compose 语义色常量在 DEX 里是整型常量，无法可靠映射到名字，故不声称逐项一致。

## 3. 字体（实测文件，未入库）

| 文件 | 字体名 | 字重 | 大小 |
| --- | --- | --- | --- |
| `res/vl.ttf` | Optimistic App Bold | Bold | 50 KB |
| `res/vm.ttf` | Optimistic App Medium | Regular | 50 KB |
| `res/vn.ttf` | Optimistic App | Regular | 49 KB |
| `res/vo.ttf` | Optimistic VF App Lite | Regular（可变） | 105 KB |
| `res/vq.ttf` | Optimistic AI VF App | Regular（可变） | 330 KB |
| `res/vr.ttf` | Optimistic VF App | Regular（可变） | 396 KB |
| `res/vp.ttf` | Caveat | Regular（手写） | 395 KB |
| `res/vs.ttf` | Roboto Mono | Regular | 180 KB |

**未把 TTF 拷进仓库**：Optimistic 为 Meta 专有字体，随仓库分发有授权风险；TGA 继续用系统字体，仅按下列字号/字重复刻排版。

## 4. 字号与行高

DEX 中 `AuraOptimisticAi2TypographyImpl` 的 `<clinit>` 常量池实测出现以下数值：

`8, 10, 11, 12, 13, 15, 16, 17, 18, 20, 21, 22, 24, 25, 28, 29, 30, 34, 40, 46, 48`

结合类中的命名（`largeTitle1/2/3`、`title1/2/3`、`body*`、`subheadline*`、`footnote*`、`caption1/2`、`mono*`），**推断**的排版阶梯：

| 角色 | 字号 / 行高 | 用途 |
| --- | --- | --- |
| largeTitle1 | 34 / 40 | 首页大问候（“How can I help?”） |
| largeTitle2 | 28 / 34 | 一级页面标题 |
| largeTitle3 | 24 / 29 | 弹层/分组大标题 |
| title1 | 22 / 28 | 卡片标题 |
| title2 | 20 / 25 | 列表主标题 |
| title3 | 18 / 24 | 次标题 |
| body | 17 / 22 | 正文 |
| subheadline | 15 / 20 | 次级正文、输入框 |
| footnote | 13 / 18 | 辅助说明 |
| caption1 | 12 / 16 | 标签、时间 |
| caption2 | 11 / 15 | 角标、极小说明 |
| mono | 12 / 16（Roboto Mono） | 代码块 |

> 字号是「常量池 + 命名」推断的配对，无法从 Compose 字节码逐字段还原；行高/字号组合可能有 1–2px 偏差。

## 5. 圆角、间距、尺寸

- 全部 420 个 VectorDrawable 中 **333 个为 24×24dp**（viewBox 24），另有 20dp×23、32dp×15、16dp×6、28dp×3、48dp×5。
- 图标以**填充路径**为主：419 个含 `fillColor`，仅 12 个含 `strokeColor` → 采用「实心/负空间」风格，不是线性描边。
- `AuraFixedNavBar` 字节码中的尺寸常量：`48.0`（`compactTabRow` 行高）、`60.0`（导航条高度）、`6.0`（内边距）、`0.7/1.0`（透明度/比例）。
- 资源 `dimen`（名称被抹除）高频值：`48dip`×8、`40dip`×6、`24dip`×4、`16dip`×3、`20dip`×3、`8dip`、`12dip`、`14dip`、`32dip`、`64dip`、`80dip` → 4/8/12/16/20/24/40/48 的 4pt 栅格。
- 圆角：DEX 中存在 `pillCornerRadiusPx`、`bubbleCornerRadius`、`CardCornerRadius`、`SidePanelTapIndicatorCornerRadius`、`BannerIconCornerRadius` 等；**具体数值无法常量还原**。TGA 采用：卡片 18–20、胶囊 999、面板 24、图标底 12–14。

## 6. 图标风格与已拷入素材

`docs/ui-reference/assets/icons/`：

- 底部导航 10 个：`tab_{chat,feed,ideas,goals,library}_{filled,outline}_24.xml`
- 通用图标：`search_24`、`settings_24`、`menu_2lines`、`ellipsis_24`、`plus_24`、`microphone_24`、`image_24`、`compose_24`、`camera_24`、`bell_24`、`user_24`、`chevron_right_24`、`circleplus_filled_24`、`nav_close_20`、`grid_24`、`speechbubble_plus_24`、`bookmark_24`
- 启动图标：`launcher_adaptive.xml`、`launcher_background.xml`、`launcher_foreground.xml`（渐变 M）、`launcher_monochrome.xml`

**未拷入**：Muse 蓝色 M 字标、毛绒吉祥物、1350×756 宣传图等品牌/插画素材（商标与体积原因）；`res/c-.png` 波形图标为蓝色渐变（`#0060E0` 主色）。

## 7. 页面结构与导航（实测 + 推断）

### 7.1 底部导航（实测枚举）

`FixedTab` 枚举（DEX `classes3.dex`，含顺序）：

| ord | 枚举 | 可读标签（contentDescription） | navigationId | 图标 |
| --- | --- | --- | --- | --- |
| 0 | CHAT | Chat | chat | `aura_tab_chat_filled/outline_24` |
| 1 | FEED | Feed | feed | `aura_tab_feed_filled/outline_24` |
| 2 | IDEAS | Ideas | explore | `aura_tab_ideas_filled/outline_24` |
| 3 | GOALS | Goals | goals | `aura_tab_goals_filled/outline_24` |
| 4 | CONNECTIONS | Network | connections | `aura_connections_outline_24` / `aura_connections_waving_outline_24` |
| 5 | CONNECTORS | Connectors | connectors | `grid4_wght400_outline_24` |
| 6 | LIBRARY | Library | library | `aura_tab_library_filled/outline_24` |

- 实际展示由 `enabledFixedTabs` 配置裁剪；TGA 取 **Chat / Feed / Ideas / Goals / Library** 五项，对应「对话 / 动态 / 灵感 / 目标 / 资料库」。
- 宽屏另有 `AuraTabRail`（侧轨）；存在 `floatingNavBar`、`halfTabBarDp`、`tabBarHeightPx`、`TabNotificationBadge`、`SidePanelBottomBarHorizontalPadding` 等实现。
- 标签显示与否：类中只有 `TabIcon` 与角标，没有独立的 TabLabel 组件 → **倾向图标主导**；TGA 采用「图标 + 无障碍标签」，不常显文字标签。

### 7.2 侧栏抽屉

- 资源字符串实测：`Menu+`、`Menu`、`Settings`、`Search settings`、`Archived chats`、`Spaces`、`Library`、`Saved to Library`、`Recent chats and files`、`Tasks and goals`。
- 图标：`menu_2_lines_regular_cropped`、`sidebarchevronclosed_filled_24`、`user_outline_24_wght400`。
- **推断**：左侧抽屉 = 用户/账号区 → 搜索 → 会话历史（含归档）→ Spaces/Library → 设置；宽度约占屏宽 84%（TGA 取 `min(屏宽-56, 340)`）。

### 7.3 会话页（实测字符串）

- 结构：`Main chat` / `Side chats` / `New side chat` / `Start a side chat` / `Back to chat` / `Archived side chats` / `Conversation history`。
- 消息操作：`Edit message`、`Chat pinned`、`Rename side chat`、`Delete this side chat?`、`Voice note`、`Voice call`。
- 输入区：`+`（附件）、相机、图片、语音、发送；`Search…`、`Voice search`。
- **推断**：用户气泡为品牌蓝浅底、AI 消息无气泡平铺；输入区为底部单行胶囊 + 左侧 `+`，与本轮 TGA 改造一致。

### 7.4 首页空态（实测字符串）

- 主问候：`How can I help?`
- 一级入口：`Chat`、`Feed`、`Ideas`、`Goals`、`Library`、`Discover`、`Create`。
- 快捷建议：`Suggestions`、`Ask your agent to start a new task.`、`Start a side chat`。
- **推断**：首页 = 左上大标题问候 + 建议胶囊 + 底部输入胶囊；不放五宫格功能入口（功能入口在底部导航/侧栏）。

### 7.5 设置页（实测字符串）

- 结构：`Settings`、`Search settings`、`Notifications`、`Activity`、`About`、`Privacy Policy`、`Terms and Privacy Policy`、`Get help`、`Internal Settings`。
- **推断**：一级设置 = 搜索框 + 分组列表（通知 / 账号 / 隐私 / 关于 / 帮助），行高约 52–56，右侧 chevron。

## 8. 复现命令

```bash
cp /workspace/.uploads/…_Muse.apk.1 /tmp/Muse.apk
unzip -o /tmp/Muse.apk 'res/*' AndroidManifest.xml resources.arsc -d /tmp/muse
python3 - <<'PY'
from androguard.core.apk import APK
a = APK('/tmp/Muse.apk')
print(a.get_package(), a.get_androidversion_name())
PY
```

> 仅用 Python 解析（androguard / fontTools / Pillow），未安装 Android SDK、模拟器，未构建 APK。

## 9. 明确无法拿到 / 只能推断的部分

1. Compose 页面源码与语义色命名：资源名被抹除，DEX 已 R8 混淆。
2. 精确字号配对、圆角数值、阴影参数：只能从常量池与命名推断。
3. 首页/设置页的精确像素布局（Compose 无 XML 布局）。
4. 深色模式的完整语义色板：theme 只暴露画布/文本/强调色。
5. 品牌字体与插画：未随仓库分发。
