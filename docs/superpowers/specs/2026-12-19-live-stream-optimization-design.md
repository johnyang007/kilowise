# 实时流协议与推送频率深度优化（方案 3）：Spec 与 Plan

日期：2026-12-19（Asia/Shanghai）。状态：已完成（已上线并发布，达到预期效果）。涉及仓库：`kilowise-server`（后端）、`kilowise`（iOS 客户端）。

## 一、背景与量化判据

### 现状痛点
1. 客户端固定请求 `min_interval=0.4`（最高 2.5 Hz），每帧全量 JSON 约 1.2–1.5 KB；而数字/功率条动画时长 0.35s、地图相机 40m 才动、路线 10m 才加点，`LiveTelemetryBuffer`（上限 1,200 点）在 0.4s 频率下仅存 8 分钟，导致设置中 10/15 分钟实时图表永远装不满。
2. 服务端 `LiveCache.ingest` 无值变更比对，未过滤无关 MQTT topic（`location`、`active_route_*` 等），空闲后突发多 topic 被拆成“半更新首帧 + 全量次帧”。
3. 服务端 SSE 每连接每 20s 执行 4 条 Postgres SQL（`HasLive=true` 时 `geofence` 结果被丢弃、`updates` 几乎不变）。
4. 客户端在 SSE 正常时仍每 30s 轮询 `/state` 并主线程全量 `recomputeFleetStatistics()`；每帧 O(N) 重拼抽稀最多 3,200 点路线；无条件赋值 `statusUnits`；跨 Tab 时 `VehicleSwitcherBar` 读取 `statusFetchedAt` 触发每帧重绘。

### 验收判据
1. **向后兼容（零破坏）**：
   1. 不带 `mode`/`adaptive` 参数的 `/v1/vehicles/{car_id}/stream` 维持原 `event: state\ndata: <JSON>\n\n` 三行格式与语义；
   2. 旧服务端（`/v1` 未声明 `live_stream`）下，新 App 自动降级为全量 `event: state` 流；
   3. 严格守住「缺失即 `null`，绝不出零值」以及 `driving.autopilot` 中 `null` 与 `{"state":null,"engaged":null}` 的区分。
2. **协议与数据收益**：
   1. 服务端 MQTT 重复值/无关 topic 唤醒次数降为 0；
   2. 突发多 topic（40ms 内到达）合并为 1 帧完整快照，不再拆分半帧；
   3. 典型行驶 delta 帧体积 ≤ 完整帧的 30%（通过 Go benchmark/单测验证）；
   4. `HasLive=true` 时 SSE 的 DB 刷新周期由 20s 放宽至 3 分钟且跳过无用 `geofence` 查询；
   5. 客户端普通驾驶 `1.0s`（15 分钟 = 900 点完整落入 1,200 上限），打开全屏 `LiveMapScreen` 时提频至 `0.5s`；SSE 且 MQTT 健康时停止 30s 重复 `/state` 轮询；无 MQTT 部署保持 30s 兜底轮询。
3. **验证与工程约束**：
   1. 服务端 `go vet ./...`、`go test -race -count=1 ./...`、benchmark、`GOOS=linux GOARCH=amd64 go build` 全绿；
   2. 客户端不新增 `.swift` 文件（保持 `Kilowise.xcodeproj` 与 `project.yml` 零漂移），`python3 scripts/check-localizations.py` 通过，核心 Swift 6 模块与测试通过本机 `swiftc` 编译执行验证（本机无 Xcode 模拟器，CI 完整 Xcode 套件标注待 CI 验证）。

## 二、协议契约设计

### 1. 能力声明（`GET /v1`）
`data.capabilities` 新增：
```json
"live_stream": {
  "modes": ["full", "delta"],
  "adaptive": true
}
```

### 2. 流端点扩展（`GET /v1/vehicles/{car_id}/stream`）
新增可选查询参数：
1. `mode`：`full`（默认）| `delta`；非法值返回 RFC 9457 `422`。
2. `adaptive`：`false`（默认）| `true`；非法值返回 `422`。
3. 现有 `min_interval`（`0.1`–`10`，默认 `0.4`）在 `adaptive=true` 时作为行驶态下限。

### 3. 自适应节流与紧急直通规则（`adaptive=true`）
1. **突发聚合窗口**：`40ms`（收到首个有效变更后等待 40ms 合并同一批 MQTT 多字段消息，发送前清空已消费的唤醒信号，消除二次空唤醒）。
2. **分状态节流下限**：
   - `driving`（`state == "driving"` 或 `shift_state` 为 `D`/`R`/`N`）：`min_interval`（普通 `1.0s`，全屏 `0.5s`）；
   - `charging`（`state == "charging"` 或 `charging_state == "Charging"`）：`max(min_interval, 5s)`；
   - 其他停放/休眠态（`online`/`asleep`/`suspended`/`offline` 等）：非紧急遥测（如温度微漂）`max(min_interval, 5s)`，无变化 0 推送，仅 `15s` 心跳。
3. **紧急跳变直通**：以下任一字段变化标记 `urgent`，打断剩余节流等待，仅经 `40ms` 突发聚合后立即推送：
   - `state`、`shift_state`、`charging_state`、`plugged_in`、`locked`、`sentry_mode`、`doors_open`、`windows_open`、`trunk_open`、`frunk_open`、四个单门状态、`charge_port_door_open`、`is_climate_on`、`is_preconditioning`、四轮 `tpms_soft_warning_*`。

### 4. Delta 帧格式（`mode=delta`）
1. **首帧（完整快照）**：
   ```text
   id: 1
   event: state
   data: {"data":{"state":{...}},"meta":{...}}

   ```
2. **后续增量帧（RFC 7396 JSON Merge Patch）**：
   ```text
   id: 2
   event: patch
   data: {"data":{"state":{"driving":{"speed":64,"power":31}}},"meta":{"generated_at":"...","freshness":{...}}}

   ```
   - `data.state` 仅包含较上一已发送帧发生变化的嵌套键；
   - 字段由有值变为未知/撤回时显式输出 `null`（如 `"speed": null`），按 RFC 7396 删除键，客户端解码为 `nil`；
   - `driving.autopilot` 整块变为 `nil` 输出 `"autopilot": null`；非 `nil` 但成员全 `nil` 输出 `"autopilot": {}` 或显式成员 `null`，完整保留二元区分；
   - `meta` 中 `source`、`units`、`live` 仅在变化时包含；
   - 若 `data.state` 与 `meta.{source,units,live}` 均无变化，整帧直接跳过不发送；
   - 客户端检测 `id` 跳号或首帧未到先收 `patch` 时立即触发重连重新获取完整 `event: state`。

## 三、客户端实施计划（`kilowise`）

### 阶段 1：能力声明与 Delta 流解码（`BackendModels.swift`、`KilowiseServerClient.swift`、`LiveStateStream.swift`）
1. `BackendCapabilities.Details` 增加 `liveStream`；`BackendMeta` 增加 `live`（`available` / `connected`）；`StatusDataDTO` 增加 `isLiveSourceAvailable: Bool?`。
2. `KilowiseServerClient` 增加 `LiveStreamSupport` actor 缓存 `/v1` 流能力。
3. `LiveStateStream`：
   - 默认 `minimumInterval = LiveStateStream.standardInterval`（`1.0`），提供 `highFrequencyInterval`（`0.5`）；支持 `mode: Mode` 与 `adaptive: Bool`；
   - `EventFraming` 扩展 `FramedEvent(name, id, data)` 并保留原 `consume(byte:)`/`consume(line:)` 兼容；
   - 实现严格 `Sendable` 的 `JSONValue` + RFC 7396 `applyingMergePatch` + `LiveStateAssembler`（处理 `state`/`patch`、seq 跳号重连、null 撤回与 `autopilot` 边界）。
4. 在 `LiveStateStreamTests.swift`、`LiveStreamEndToEndTests.swift`、`BackendClientTests.swift` 补齐单测与端到端测试。

### 阶段 2：轮询兜底、增量路线、动态频控与重绘减负（`LiveRouteTrail.swift`、`AppEnvironment.swift`、`LiveMapScreen.swift`、`VehicleSwitcherBar.swift`）
1. `LiveRouteTrail` 增加 O(1) 增量追加 `appendLive(_:)`，保持现有 `update(seed:live:)` 语义与全部 `LiveRouteTrailTests` 不变并补测。
2. `AppEnvironment`：
   - 接入 `LiveStreamSupport` 能力探测，`startLiveStream()` 按能力开启 `mode=delta&adaptive=true`；
   - `setLiveMapActive(_:)` 在全屏 `LiveMapScreen` 打开/关闭时切换 `0.5s` / `1.0s`；
   - `startStatusPolling()` 在 `isStreamingLive && isLiveSourceConnected` 时跳过 30s `/state` 轮询；无 MQTT 时自动保留 30s 轮询；
   - `apply(streamed:)` 按关键字段指纹变化防抖调用 `notifications.updateStatusNotifications(...)`，驾驶结束时触发一次 `recomputeFleetStatistics()`；
   - `statusUnits` 赋值前判等；驾驶中常规坐标改走 `liveMapRoute.appendLive`；
   - `VehicleSwitcherItem.items(in:)` 在 `isLive == true` 时不读取 `statusFetchedAt`，消除每帧跨 Tab 顶部栏重绘。
3. `LiveMapScreen` 在 `.onAppear`/`.onDisappear` 通知 `environment.setLiveMapActive(true/false)`。
4. 在 `LiveRouteTrailTests.swift`、`LiveStreamRefreshTests.swift`、`PersistenceAndPollingTests.swift` 补充测试。
