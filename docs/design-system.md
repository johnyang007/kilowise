# Kilowise design system

The specification is the section below: colours, type scale, spacing, motion and accessibility are defined there and nowhere else. The rest of this page says where each part lives in the code and how to use it.

## Where it lives

| What | File |
| --- | --- |
| Colours, type roles, spacing, radii | `SharedUI/Theme/DesignTokens.swift` (`DS`, `Tone`, `TextRole`) |
| Touch feedback | `SharedUI/Theme/Haptics.swift` |
| Cards, tiles, rows, page columns | `SharedUI/Components/GlassCard.swift` |
| Buttons | `SharedUI/Components/Buttons.swift` (`.prominent`, `.quiet`) |
| Settings pages | `SharedUI/Components/SettingsPage.swift` |
| Empty, loading and error states | `SharedUI/Components/EmptyAndLoadingViews.swift` |
| Charts | `SharedUI/Charts/` |
| Maps and route pictures | `SharedUI/Maps/` |

## Rules

1. **Colour means something.** Green is charge, blue is live or driving, amber is fast charging or caution, red is a real alert. Nothing is tinted for decoration.
2. **Fill and text are different colours.** Use `Tone.fill` for marks and `Tone.text` for words. The light-mode fills do not reach 4.5:1 as text. `DesignTokenTests` computes the contrast of every pair; add a new colour there first.
3. **Colour is never the only signal.** A warning also has a symbol or says what is wrong in words.
4. **One vertical axis per chart.** Two measures of different scale become two charts, or one chart with a switch.
5. **Text sizes follow the system setting.** Use `.textRole(…)`. Side-by-side layouts use `AdaptiveRow` and `TileGrid`, which stack at accessibility sizes.
6. **Motion can be turned off.** Looping animation runs only while its page is visible, and not at all under Reduce Motion.
7. **Every string has a table entry** in all six languages. `python3 scripts/check-localizations.py` checks this.

## Navigation

Three tabs: Vehicle, Activity and Insights. Settings opens as a sheet from the gear beside the vehicle switcher. Full-screen covers are for maps only.

Swipe horizontally across the Activity list or its controls to switch between Drives and Charging. A tap opens a row. A drag that ends inside the row leaves its detail closed, even at the first or last segment. On the Insights home page, tap a period to select it. The vehicle bar, search field and detail views keep their own gestures.

## Specification

### Colour 色彩

以深色模式作为视觉旗舰，浅色模式同步保持通透的高级中性灰白质感；色彩严格仅用于表达语义与实时状态：

| Token 名称 | Dark Mode | Light Mode | 语义用途 |
| :--- | :--- | :--- | :--- |
| `canvas` | `#000000` | `#F4F5F7` | 页面底层画布 |
| `surfacePrimary` | `#121316` | `#FFFFFF` | 主卡片表面 |
| `surfaceElevated` | `#1B1D22` | `#EEF1F5` | 嵌套胶囊、次级区块、悬浮面板 |
| `surfaceTrack` | `#252830` | `#E2E8F0` | 进度条底槽、未选中的图表柱 |
| `hairline` | `rgba(255,255,255,0.08)` | `rgba(15,23,42,0.08)` | 1px 细腻卡片描边与分割线 |
| `textPrimary` | `#F8FAFC` | `#0F172A` | 主数字、核心标题 |
| `textSecondary` | `#94A3B8` | `#475569` | 次级标签、时间、单位 |
| `textTertiary` | `#8491A5` | `#586779` | 分组标题、坐标轴刻度 |

语义色分成**填充色**和**文字色**两套。浅色模式下填充色直接当文字用，在白底上只有 3.2–4.1:1，达不到正文要求的 4.5:1。

| Token 名称 | Dark（填充与文字同色） | Light 填充 | Light 文字 | 语义用途 |
| :--- | :--- | :--- | :--- | :--- |
| `chargeGreen` | `#30D158` | `#16A34A` | `#166534` | 充电进度、家充、健康电池、动能回收 |
| `electricBlue` | `#38BDF8` | `#0284C7` | `#0369A1` | 实时行驶、足迹航迹线、主要交互高亮 |
| `superchargeAmber` | `#FF9F0A` | `#D97706` | `#92400E` | 直流快充/超充、哨兵开启、胎压告警 |
| `alertRed` | `#FF5147` | `#DC2626` | `#B91C1C` | 仅用于真实告警（低电量、未锁车） |

- **对比度**：以上文字色在所有卡片表面和 12% 同色浅底胶囊上都不低于 4.5:1。新增配色要先算过再用。
- **不只靠颜色**：告警必须同时有图标或文字，例如胎压告警要写出「左前」，不能只变色。

### Type and density 排版与密度
- **字体**：系统 `SF Pro Display / Text` + 大号核心读数可选 `.rounded`，全部动态数值强制 `.monospacedDigit()` 防止跳动。
- **字阶对比**：
  - 主数字（电量/时速/充满时间）：`34pt–48pt Bold`
  - 卡片关键指标：`18pt–22pt Semibold`
  - 辅助指标/正文：`14pt–15pt Medium`
  - 紧凑元信息/微标签：`11pt–12pt Semibold`，适当字距（tracking `0.3`）。
- **动态字体**：上面的 pt 是默认字号下的基准值，实现时用 `@ScaledMetric` 或 `relativeTo:` 跟随系统字号，不写死。辅助功能字号下，横排的 3 列指标和胎压格改为竖排，卡片高度由内容决定。
- **圆角与间距**：主卡片 `22pt continuous`、嵌套胶囊 `14pt continuous`、页面水平留白 `16pt`、卡片间距 `12pt`。

### Motion and haptics 动效与触觉
- **数值滚动**：实时电量、功率、车速、续航均应用 `.contentTransition(.numericText())` + `.animation(.snappy(duration: 0.35))`。
- **车辆切换**：顶部车辆栏展示当前车名与电量百分比；默认样式支持左右横滑直接切换（带方向滑动与 `UIImpactFeedbackGenerator(style: .light)` 触觉反馈）及点击弹出完整车库概览面板；亦可在设置中切换为横排大标题切换栏（带 `matchedGeometryEffect` 底部短指示条滑动）。
- **状态变形**：驻车 / 充电 / 行驶卡片切换使用 `.spring(response: 0.42, dampingFraction: 0.86)`。
- **充电流光与呼吸点**：充电进度条叠加柔和线性光泽动画；在线/实时流状态指示点采用平滑脉冲呼吸。
- **图表交互**：支持单指按压滑动查看时间节点数据胶囊，每次跨点位触发 `UISelectionFeedbackGenerator`。
- **减弱动态效果**：系统开启「减弱动态效果」时，流光、呼吸点、胶囊滑动和地图飞跃全部改为静态或淡入淡出。循环动画只在所在页面可见且 App 在前台时运行。
- **VoiceOver**：每张卡合并成一句可读的话（如「电量 64%，预计 14:15 充至 80%」），图表提供文字摘要，装饰性剪影和地图底纹隐藏。

---
