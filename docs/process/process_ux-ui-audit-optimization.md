状态：已完成 | 更新：2026-12-23 (Agy) | 分支/路径：main @ ~/personal/kilowise

## 目标

1. 按 5 个阶段落地 2026-12-23 交互与界面审计的全部 P0 / P1 / P2 优化，并保持 `Kilowise.xcodeproj` 与 `project.yml` 零差异、六语本地化零问题。
2. 将全部 GitHub Actions macOS 工作流（`main.yml`、`test.yml`、`screenshots.yml`）默认切换为 Intel 构建机（`macos-26-intel`，保留 `use_intel` 开关以按需切回 ARM）。
3. 精简冗余 UI 测试、分片并行执行并修复实测暴露的交互与测试稳定性缺陷，完成 GitHub Actions `Tests`（6/6 全绿）与 `Build iOS IPA` 产物验收。

## 提交清单（基线 `2a32efc` 之后）

1. `2fabf80` — 阶段一：P0 缺陷、底栏壳层、无障碍触控与 Reduce Motion 守卫
   - `RootPage` 无车辆空态补充设置入口与重试按钮；`TelemetryLineChart` 非日历时间轴补 `endPadding` 修复 12 小时制中文时间截断；`ActivityTabView` + `MainTabView` 筛选态胶囊化并在底栏搜索键显示活跃态；`DriveDetailView` 统一速度曲线与摘要卡口径；`VehicleSwitcher` 更新六语换车提示；`ShellBar` 统一宽屏/横屏高度、洞察时段按钮补上下箭头、支持重选回顶并修正 iPad 时间线右侧详情底距；补齐 44pt 触控目标、图表选点触觉反馈与 Reduce Motion 守卫，同步更新 `docs/design-system.md`。
2. `58fc9d2` — 阶段二：「此刻」页、充电水位与全屏实时地图
   - `DrivingNow` / `DrivingMap` 补全屏提示、修正 `scrollBounceBehavior`、补中文标题间距并统一演示横幅；`ParkedNow` / `NowHistory` 补右箭头、修正右侧对齐并在 `showsTime` 下保留事件色标；`ChargingNow` 优化水位边缘与胎压快捷入口；`LiveMapScreen` 传入实测 `coveredTop` / `coveredBottom` 避让底卡、补仪表快捷入口、统一扁平分段风格并在驾驶结束时改为温和提示条；`CarLocationView` 离线中性标记并补地址/坐标复制。
3. `2ff829a` — 阶段三：时间线搜索/筛选、充电详情与海拔单位
   - `ChargeDetailView` + `BatteryBar` 将核心 4 格指标提到图表上方、新增 `[start, end]` 增量高亮与短充兜底结论、实现 4 曲线选点时间联动与下拉刷新；`ActivityTabView` / `ActivityFilterSheet` 美化搜索与内置清除、离线空态补重试、补数字键盘完成键与起止日期防反转校验；统一英制海拔/爬升单位（ft）。
4. `b62d890` — 阶段四：洞察页内切换时段、充电点选与图表细节
   - `ChargingLedgerView`、`DrivingEfficiencyView`、`FullScreenFootprintView` 支持页内切换时段（前两页补下拉刷新）；`FullScreenFootprintView` 顶部补状态栏渐隐保护、半屏抽屉加「搜索地点」展开入口；`ChargingMapCard` 全屏地图支持点选站点查看汇总卡片；`BatteryHealthCard` 折线增加 `minimumSpan` 避免微小波动夸大并补分割线；优化 `ColumnChart` 与 `EnergyAndCostDetailView` 标签、单价副标、正温度 `+` 号与柱图语义色。
5. `f4821eb` — 阶段五：服务器地址/凭据原位编辑、引导页风格统一与设置页打磨
   - `EditServerView` + `AppEnvironment` 支持修改已有服务器 URL、HTTP 开关与认证凭据并保留本机历史缓存；`ServerConnectionSections` 密码/Token 补显隐切换；`AddServerView` 失败时仍展示 4 项连通性检查并自动滚动到反馈区；`OnboardingView` 统一为 `SettingsPage` 扁平风格；`SettingsView` 区隔演示按钮与提示并归并版本项；`NotificationSettingsView` 权限被拒提供跳转系统设置并在回前台时刷新；补交互式收起键盘、数字键盘完成栏与 VIN 复制反馈。
6. `4852f43` — CI：三个 macOS 工作流（`main.yml`、`test.yml`、`screenshots.yml`）均默认使用 `macos-26-intel`（保留 `use_intel` 输入开关）。
7. `497f4b3`、`68f236a` — 测试提速与精简：将 UI 测试由 71 个冗余拆散用例整合为端到端高信号用例（保留全部 647 个单元测试与所有关键交互断言）；`test.yml` 引入 SPM 缓存、构建与模拟器并行启动、`build-for-testing` / `test-without-building` 及 iPhone 三分片并行。
8. `5c69a83` — 缺陷修复与分片均衡：
   - 修复上游 `4ac59ca` 引入的 `ChargingMapCard.preview` 命中测试回退（在 `Button` label 内以 `ZStack { DS.elevated; map(...).allowsHitTesting(false).accessibilityHidden(true) }` + `.contentShape(.rect)` 包裹并关闭 `FloatingControlLabel` 命中，去掉外层冗余 `.accessibilityElement(children: .ignore)`）。
   - 修复 `DiagnosticsUITests` 5 连点版本号因逐次查询元素导致超时的问题（改用单次计算的应用坐标连点）。
9. `6b7b62c`、`a65abd4`、`fac0f54` — UI 测试可靠性与超时调优：
   - `FootprintUITests` 明确等待抽屉 `Half open` 状态并补 `footprint-search` 的 `hasKeyboardFocus` 聚焦确认重试。
   - `WideLayoutUITests` 按 Tab 拆为 4 个独立宽屏用例（`Vehicle`+竖屏、`Charging`、`Activity`、`Insights`），避免软件渲染的 Intel iPad 模拟器在单进程内跨 Tab 叠加多层实时 `MKMapView` 导致主线程卡死。
   - `test.yml` 配置 `-test-timeouts-enabled YES`、600s 单测超时上限与 `-retry-tests-on-failure -test-iterations 2`。

## 关键取舍记录

- **未增删 `.swift` 文件**：本机无 Xcode / XcodeGen，保持文件清单不变以确保远端 XcodeGen `2.49.1` 对 `Kilowise.xcodeproj` 校验 0 差异。
- **单测完整保留、UI 测试整合**：647 个单元测试仅耗 ~94 秒，全部保留；慢路径集中在 Intel 无 Metal GPU 环境下的 UI 测试，按用户旅程合并后从 71 个精简至 26 个活跃 UI 测试（另 4 个 `ScreenshotCaptureTests` 仅截图工作流启用），兼顾覆盖度与时长。
- **IPA 产物复用判断**：`5c69a83` 之后仅修改 `KilowiseUITests/` 与 `.github/workflows/test.yml`，`Kilowise/`、`Kilowise.xcodeproj`、`project.yml` 零改动，故 `5c69a83` 构建的 `Kilowise-1.0.45-ipa` 与当前 `main` 应用二进制完全一致。

## 验收证据

1. **本地静态校验**（`fac0f54`）：
   - `swiftc -parse` 全仓 Swift 文件 0 错误。
   - `python3 scripts/check-localizations.py`：`722 strings in 6 languages, 0 problems`。
   - `.github/workflows/test.yml` YAML 语法校验通过。
2. **GitHub Actions `Tests`（Run `51384273501`，提交 `fac0f54`，Intel `macos-26-intel`，6/6 全部 `success`）**：
   - `Every string is translated`（Job `158761844989`）：`success`，5s。
   - `Unit tests`（Job `158761844569`）：`success`，23m47s（XcodeGen `2.49.1` 0 差异 + 647 tests，5 skipped，0 failures）。
   - `UI tests (iPhone · Vehicle & Live)`（Job `158761844580`）：`success`，29m13s（7 tests，0 failures）。
   - `UI tests (iPad)`（Job `158761844869`）：`success`，31m11s（4 tests，0 failures）。
   - `UI tests (iPhone · Settings & A11y)`（Job `158761844026`）：`success`，34m58s（11 tests，4 screenshot skipped，0 failures）。
   - `UI tests (iPhone · Activity & Insights)`（Job `158761844912`）：`success`，42m56s（8 tests，0 failures）。
3. **GitHub Actions `Build iOS IPA`（Run `51341439409`，提交 `5c69a83`，Intel `macos-26-intel`，应用源码与 `fac0f54` 零差异）**：
   - 状态：`success`，耗时 6m37s。
   - 产物：`Kilowise-1.0.45-ipa`（11,538,112 bytes，未过期）。

## 未决事项

- 无。若后续希望进一步缩短 CI 总耗时，可将 `Build and boot simulator` 产出的 `DerivedData` 编译产物在 `test.yml` 拆分为单次构建作业复用给各 UI 分片（当前为 5 个 macOS 并发作业同时编译，已能在 ~43 分钟内全部跑完）。
