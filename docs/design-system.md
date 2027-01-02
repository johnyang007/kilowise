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

1. **Colour means something.** Green is charge, blue is live or driving, amber is fast charging or caution, red is a real alert. On Now, stacked drive cards rotate through a multi-hue palette that avoids green, amber and red so consecutive trips stay distinct without colliding with charging or alerts.
2. **Fill and text are different colours.** Use `Tone.fill` for marks and `Tone.text` for words. The light-mode fills do not reach 4.5:1 as text. `DesignTokenTests` computes the contrast of every pair; add a new colour there first.
3. **Colour is never the only signal.** A warning also has a symbol or says what is wrong in words.
4. **One vertical axis per chart.** Two measures of different scale become two charts, or one chart with a switch.
5. **Text sizes follow the system setting.** Use `.textRole(…)`. Side-by-side layouts use `AdaptiveRow` and `TileGrid`, which stack at accessibility sizes.
6. **Motion can be turned off.** Looping animation runs only while its page is visible, and not at all under Reduce Motion.
7. **Every string has a table entry** in all six languages. `python3 scripts/check-localizations.py` checks this.

## Navigation

The floating Liquid Glass bottom bar has three islands: a leading round Settings button, a centred icon-only capsule for Now, Timeline and Insights, and a trailing round button that adds a server or switches vehicles on a multi-car Now page. Tapping the selected tab scrolls to the top, and holding a tab shows its large-content title. Each tab owns a navigation stack. Detail pushes hide the bar. Settings opens in a grouped sheet with a leading Close button.

Keep a compact header above each scrolling column, without duplicating Settings in the tab headers. Floating controls, map pills, segmented capsules and map overlays use native iOS 26 Liquid Glass (`ShellSurface` / `ShellGlassGroup`) with translucent material fallbacks on iOS 18–25. Driving and charging share the pinned vehicle header, a tinted overview, and two-column session figures. Tapping the inset driving map opens full-screen instruments and route controls. All four tyre pressures follow the drive figures, on Now and in the instruments. Charging targets mark their ETA on the chart when tapped. Estimated, measured and forecast segments are shown separately. On Now, the first activity card is open. Tap another to expand it, then tap the expanded card to open its detail sheet. On Timeline, the persistent search control opens text, scope and filter controls. The calendar uses the same filtered events by local start date, with month, year and Today navigation. Undated events stay on the list. Event sheets open at medium height from Now and full height from the lists. They can be resized or dismissed. Wide layouts keep their side-by-side detail.

Use overviewCard for leading figures, GlassCard and PlainSection for rounded groups, and activitySurface for rows. Keep previews inset and rounded, with full-screen maps for exploration. In Insights, the period menu applies to the whole tab. The charging ring shows energy added by AC and DC. A sector or a chip filters the sessions and their subtotal. Use the whole period for the legend.

Swipe across the header of Now to change cars, or tap the name for the list. While charging or driving, Now shows an open door, trunk or frunk and a flagged tyre under the headline. Charging also covers open windows and an unlocked car. Swipe across Timeline to switch between all events, drives and charges. Timeline groups drives and charges by day with route/power thumbnails and parked-duration separators between adjacent events; filtering hides parking intervals. Dragging a drive chart moves the cursor on the fixed map.

## Specification

### Colour 色彩

以深色模式作为视觉旗舰，浅色模式同步保持通透的高级中性灰白质感；色彩严格仅用于表达语义与实时状态：

| Token 名称 | Dark Mode | Light Mode | 语义用途 |
| :--- | :--- | :--- | :--- |
| `canvas` | `#000000` | `#F4F5F6` | 页面底层画布 |
| `surfacePrimary` | `#121316` | `#FFFFFF` | 主卡片表面 |
| `surfaceElevated` | `#1B1D22` | `#EEF1F5` | 嵌套胶囊、次级区块、悬浮面板 |
| `surfaceTrack` | `#252830` | `#E2E8F0` | 进度条底槽、未选中的图表柱 |
| `hairline` | `rgba(255,255,255,0.12)` | `rgba(22,23,27,0.10)` | 1px 细腻卡片描边与分割线 |
| `textPrimary` | `#F8FAFC` | `#16171B` | 主数字、核心标题 |
| `textSecondary` | `#94A3B8` | `#53565F` | 次级标签、时间、单位 |
| `textTertiary` | `#8491A5` | `#60636D` | 分组标题、坐标轴刻度 |

语义色分成**填充色**和**文字色**两套。浅色模式下填充色直接当文字用，在白底上有些低于 4.5:1，达不到正文要求的 4.5:1。

| Token 名称 | Dark（填充与文字同色） | Light 填充 | Light 文字 | 语义用途 |
| :--- | :--- | :--- | :--- | :--- |
| `chargeGreen` | `#30D158` | `#16A34A` | `#166534` | 充电进度、家充、健康电池、动能回收 |
| `electricBlue` | `#52C8FF` | `#0080FF` | `#005BD8` | 实时行驶、足迹航迹线、主要交互高亮 |
| `superchargeAmber` | `#FF9F0A` | `#D97706` | `#92400E` | 直流快充/超充、哨兵开启、胎压告警 |
| `alertRed` | `#FF5147` | `#DC2626` | `#B91C1C` | 仅用于真实告警（低电量、未锁车） |

- 「此刻」活动卡叠使用不透明渐变承载白字，并配细微白边高光区分层叠边界。行程卡按叠放顺序在 6 组避开充电绿、快充琥珀和告警红的多色系渐变间轮换（首张仍为招牌钴蓝：浅色 `#1559EC → #0075C9`，深色 `#1955CF → #006BB5`，其后依次为梅紫、深海青、石墨灰、靛蓝、兰莓紫）；交流充电卡与直流快充卡各自在 2 组绿系 / 琥珀系不透明渐变间交替。所有卡面起止色对白字在深浅模式下均不低于 4.5:1，由 `DesignTokenTests` 校验。地图、缩略图和行程曲线仍共用 `Tone.live.fill`，底部导航选中背景用 `Tone.live.wash`。修改轨迹样式时同步更新 `RouteSnapshotCache.version`。
- **对比度**：以上文字色在所有卡片表面和 12% 同色浅底胶囊上都不低于 4.5:1。新增配色要先算过再用。
- **不只靠颜色**：告警必须同时有图标或文字，例如胎压告警要写出「左前」，不能只变色。

### Type and density 排版与密度
系统 SF Pro 字体与等宽数字由 `TextRole` 定义。总览车速和电量 52 pt，结论 27 pt，正文 16 pt，标签 11–13 pt。页面水平留白 20 pt，触控目标至少 44 pt。辅助功能字号下指标改为竖排，时间线仍显示电量文字。

### Motion and haptics 动效与触觉

「此刻」随停车、充电、行驶状态变化切换布局。车辆切换和图表选点提供触觉反馈。系统开启减弱动态效果时停用循环动画及大幅位移。VoiceOver 可读取状态、胎压、图表摘要和选点时间。
