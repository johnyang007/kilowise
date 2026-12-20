状态：已完成（服务端已上线、客户端已发布，达到预期效果） | 更新：2026-12-20 (Agy) | 分支/路径：main @ ~/personal/kilowise（联动 main @ ~/personal/kilowise-server）

## 任务目标
解决洞察足迹地图在多年/高里程场景下的不可控查询、重复通勤挤占点数预算与全屏地图段数过多卡顿问题。

## 已确认决策（2026-12-20 用户确认）
1. **产品范围（选项 1）**：将洞察周期由 `30 天 / 今年 / 全部` 改为 **`30 天 / 今年 / 近一年`**（`30 days` / `This year` / `Past year`），统一封顶最多查近一年（客户端 365 天，服务端硬限 366 天）。
2. **技术方案（方案 A，全链路闭环）**：按 **1 年最多 10 万公里**（含高频重复通勤 ~6,500 趟与长途自驾游 ~500 趟两种极端场景）设计：
   - 服务端：366 天窗口硬上限 + 可选空间路段去重（`dedupe=true`，~39 m 格网 + 4 向方向桶 + 最多保留 2 层以维持“常走路更亮”）+ 按已完成行程（`end_date IS NOT NULL`）增量分块缓存 + 结果短缓存；零 Protobuf 线格式改动。
   - 客户端：`InsightsPeriod` 替换 `.all` → `.pastYear`（6 语种同步更新）；三档足迹统一 `every=15&max_points=24000&dedupe=true` 以共享服务端行程缓存；`TrackRecord` 增加 `windowStart` 实现跨天滚窗刷新与旧“全部”数据自动淘汰；全屏地图改为 `MKMapView` + `MKMultiPolyline` 单层渲染隔离抽屉/选中态重绘；预览卡消除双倍 `UIBezierPath` 投影并加轻量位图缓存。

## 设计与计划产物
1. 端到端 Spec 与客户端计划：[2026-12-20-footprint-past-year-optimization-design.md](../superpowers/specs/2026-12-20-footprint-past-year-optimization-design.md)
2. 服务端 TDD 实施计划：`~/personal/kilowise-server/docs/superpowers/plans/2026-12-20-footprint-past-year-optimization.md`

## 当前进度与基线
- 开始实施前的两仓基线：
  - `kilowise`：`main @ 47e32b3`
  - `kilowise-server`：`main @ 706c19f`
- 服务端与客户端实施阶段：
  - [x] 服务端阶段 1：时间窗口 366 天硬上限 + `dedupe` 参数 + `fitToBudget` 兜底硬上限
  - [x] 服务端阶段 2：空间路段去重（`internal/geo/dedupe.go`）+ 6,500 趟通勤 / 500 趟自驾基准测试
  - [x] 服务端阶段 3：已完成行程增量分块缓存（`internal/app/track_cache.go`）+ 结果短缓存 + 服务端文档更新
  - [x] 客户端阶段 1：`InsightsPeriod.pastYear` + 6 语种本地化 + `every=15&dedupe=true` + `TrackRecord.windowStart` 滚窗失效
  - [x] 客户端阶段 2：`FootprintMapCanvas` 迁 `MKMapView` + `MKMultiPolyline` + `RoutePicture` 单次投影与预览卡缓存

## 环境与工程限制（接续须知）
1. **本机工具链**：Go `1.27.3` 可直接跑完整 `go vet` / `go test -race` / benchmark / `GOOS=linux GOARCH=amd64 go build`；本机仅装 CommandLineTools 无完整 Xcode，iOS 端不能跑 `xcodebuild test`，必须用 `python3 scripts/check-localizations.py` 验证 6 语种完整性，并通过 `swiftc` 或静态核查验证纯 Swift 逻辑，最终完整 iOS 单测与真机手势/渲染需标注待 Xcode / CI 验证。
2. **客户端文件约束**：不要新增 `.swift` 文件，避免 `Kilowise.xcodeproj` 与 `project.yml` 漂移（`xcodegen` 本机未安装）。
3. **部署与推送**：实现中按阶段本地提交，经用户授权推送两仓 `main` 并执行 GitHub Actions 打包测试，随后经用户单独授权完成服务端生产上线与客户端发布。
4. **已知非本次范围事项**：`FleetHistorySync` 本地翻页上限为 `60 × 100 = 6,000` 趟行程，1 年 10 万公里极短途高频场景可能逼近此上限，不与本次耦合，必要时后续另立任务。

## 实施记录
- 4943060 完成窗口和硬预算。先复现未传日期直查、非法参数返回 200、15,000 个短段超限，修复后 go vet 和全量 race 测试通过。
- a17966c 合成 6,550 趟混合场景段数 6,550 → 52、23,318 点、容差 0.00128 → 0.00032。Go 1.27.3 arm64 去重耗时通勤 9.09 ms、长途 24.11 ms，长途保留 500 段。加入近似平移副本快速判别与 600 万采样步保护，超出后保留后续边交给预算裁剪。
- 757d706 完成分块、缓存、文档和手动 Actions。仅完整且已缓存行程保证零 positions 查询，边界和进行中行程精查。结果缓存按精确起止时间与完整行程清单匹配。模拟 6500 趟 readTrack 冷 5.73 ms、热 27.5 µs，不含真实 DB 和网络。go vet、race、Linux amd64 静态构建通过。PostgreSQL 专项由 Actions 验证。
- 74ea800 切换三档周期和六语种，复用后台、按需请求及滚窗检查。纯 Swift 验证闰日、年末和夏令时，663 条六语种零问题，语法解析通过。
- d173484 完成 MKMultiPolyline、标注增量更新、单次投影与预览缓存。补充预览缓存键、5,000 段 overlay 数与复用测试。本地语法、本地化检查通过。

## GitHub Actions 验收（2026-12-20，上海时间）

1. iOS 代码 `b53bc1d` 的 [IPA 打包](https://github.com/johnyang007/kilowise/actions/runs/50563115856)通过，[Kilowise 1.0.19 IPA](https://github.com/johnyang007/kilowise/actions/runs/50563115856/artifacts/17340625279) 使用现有工作流的 ad-hoc 签名。
2. [iOS 测试](https://github.com/johnyang007/kilowise/actions/runs/50563121241)通过。单元 602 项通过、5 项真实服务兼容测试因未配置凭据跳过。iPhone UI 58 项通过、3 项截图用例跳过。iPad UI 6 项通过。工程一致性和本地化通过。新周期、跨天、离线、5,000 段 overlay 复用与足迹交互用例均通过。
3. 服务端首轮 500 趟长途去重 117.18 ms 超过 100 ms 目标。`18a6c02` 复用相邻网格块并批量分配，单次分配次数从 155,925 降至 3,670。[Linux amd64 复测](https://github.com/johnyang007/kilowise-server/actions/runs/50563620473)通勤 39.16 ms、长途 51.51 ms，分别输出 2 段和 500 段。模拟 readTrack 冷 26.47 ms、热 0.104 ms。go vet、race、临时表 PostgreSQL 轨迹 SQL 对照、[Linux amd64 构建](https://github.com/johnyang007/kilowise-server/actions/runs/50563620473/artifacts/17340610982)通过。
4. CI 未执行部署。合成基准不代表真实车库端到端时延。未运行需要完整 TeslaMate 数据集的 TestDatabaseIntegration。

## 生产上线、首页足迹卡片恢复与发布归档（2026-12-20，上海时间）

1. 服务端 `18a6c024` 经用户单独授权后完成 SIT 验证与生产上线，通过两车状态、实时流、列表、汇总、详情、GCJ-02、三档足迹、366 天边界及 422 负例只读验收，回读健康状态正常、无报错（服务器具体路径与回退记录仅存本地与服务器运维文档，不入公开仓库）。
2. 首页足迹卡片久置缺底图修复 `ea3fa78`（前台恢复与刷新补绘、失败延时重试、过滤近白底图）已合入 `main`。[打包 #20](https://github.com/johnyang007/kilowise/actions/runs/50569460572)（Kilowise 1.0.20 IPA）与 [测试 #14](https://github.com/johnyang007/kilowise/actions/runs/50569466683)（工程一致性、本地化、单元 604、iPhone UI 58、iPad UI 6）均零失败通过。
3. 用户确认已发布并达到预期效果，任务完成归档。
