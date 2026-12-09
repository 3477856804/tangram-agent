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

---

## 10. DEX 反编译实测（2026-12-08 追加，jadx 1.5.7 纯 Java）

> **本节优先级高于上文第 2/4/5/7 节的推断值。** 用 jadx `--single-class` 精准反编译
> `com.facebook.aura.vds.compose.*` 与 `com.facebook.aura.tabs.*`，直接从 `<clinit>`
> 常量池读取。上文标注「推断」的字号配对、颜色、圆角，凡与本节冲突的，以本节为准。
> 反编译命令（不装 Android SDK、不构建 APK）：
> `JAVA_OPTS="-Xmx2g" jadx --single-class <类全名> --single-class-output <out.java> Muse.apk`

### 10.1 排版阶梯（`AuraOptimisticAi2TypographyImpl.<clinit>`，实测）

`C2hg.A00(..., lineHeight, letterSpacing, fontSize)`：字号 = 末参 `C2S9.A02(n)`，行高 = 前一组 `C2S9.A00/C2S9.A02`。

| 角色 | 字号 sp | 行高 sp | 字距 | 字重变体 |
| --- | --- | --- | --- | --- |
| largeTitle1 | 48 | 52 | 0.015em | Regular(400) / Emphasized(700) |
| largeTitle2 | 40 | 46 | 0.015em | Regular / Emphasized |
| largeTitle3 | 34 | 40 | 0.015em | Regular / Emphasized |
| title1 | 30 | 28 | 0.015em | Regular / Medium(500) / Emphasized |
| title2 | 24 | 29 | 0.015em | Regular / Medium / Emphasized |
| title3 | 20 | 25 | 0 | Regular / Medium(500) / Emphasized |
| caption | 20 | 25 | 0 | = title3Regular |
| body | 17 | 22 | 0.015em | Regular / Medium / Emphasized |
| subheadline | 15 | 21 | 0.01em | Regular / Medium / Emphasized |
| footnote | 13 | 18 | 0.01em | Regular / Medium / Emphasized |
| caption1 | 12 | 16 | 0.01em | Regular / Emphasized |
| caption2 | 11 | 13 | 0.01em | Regular |
| citation | 8 | 10 | 0.01em | Medium |
| link1 | 13 | 18 | 0.01em | Emphasized |
| link2 | 12 | 16 | 0.01em | Emphasized |
| monoRegular | 22 | — | — | Roboto Mono |
| monoMedium/Emphasized | 16 | — | — | Roboto Mono w500/w700 |

> **纠正**：旧第 4 节把 largeTitle1 记为 34/40、body 记为 17/22 等「字号=34」是错的。
> 实测 largeTitle1 = **48sp/52 行高**，34 实为 largeTitle3 的字号。

### 10.2 间距（`AuraDimensKt`，实测常量）

| 令牌 | dp | 令牌 | dp |
| --- | --- | --- | --- |
| SpacingNone | 0 | SpacingSmall | 12 |
| SpacingNano | 2 | SpacingMedium | 16 |
| SpacingMicro | 4 | SpacingLarge | 20 |
| SpacingMicroPlusNano | 6 | SpacingLargePlusMicro | 24 |
| SpacingXsmall | 8 | SpacingXlarge | 32 |
| SpacingXsmallPlusNano | 10 | SpacingXHugePlus | 56 |

### 10.3 圆角（`AuraShapesKt.auraShapes` 构造参数，按 AuraShapes 字段序，实测）

| shape | dp | shape | dp |
| --- | --- | --- | --- |
| small | 10 | elevated | 28 |
| large | 20 | bottomSheetCardOption | 16 |
| pill | 500（全圆胶囊） | modal | 16 |
| chip | 20 | card | **22** |
| deviceWidget/Card | 16 | importCard | 16 |
| quickActionButton | 16 | learnAndExploreCard | 16 |
| tooltip | 20 | banner | 16 |
| conversationStarterItem | 16 | toast | 20 |
| media | 16 | none | 0 |
| insightCard | 20 | lobsterTab | (0,0,30,30) |

### 10.4 图标尺寸（`AuraDimensionsKt.<clinit>` 的 `AuraDimensionsIcon`，实测）

13 档：`xxTiny=8, xTiny=12, tiny=16, xSmall=20, small=24, smallMedium=28, medium=32, large=48, xLarge=64, illustrationSmall=44, illustration=56, epic=72, huge=796`。
底部导航 `COLLAPSED_GLYPH_SIZE=24`。

### 10.5 按钮 / 开关 / 导航（实测）

- 按钮三档 minSize / iconSize：**small 36/16、medium 40/24、large 48/24**；默认按钮最小高 40。
- Switch：`64×28`，thumb 24，轨道 39。
- 底部导航：glyph 24、compact 槽宽 64、水平 inset 40、角标 10、侧轨槽高 52 / 轨宽 56、未选中图标 alpha **0.7**。
- 卡片内边距：medium 卡片 16，large 20；图标槽 32。
- Toast：高 56，padding 12/8。

### 10.6 颜色（`AuraColorsPaletteKt.<clinit>`，packed ARGB 解码，实测）

| 语义（浅 / 深） | 实测 ARGB | 说明 |
| --- | --- | --- |
| 强调蓝 accent | `#FF0064D4` / `#FF007FFD` | 浅色按钮底 / 深色强调 |
| 主文字 textPrimary | `#FF111112` / `#FFF5F5F5` | 旧文档 `#111112` 命中 |
| 画布 background | `#FFFCFCFC` / `#FF050505` | 非纯白/纯黑 |
| 次级表面 secondary | `#FFF1F4F7` / `#FF1C2B33` | |
| elevated / card | `#FFFCFCFC` / `#FF1F1F1F` | |
| bubble | `#FFEEEFF0` / `#FF2D2E30` | 会话气泡底 |
| divider / border | `#FFE9EAEB` / `#FF343638` | |
| 错误 error | `#FFFF3040` / `#FFE7354A` | |
| 成功 success | `#FF25B159` / `#FF00EA57` | |
| 警告 warning | `#FFDBB257` / `#FFF0D18A` | |
| destructive text | `#FFC01F37` / `#FFFF453A` | |
| onMedia / inverted | `#FFFFFFFF` / `#FF000000` | |
| 半透明遮罩 | `#4D000000`(30%) / `#33000000`(20%) / `#1A000000`(10%) | scrim |

> **纠正**：旧第 2.2 节强调蓝 `#0064E0/#0082FB` 来自启动图标渐变，非语义色。
> 语义强调色实测为 **`#FF0064D4`（浅）/ `#FF007FFD`（深）**。启动渐变仍保留作品牌发光。

### 10.7 导航枚举（`FixedTab`，实测）

`CHAT / FEED / IDEAS / GOALS / CONNECTIONS / CONNECTORS / LIBRARY`（7 个，顺序同旧第 7.1 节）。
字段含 `navKey`、`navigationId`、`selectedIconRes`、`unselectedIconRes`、`contentDescriptionResId`、
`attentionIconRes`、`testTag`、`cvmTab`、`logComponent` —— 证实「选中/未选中双图标 + 角标」结构。

### 10.8 链接2 状态

第二个网盘文件 `RQz5b6mPDoKOTqxPJ9FcUb1anCb`（`2.txt`）服务端返回 `code:4 无权限 / Forbidden`，
页面提示「请登录后尝试访问」，**未能拉取**。本轮全部证据仅来自链接1（`1.txt`，即 Muse.apk）。

### 10.9 复刻落地状态（2026-12-08，用户要求 100% 复刻）

本节所有实测数值已全量落地到 TGA 前端，详见
[ui-compare/README.md §7.2](../../ui-compare/README.md)：

- `DshType`：§10.1 全部字号/行高/字距阶梯（含 largeTitle1=48/52、title1/2/3、
  body17、subheadline15、footnote13、caption12/11、citation8、link1/2）。
- `DshR.aura*`：§10.3 圆角（card=22、chip=20、pill=500、toast=20 等）。
- `DshMuse`：§10.4/10.5 尺寸（按钮三档 36/40/48、Switch 64×28/thumb24、
  导航 glyph24/槽高52/未选中 alpha0.7、图标 13 档、卡片/Toast 内边距）。
- 色板：§10.6 气泡色 `#EEEFF0`/`#2D2E30` 替换原浅蓝，三处色板同步。

**实现约束**：Switch 用 `Transform.scale(1.23)` 做纯视觉缩放逼近 64×28，
保留原生 `Switch` 手势，避免历史上自绘 `HitTestBehavior.opaque` 吞掉父级
InkWell/ListTile 点击导致「程序用不了」的回归。

**无法从 DEX 还原**（§9）：Compose 页面像素级布局、阴影参数、Optimistic
专有字体字形 —— 这些保持 TGA 实现，不做无证据编造。

### 10.10 IA 结构级复刻（2026-12-08，用户要求「结构 + 功能迁移」）

在数值令牌之后，按 DEX 实测的 **信息架构** 做了结构级对齐，证据与落地：

| 项 | Muse DEX 证据 | TGA 落地 | 改动文件 |
| --- | --- | --- | --- |
| 底部 7 Tab | `FixedTab.$VALUES` = CHAT/FEED/IDEAS/GOALS/CONNECTIONS/CONNECTORS/LIBRARY，顺序固定 | 导航由 5 Tab 扩到 7，顺序严格一致；新增 CONNECTIONS→频道、CONNECTORS→集成（真实入口，非空壳） | `muse_ia.dart` + `doubao_bottom_nav.dart` |
| 选中/未选中双图标 | 每 Tab 有 `selectedIconRes`(filled)/`unselectedIconRes`(outline)，alpha 1.0/0.7 | filled/outline 双图标 + `AnimatedSwitcher`，未选中 alpha 0.7 | `doubao_bottom_nav.dart` |
| 侧栏折叠 IA | `AuraSidePanelTabsKt`：主聊天 + 固定 Tab 组 + Spaces 组，`AuraSidePanelCollapseState` 可折叠 | 侧栏改为 Muse 6 组（动态/灵感/目标/连接/连接器/资料库），分组标题可点击折叠（chevron 指示） | `sidebar_drawer.dart` + `muse_ia.dart` |
| 功能归位 | —（Muse 为空白对照） | 35 个 TGA 真实入口按语义归入 Muse 6 组，**0 遗漏**；默认 6 高频仍平铺，避免臃肿 | `muse_ia.dart` `kNavKeyToMuseGroup` |

**单一数据源**：`design/muse_ia.dart` 定义 `kMuseTabs`（7 Tab）、`kMuseGroupTitles`（6 分组）、
`kNavKeyToMuseGroup`（35 入口映射）、`museGroupOf()`，底部导航与侧栏共用，避免两处漂移。

**验证**：`flutter analyze` No issues found；switch 守卫 16 项全过；35 入口映射全覆盖核对通过；
`doubao_ui_test` 更新为 7 Tab 语义断言（含新增 channels/integration 的 tap 回传）。
 Flutter widget 测试在此沙箱因 llamadart native assets（arm64 .so / x64 target）在构建阶段失败，
 属环境基线问题，与本次 UI 改动无关（analyze 已通过）。

### 10.11 资源层证据修正（2026-12-09）—— 纠正 §10.10 的文案错误

**重要纠正**：§10.10 的 Tab/分组中文文案是「英文语义直译」，与 Muse 真实中文不符。
本轮用 jadx 导出 `resources.arsc` → `values-zh-rCN/strings.xml`（2133 文件），
拿到权威文案，推翻此前推断。

| 位置 | 资源 id | Muse 真实中文 | 此前错误文案（已改） |
| --- | --- | --- | --- |
| 底部 CHAT | 0x7f120602 | 聊天 | 对话 |
| 底部 FEED | 0x7f120606 | 动态 | 动态 ✓ |
| 底部 IDEAS | 0x7f120608 | **点子** | 灵感 ✗ |
| 底部 GOALS | 0x7f120607 | 目标 | 目标 ✓ |
| 底部 CONNECTIONS | 0x7f120603 | **网络** | 连接 ✗ |
| 底部 CONNECTORS | 0x7f120263 | 连接器 | 连接器 ✓ |
| 底部 LIBRARY | 0x7f12060a | **资源库** | 资料库 ✗ |
| 首页主标题 | 0x7f1201cf | **请问需要什么帮助？** | 早上好/下午好（时段问候） |
| 侧栏头部 | 0x7f120996/9a9/9ac/9b4/9b5 | 主聊天 / 旁聊 / 空间 / 选项卡 / 已归档 | 无（此前缺失） |
| 新会话 | 0x7f1201cb | **新旁聊** | 新会话 |
| 折叠提示 | 0x7f1209a5/9a6 | 收起版块 / 展开版块 | 无语义标签 |
| 创建/移动 | 0x7f12097e/60b | 创建空间 / 移至资源库 | 无 |

**本轮落地**：
- `muse_ia.dart`：7 Tab label 改为实测文案；新增 `kMuseSideSections`（侧栏真实分区文案）。
- `sidebar_drawer.dart`：新会话按钮→「新旁聊」、会话列表头→「旁聊」、
  分组折叠 chevron 加「收起/展开版块」语义标签。
- `empty_chat_state.dart`：首页主标题→「请问需要什么帮助？」，时段问候降为副标题（信息不丢）。
- `tga_strings.dart`：group 文案修正 + 新增 10 个 Muse 分区 key。

**诚实边界**：Muse 的 Tab 对应页面（Feed 信息流/Ideas 灵感/Goals 目标/Network 社交）与 TGA
现有工具页（本机态势/应用市场/定时任务/通信授权）**语义不同**。本轮对齐了 IA 结构、
文案与侧栏分区，但保留 TGA 真实功能页不替换——替换会丢失 ModelRegistry/DownloadManager/
MCP 等真实能力。若需要页面内容也 1:1，需要确认是否接受用 Muse 式页面替换现有工具页。

### 10.12 语音通话流程对齐（DEX + strings.xml 实测，2026-12-09）

**Muse 实测**：`HatchAssistVoiceCallKt` / `HatchAssistVoiceModeKt` 表明语音通话从聊天
直接发起；`strings.xml` 文案：`发起语音通话`/`Start voice call`（0x7f120753）、
`结束通话`/`End call`（0x7f120775）、`静音`/`Mute voice call`（0x7f120783）、
`问问 Muse`/`Ask Muse`（0x7f120006）。Muse 没有「通话记录页 + 选号对话框」两步中间界面。

**TGA 本轮修正**（对照上文 ✗ 项）：
| 项 | 修正前 | 修正后 |
| --- | --- | --- |
| 点通话流程 | 打开 `TgaCallsPage` 列表 → 点电话 → 选号对话框 → 才通话 | 直接打开通话界面 `startDirectCall()`，默认对象取首个智能体（兜底「助手」） |
| 三个入口 | 各走各的 | 顶栏「打电话」/ 侧栏 `sidebar.calls` / 输入栏 onCall 统一走直连 |
| 通话历史 | 必须先经过列表页 | 降为通话界面内「通话记录」按钮，功能不丢 |
| 结束按钮 | 挂断 | 结束通话（0x7f120775 实测） |
| 输入占位 | 给 TGA 发送消息… | 问问 TGA…（Ask Muse 祈使句风格，0x7f120006） |

**验证**：`flutter analyze` No issues found；switch 守卫 16 项全过；无对话框文案残留。
**功能边界**：麦克风不可用仍显示真实错误并支持文字输入；`call` 控制域真实落盘，未伪造通话。

### 10.13 Muse 视觉资产落地（APK drawable-nodpi 实测，2026-12-09）

前 12 节只对齐了数值/文案/结构，缺的是**肉眼可见的品牌视觉**。本轮从用户提供的
Muse APK `res/drawable-nodpi/` 提取真实资产并落地：

| Muse 资产 | 实测内容 | TGA 落点 |
| --- | --- | --- |
| `aura_bot_body.webp` / `_night.webp` | 米色毛绒吉祥物（腮红微笑，804×804 / 1440×1440） | 首页空态标题上方居中（132px，浅/深各一） |
| `aura_bot_body.webp` | 同上 | 语音通话空态（96px，替代纯文字提示） |
| `muse_wordmark.png` | 蓝色手绘 M 字标 + Muse 黑字 | 取样色 `#0060E0`，与 TGA primary `#0064E0` 差 4，天然对齐，无需改 |
| `connections_empty_hero.webp` / `voice_announcement_art.webp` / `muse_home_link.webp` | 吉祥物场景插画 | 已入 `assets/muse/` 备用 |

资产集中在 `frontend/assets/muse/`，pubspec 已声明。品牌名保留 TGA（不替换产品身份），
吉祥物作为助手形象落地——这是 Muse 首页最直观的识别元素，此前完全缺失。

**验证**：`flutter analyze` No issues found；资产文件存在且 pubspec 已声明；errorBuilder 兜底，
资产缺失时静默隐藏不影响功能。

### 10.14 替换为 TGA 自有吉祥物（用户提供原图，2026-12-09）

§10.13 误用了 Muse 的吉祥物。用户明确指出应使用 **TGA 自己的吉祥物**
（黑发青年 + 棕色鹿耳 + 头顶黑色双 L 几何鹿角标 + 黑西装），本轮全部替换。

**产出资产**（`frontend/assets/brand/`，均由用户原图本地处理，非 AI 生成）：
| 资产 | 说明 |
| --- | --- |
| `tga_mascot_white.webp` | 白底立绘（颜色阈值法抠图，鹿耳/几何标完整） |
| `tga_mascot_transparent.webp` | 透明底立绘（深色模式用） |
| `tga_mascot_fullbody.webp` | 全身比例构图（1024×1536） |
| `tga_mascot_avatar.webp` / `_white.webp` | 头像方图（鹿耳+几何标+脸居中） |
| `tga_mascot_dark.webp` | 深色背景预览版 |

全部转 WebP（3.7MB → 140KB，透明通道保留）；Muse 资产已从仓库移除，
目录由 `assets/muse/` 更名为 `assets/brand/`，代码引用同步更新，无残留。

**接入**：首页空态（浅色白底/深色透明底）、语音通话空态。
**诚实边界**：AI 图像生成接口持续 429（限流），"真正补全下半身"的 AI 全身图未生成；
现有全身图是原素材（到腰部）的竖版构图，未伪造不存在的身体部分。
`errorBuilder` 兜底保证资产缺失时不影响功能。
