# 洞察足迹地图「近一年封顶 + 10 万公里全链路优化」（方案 1 + A）：Spec 与 Plan

日期：2026-12-20（Asia/Shanghai）。状态：已完成（已上线并发布，达到预期效果）。涉及仓库：`kilowise-server`（后端）、`kilowise`（iOS 客户端）。

进度追踪见：[process_footprint-past-year-optimization.md](../../process/process_footprint-past-year-optimization.md)。服务端分阶段 TDD 计划见：`../kilowise-server/docs/superpowers/plans/2026-12-20-footprint-past-year-optimization.md`。

---

## 一、背景、容量预估与验收判据

### 1.1 背景与目标
1. 原洞察周期为 `30 天 / 今年 / 全部`，其中「全部」对应 `/v2/vehicles/{id}/track` 无时间下限的全库扫描。随车龄增长，数据量与查询耗时完全不可控。
2. 用户决策确认按 **「1（保留 30 天 / 今年 / 近一年）+ A（全链路闭环）」** 改造：
   - 洞察周期调整为 **`30 天 / 今年 / 近一年`**，前后端统一封顶最大查询跨度为近一年（客户端 365 天，服务端硬限 366 天）。
   - 容量设计按极限场景 **1 年 10 万公里** 预估，同时覆盖 **高频重复通勤**（~6,500 趟/年，500 万–1,000 万行 `positions`）与 **长途自驾游**（~500 趟/年，240 万–480 万行 `positions`）两类极端负载。

### 1.2 1 年 10 万公里容量基线（现状痛点）
1. **DB 扫描与超时**：当前 `trackSQL` 无任何服务端缓存，每次全量扫 `positions` 做 `GROUP BY drive_id, bucket` + `ORDER BY` + 多轮 DP + 全量 GCJ-02，1 年 500 万–1,000 万行在低配机器上耗时可达 5–25 秒，逼近 `30s` `statement_timeout` 与客户端 `30s` 超时；且 `refreshTrack` 用 `try?` 吞错，超时后不会按需重试。
2. **重复通勤挤占点数预算**：DP 保留每段首尾 2 点，6,500 趟重复通勤保底就吃掉 13,000+ 点，迫使全局 `tolerance` 涨到 300 m–1.1 km，不仅重复画几百遍同一条路，还把长途自驾弯道压成大直线。
3. **客户端段数卡顿**：`FootprintMapCanvas` 为每趟行程建一个独立 SwiftUI `MapPolyline`，数千段叠加且每次拖拽抽屉/点选地点都会重建 `ForEach`，交互明显掉帧；预览卡 `RoutePicture.footprint` 重复构建两遍 `UIBezierPath` 且无位图缓存。

### 1.3 验收判据
1. **向后兼容（零 Protobuf 破坏）**：
   - 不改动 `proto/kilowise.proto` 与 `TrackData` / `TrackSegment` 线格式；
   - 不带 `dedupe` 参数的 `/v2/vehicles/{car_id}/track` 保持 `dedupe=false`（不影响实时驾驶路线 `every=5, max_points=2000` 及外部调用）；
   - 老版本客户端调用无日期参数的 `/track` 时，服务端自动收敛到近 365 天，不报错、不炸库；新客户端连老服务端时，老服务端忽略 `dedupe=true` 正常返回。
2. **时间窗口硬限制**：
   - 洞察周期为 `30 days`（`30 天`）/ `This year`（`今年`）/ `Past year`（`近一年`，365 天滚动窗口）；
   - 服务端 `/v2/vehicles/{car_id}/track` 对 `end_date - start_date > 366 天` 返回 RFC 9457 `422 Problem`。
3. **性能与精度指标（1 年 10 万公里合成基准验证）**：
   - **高频重复通勤基准**（6,500 趟、~100 万分桶点、高度重叠通勤 + 少量长途支线）：开启 `dedupe=true` 后，输出 `pointCount <= 24,000`、`segmentCount` 下降 ≥ 80%，长途支线保持细粒度精度（最终 `tolerance` 显著低于未去重）；
   - **长途自驾游基准**（500 趟、~48 万分桶点、低重叠）：`dedupe=true` 不误删主路与立交/十字交叉路段，总点数严格 ≤ `max_points`；
   - **服务端增量缓存命中**：二次请求同车（无新行程）或从 `pastYear` 切到 `year` / `month`（共享 `every=15`）时，**0 次 `positions` 表扫描**，服务端响应进入毫秒级；新增 1 趟行程后仅查询该新增 `drive_id`；
   - **客户端渲染**：全屏地图折线合并为 ≤ 2 个 `MKMultiPolyline` overlay（总段数无论 100 还是 5,000 恒定 O(1) overlay），拖拽抽屉与点选地点不重建折线 overlay；预览卡投影次数减半并命中轻量位图缓存。
4. **工程约束与验证**：
   - 服务端：`go vet ./...`、`go test -race -count=1 ./...`、新增 track benchmark、`GOOS=linux GOARCH=amd64 go build ./cmd/kilowise-server` 全绿；
   - 客户端：**不新增 `.swift` 文件**（保持 `Kilowise.xcodeproj` 与 `project.yml` 零漂移），`python3 scripts/check-localizations.py` 6 语种 0 告警；核心纯 Swift 逻辑单测验证，完整 Xcode iOS 模拟器测试标注待 Xcode/CI 验证。

---

## 二、跨端契约与核心算法设计

### 2.1 接口契约：`GET /v2/vehicles/{car_id}/track`

保留现有全部参数与 v2 Protobuf 响应结构，做两项向后兼容增强：

1. **最大时间窗口硬限制（`maxTrackWindow = 366 * 24h`）**：
   - `start_date` 与 `end_date` 均省略：默认 `end = now(UTC)`，`start = end - 365d`；
   - 仅传 `end_date`：`start = end - 365d`；
   - 仅传 `start_date`：`end = now(UTC)`；若 `end - start > 366d` 返回 `422`；
   - 两者均传：若 `end - start > 366d` 返回 `422`（detail：`"Track time range must not exceed 366 days."`）。
   - 366 天为闰年与跨时区边界留出 1 天缓冲；客户端 `pastYear` 固定发 365 天窗口，永不触碰 422。
2. **可选空间去重开关 `dedupe`**：
   - 布尔参数，默认 `false`（`c.queryBool("dedupe", false)`），非法值返回 `422`；
   - 足迹地图三档（`month` / `year` / `pastYear`）统一传 **`every=15&max_points=24000&dedupe=true`**；
   - 统一 `every=15` 是关键设计：三档共享服务端同一份 `(carID, every=15, driveID)` 行程缓存，`pastYear` 同步完后，切到 `year` / `month` 实现 **100% 缓存命中、零 `positions` 查询**；
   - 实时驾驶路线（`AppEnvironment.swift`）保持 `every=5&max_points=2000&min_segment_points=2`（不传 `dedupe`，走 `false`），确保单趟折返路段不被裁剪。

### 2.2 服务端两级增量缓存（`kilowise-server`）

1. **一级：已完成行程轨迹缓存（`TrackCache`）**
   - **不变性基础**：TeslaMate 中 `drives.end_date IS NOT NULL` 的已完成行程，`positions` 不会再变。
   - **缓存键**：`trackDriveKey{carID int16, bucketSeconds int64, driveID int64}`。
   - **缓存值**：原始分桶后的 `segment{lat, lon []float64}`（约 16 B/点；1 年 10 万公里 `every=15s` 约 30 万–68 万点 ≈ **5–11 MB**）。
   - **容量控制**：进程内并发安全 LRU + 字节预算上限（默认 `64 MiB`，可配置），超限淘汰最久未用条目，防止多车部署无限占内存。
   - **查询流程**：
     1. 先查 `drives` 表拿到重叠 `[start, end]` 的 `(id, start_date, end_date, completed)`（单车数千行，< 5 ms）。
     2. 分类每个行程：
        - **边界行程**（`start_date < start` 或 `end_date > end`）与 **进行中行程**（`!completed`）：不入/不读整行程缓存，直接按原 `p.date` 边界精确查询，保证结果与未缓存 SQL 100% 数学等价。
        - **完整落在 `[start, end]` 内的已完成行程**：优先命中 `TrackCache`；仅对未命中的 `drive_id` 列表按块（每批最多 `400` 个 `drive_id`，利用 `(drive_id, date)` BRIN 索引）批量查 `positions` 聚合，每批结果立刻写回 `TrackCache`（即使冷启动客户端中途断连，已拉取的批次也不浪费，下次秒续）。
     3. 并发保护：按 `(carID, bucketSeconds)` 做 `singleflight` / 互斥防惊群，避免并发冷查打爆 DB。
     4. 旁路安全：缓存异常或未注入时直接降级走现有 `GetTrackPoints`，不拖垮主流程。
2. **二级：装配结果短缓存**
   - 键：`(carID, bucketSeconds, startHour/Day, endHour/Day, tolerance, maxPoints, minSeg, dedupe, gcJ02, drivesFingerprint)`；
   - `drivesFingerprint` 由本次涉及的已完成行程数、最大已完成 `drive_id` 与进行中行程状态构成（有进行中行程时跳过结果缓存，保证实时性）；
   - 上限少量条目（如 16 条 LRU），让同一天在 `30 天 / 今年 / 近一年` 间反复切换时，跳过 DP、去重与 GCJ-02 编码，耗时 < 1 ms。

### 2.3 服务端空间路段去重算法（`internal/geo/dedupe.go`）

目标：在 $O(P)$ 时间、零 Protobuf 改动下，把高频重复通勤压掉 ~95%+，同时保留「常走的路自然更亮」的视觉层次且不误伤十字交叉路。

1. **前置细抽稀**：先对每段以请求初始 `tolerance`（默认 `0.00008°`，约 9 m）做一次 Douglas-Peucker，消除低速抖动并减少输入点数。
2. **排序策略**：按行程点数/几何长度**从长到短**排序，使完整主干道行程优先成为连续主线，短途重复行程只保留独有支线/绕路，避免碎段。
3. **格网 + 方向桶覆盖计数（`maxPasses = 2`）**：
   - 格网尺度：`cellLat = 0.00035°`（约 39 m），`cellLon = 0.00035° / max(cos(lat), 0.1)`，覆盖 GPS 漂移与双向多车道宽度，同时区分相邻平行城市街道。
   - 无向方向桶 `dir4 ∈ {0, 1, 2, 3}`（按 45° 划分水平/主对角/垂直/副对角）：立交桥或十字路口垂直穿越通勤干道时落入不同 `dir4`，**绝不误删交叉路**。
   - 键打包为 `uint64`（`gx | gy | dir4`），记录全局已保留通过次数 `count`（上限 `maxPasses = 2`）。
   - 对单趟行程的每条子边 `P_i → P_{i+1}`：
     - 沿边按步长 `cellLat` 采样覆盖到的 `(gx, gy, dir4)` 集合；
     - 若存在任意采样格 `count < maxPasses`，保留该子边（拼入当前输出 run），并将这些格在本趟结束后统一 `+1`（同一趟内单格最多计 1 次，避免原地慢行自饱和）；
     - 若全部采样格已达到 `count >= maxPasses`，在此处断开 run，丢弃冗余重叠边；
     - 仅输出 `len(run) >= 2` 的有效子段。
4. **预算硬收敛（`fitToBudget` 强化）**：
   - 去重后再走 `fitToBudget(segments, tolerance, maxPoints)`；
   - 兜底硬上限：若 `tolerance` 达到 `0.02°` 后总点数仍超 `maxPoints`（例如极端超多极短孤立段），按几何长度从短到长丢弃最微小的碎段，直至 `total <= maxPoints`，确保点数与包体绝对可控。
5. **为何 `maxPasses = 2`**：
   - 既将 500 趟通勤压缩到 2 趟（减少 99.6%），又保留客户端 `opacity = 0.6` 叠两层 `1 - 0.4² = 0.84` 的“常走路更亮”视觉层次，且零协议改动。

---

## 三、客户端设计（`kilowise`）

> 工程约束：**不新增任何 `.swift` 文件**，全部改动落入现有文件，保持 `Kilowise.xcodeproj` 与 `project.yml` 零漂移。

### 3.1 周期模型与文案（`InsightsFigures.swift`、`Localizable.strings`、`DemoExperience.swift`）
1. `InsightsPeriod`（[InsightsFigures.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Core/Insights/InsightsFigures.swift#L5-L25)）：
   - `case month, year, pastYear`（移除 `case all`；`@SceneStorage("insights-period")` 遇旧值 `"all"` 自动回退 `.month`）；
   - `title`：`"30 days"` / `"This year"` / `"Past year"`；
   - `range(now:calendar:)`：
     - `.month`：`[today - 29d, tomorrow)`（不变）；
     - `.year`：`[Jan 1, tomorrow)`（不变）；
     - `.pastYear`：`[today - 364d, tomorrow)`（固定 365 个自然日，整天不变，便于缓存键稳定）；
   - `column`：`.month` 用 `.day`，`.year` 与 `.pastYear` 用 `.month`。
2. 6 语种文案更新（`en` / `zh-Hans` / `zh-Hant` / `ja` / `de` / `fr`，并通过 `python3 scripts/check-localizations.py`）：
   - `"All time"` → `"Past year"`（简体/繁体：`近一年`；日：`過去 1 年`；德：`Letzte 12 Monate`；法：`12 derniers mois`）；
   - `"Offline, only the all-time footprint is available"` → `"Offline, only the past-year footprint is available"`（简体：`离线时只能查看近一年的足迹`；繁体：`離線時只能檢視近一年的足跡`；其余语种对应更新）。
3. `DemoExperience.seedTrack`（[DemoExperience.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Core/Demo/DemoExperience.swift#L596-L610)）：
   - 仅打包 `InsightsPeriod.pastYear.range(now: now)` 内的示例行程，并写入 `windowStart`。

### 3.2 轨迹同步、请求参数与持久化失效（`KilowiseServerClient.swift`、`PersistenceModels.swift`、`AppEnvironment.swift`、`Footprint.swift`）
1. `KilowiseServerClient.track` / `trackResponse`（[KilowiseServerClient.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Core/API/KilowiseServerClient.swift#L275-L299)）：
   - 增加可选参数 `dedupe: Bool = false`，为 `true` 时附加 `dedupe=true`；
   - 足迹调用统一使用 `every: 15, maxPoints: 24_000, dedupe: true`；实时驾驶路线保持 `every: 5, maxPoints: 2_000, minimumSegmentPoints: 2, dedupe: false`。
2. `TrackRecord`（[PersistenceModels.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Core/Persistence/PersistenceModels.swift#L241-L281)）：
   - 新增可选属性 `var windowStart: Date?`（SwiftData 轻量原位迁移）；
   - 旧版本存量记录 `windowStart == nil`，升级后自动触发一次刷新，将历史“全部”数据替换为“近一年”。
3. `refreshTrack` 与 `footprint(for: .pastYear)`（[AppEnvironment.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/App/AppEnvironment.swift#L2102-L2129)、[Footprint.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Core/Insights/Footprint.swift#L52-L88)）：
   - `refreshTrack` 使用 `InsightsPeriod.pastYear.range(now:)` + `every: 15, maxPoints: 24_000, dedupe: true` 拉取并记录 `windowStart = range.lowerBound`；
   - 跳过刷新的充要条件：`existing.windowStart == range.lowerBound && (newestDrive == nil || (existing.coversUntil != nil && existing.coversUntil! >= newestDrive!))`（跨天或有新行程均自动滚窗刷新）；
   - `footprint(for: .pastYear)`：若本地 `TrackRecord` 已匹配当日 `windowStart` 与 `newestDrive`，直接后台线程解码返回；若缺失或过期（例如后台同步曾失败/超时），在线按需拉取并回写 `TrackRecord`，断网时降级返回旧的本地 `TrackRecord`（若存在）或 `.offline`。

### 3.3 客户端地图与预览卡渲染优化（`FootprintMapCanvas.swift`、`FullScreenFootprintView.swift`、`RoutePicture.swift`、`FootprintPreviewCard.swift`）
1. **全屏地图单层渲染**（[FootprintMapCanvas.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/SharedUI/Maps/FootprintMapCanvas.swift)、[FullScreenFootprintView.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Features/Insights/FullScreenFootprintView.swift)）：
   - `FootprintMapCanvas` 改为 `UIViewRepresentable` 包装 `MKMapView`；
   - **折线**：所有 `segments` 构造成单个 `MKMultiPolyline`（当 `segments.count <= 400` 时叠加 1 个光晕 `MKMultiPolyline` + 1 个主线 `MKMultiPolyline`，超过 400 时仅 1 个主线 `MKMultiPolyline`），通过 `MKMultiPolylineRenderer` 一次绘制；
   - **渲染隔离**：`Coordinator` 记录上次已挂载的 `segments` 指纹/引用，仅在轨迹真正变更时更新 overlays；拖拽抽屉（`detent`）、切换地点选中态（`selection`）或更新边距（`safeAreaInsets`）**绝不重建折线 overlay**；
   - **地点标注**：保留 `dotLimit = 150`（加当前选中项），使用可复用 `MKAnnotationView` 增量 diff，选中切换只刷新 2 个标注视图；
   - **底图与相机**：保持 `FootprintBaseMap`（`automatic` / `night` / `pale` / `satellite`，关闭 POI，平视弱化）与 `showsScale = true`，保持 `overview`、点击地点聚焦（1,600m 跨度）、重置相机按钮及所有既有 `accessibilityIdentifier` 不变。
2. **预览卡与离线回退优化**（[RoutePicture.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/SharedUI/Maps/RoutePicture.swift#L22-L45)、[FootprintPreviewCard.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Features/Insights/FootprintPreviewCard.swift)、[FootprintMapCanvas.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/SharedUI/Maps/FootprintMapCanvas.swift#L115-L135)）：
   - `RoutePicture.footprint`：将所有坐标投影成单个 `CGMutablePath`（或一次构建 `[UIBezierPath]`），光晕与主线复用同一路径，消除 2× 重复 `snapshot.point(for:)` 投影；当 `segments.count > 400` 时同样跳过光晕；
   - `FootprintPreviewCard` 增加轻量内存 `NSCache`（最多缓存 12 张，键含 `period` / `isDark` / 尺寸 / 轨迹指纹），切 Tab 或从详情返回秒出图，不反复触发 `MKMapSnapshotter`；
   - `FootprintTrace` 合并全部段为单个 `Path` 描边，减少主线程 `Canvas` 绘制调用。

---

## 四、客户端分阶段 TDD 实施计划（`kilowise`）

> 建议顺序：先完成 `kilowise-server` 阶段 1–3，再按以下阶段推进 `kilowise`。

### 阶段 1：周期模型改为 `30 天 / 今年 / 近一年` 与本地化
1. 先改/补单测（[InsightsTests.swift](file:///Users/incaier-m4/personal/kilowise/KilowiseTests/InsightsTests.swift)）：
   - `InsightsPeriod.pastYear.range(now:calendar:)` 精确覆盖 365 天且同日不变；
   - `InsightsSnapshot` 在 `.pastYear` 下排除 365 天以前和无日期的行程；
   - `FootprintTests` 验证 `.month` / `.year` / `.pastYear` 均携带 `start_date`、`end_date`、`every=15`、`max_points=24000`、`dedupe=true`，且离线时 `.pastYear` 可读本地 `TrackRecord`。
2. 实现：`InsightsFigures.swift`、`KilowiseServerClient.swift`、`PersistenceModels.swift`、`Footprint.swift`、`AppEnvironment.swift`、`DemoExperience.swift`、6 份 `Localizable.strings`、`InsightsUITests.swift`（`segment-pastYear`）。
3. 验证：`python3 scripts/check-localizations.py` 通过；核心 Swift 逻辑验证通过后阶段提交。

### 阶段 2：全屏 `MKMultiPolyline` 渲染隔离与预览卡缓存
1. 补测（[InsightsTests.swift](file:///Users/incaier-m4/personal/kilowise/KilowiseTests/InsightsTests.swift)）：
   - `FootprintDrawing` / 预览缓存键在周期、暗色模式、尺寸、轨迹变更时准确失效；
   - 坐标分组/去重渲染辅助函数（如 `MKMultiPolyline` 构建、overlay 指纹判定、annotation diff 集合计算）单测覆盖。
2. 实现：`FootprintMapCanvas.swift`、`FullScreenFootprintView.swift`、`RoutePicture.swift`、`FootprintPreviewCard.swift`。
3. 验证：`python3 scripts/check-localizations.py` 与语法/单测检查通过后阶段提交；记录需在 Xcode / 真机验证的全屏地图手势、抽屉动画、暗黑底图与 UITests 清单。

---

## 五、额外发现（不在本次范围，仅记录）

1. [FleetHistorySync.swift](file:///Users/incaier-m4/personal/kilowise/Kilowise/Core/Synchronization/FleetHistorySync.swift#L14-L16) 翻页上限为 `60 × 100 = 6,000` 趟行程；在极端 1 年 10 万公里高频短途（~6,500 趟）场景下，本地行程/地点统计会触顶截断，后续可独立评估按时间窗同步或调高上限。
