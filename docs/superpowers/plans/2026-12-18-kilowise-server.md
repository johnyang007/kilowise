# 实施计划：kilowise-server 与行程详情抽样/批量接口

设计见 `docs/superpowers/specs/2026-12-18-drive-detail-api-design.md`。实现在当前会话内直接完成，按 TDD 写测试、频繁提交。所有服务器生产操作逐步向用户确认。

## 第一阶段：后端仓库（`~/personal/kilowise-server`，私有仓库 `johnyang007/kilowise-server`）

1. **起步提交**：复制上游 `67e1c74` 的文件树（不带上游 git 历史）。改名：包 `tessalytics_backend` → `kilowise_server`，命令行、服务名、Docker 用户、README 都换掉；删除上游 logo、`TRADEMARK.md` 和发往上游镜像仓库的工作流；加 `NOTICE` 写明出处、基线提交和 AGPL。依赖版本用线上容器的 `pip freeze` 固定成 `constraints.txt`，让新镜像的运行时与线上一致；pytest 配置补上 `asyncio_default_fixture_loop_scope`。验收：206 条上游测试全绿，ruff 通过，全仓库搜不到 `tessalytics`（`NOTICE` 除外）。提交身份 ken / 126 邮箱。
2. **GCJ-02 提交**：并入 `map_coordinates.py` 和对 `history`/`vehicles`/`track` 的改动，开关改名为 `KILOWISE_GCJ02`；把 `test_map.py` 改写成 pytest 用例（开关开、关两种情况）。`verify_map.py` 放进 `tools/`。
3. **抽样算法**（纯函数 `kilowise_server/sampling.py`）：先写测试，覆盖起点终点、停车和起步、60 秒窗口极值、电量变化、DP 拐点、`rate` 边界，输出保持时间顺序、不重复；再实现。
4. **单条接口 `detail=full|sampled` 与 `rate`**：不传参数时的输出与改动前逐字节一致（快照测试）；`meta.detail` 记录模式和点数。
5. **批量接口 `GET /v1/vehicles/{car}/drives/details`**：最多 20 个 id，两条 SQL，保持顺序，`meta.missing`；测试覆盖顺序、缺失、超限报 422、跨车辆 id 不泄漏。
6. **能力声明**：`/v1` 的服务名改为 `Kilowise Server`，`capabilities.drive_detail` 写明支持的模式和批量上限。
7. **镜像**：本机 `docker buildx --platform linux/amd64` 构建，标签 `<commit前8位>-<YYYYMMDD>`，在本机容器里跑一遍测试和冒烟检查。
8. **推送**：创建私有仓库并推送 main。

## 第二阶段：部署（每一步先找用户确认）

1. 用 `docker save | ssh docker load` 把镜像传到服务器，不经镜像仓库。
2. 先起一个临时容器 `tm-read-next`：同一个数据库只读账号、同一个网络，不挂 Caddy 路由。在服务器上对比新旧两个容器：不带新参数时输出一致，抽样版和批量接口正常，纠偏结果与 `verify_map.py` 一致。
3. 切换：备份 `/teslamate/compose.yaml`，换成新镜像，去掉 4 个挂载文件，开关改名；只重建 `tm-read-gcj`，回读容器状态和健康检查，实测 `/v1`、行程详情和实时推送流。
4. 更新服务器上的 `/teslamate/README.md`（回退步骤：把旧 compose 写回）和 `~/.claude/references/infra/external.md` 里的一行描述。

## 第三阶段：App（Kilowise 仓库）

1. 客户端：读 `capabilities.drive_detail`；新增 `drive(…, detail:)` 和 `drives(ids:detail:)`。后端没声明时回到现在的完整接口。
2. 缓存：`DetailCacheRecord` 记下是抽样版还是完整版（新加可选字段，旧数据视为完整版），完整版不会被抽样版覆盖。
3. 详情页先用抽样版；打开全屏地图时后台取完整版，取到后替换路线并升级缓存。
4. 同步后预取和列表缩略图改走批量接口加抽样版，每批 10 条。
5. 详情页在数据回来前，先用列表记录里的数字把指标卡片显示出来。
6. 本机全量单测和 UI 测试类型检查通过后提交；推送和打包等用户指示。

## 收尾

- 记忆：新增 kilowise-server 项目记忆，更新 backend-server 记忆。
- 过程跟踪写在 `docs/superpowers/plans/` 的本文件里，完成后压缩成一行结论。

## 进度（2026-12-18）

- 第一阶段完成。仓库 `johnyang007/kilowise-server`（私有）已推送，6 个提交，后端 263 条测试全绿、ruff 通过。镜像 `kilowise-server:179db294-20261218`（60.9 MB）在本机。与计划的差异：
  - pytest 加 `-p no:anyio`：固定版本的 anyio 插件与 pytest 9.2 不兼容，测试用的是 pytest-asyncio。
  - 上游 206 条测试中去掉了 3 个参数化的“同级目录 web 包”用例（该查找逻辑已删除），另加 1 条。
  - 基础镜像按 digest 固定。
  - 抽样在线上最近 12 条最长行程上实测保留 13.8%–15.1% 的点（验收线 15%，最长一条 5092 点为 14.7%），耗时不到 20 ms。
  - 批量接口的 SQL 只在假数据库上测过，第二阶段临时容器里要对真库验证。
- 第三阶段完成，已推送并打出 IPA 1.0.4（GitHub run 50262907984）。与计划的差异：
  - 预取改为每次 20 条、一次批量请求（批量上限 20），不是每批 10 条。
  - 列表缩略图仍逐条请求，但改为抽样版（压缩后约十几 KB）；做跨行合并需要额外的调度层，收益不大。
  - 全屏地图拿到完整版后用约 1 米的容差简化路线（详情页内仍是约 9 米），否则完整版和抽样版画出来几乎一样。
  - 爬升/下降改用服务端按全部点算出的 `ascent`/`descent`，避免抽样影响数字；旧缓存没有这两项时仍按采样点计算。
- 第二阶段完成。按用户要求改为停旧容器→起新容器→测试通过即服务，不起临时容器；旧 `tm-read-gcj` 停止保留，回退步骤写在服务器 `/teslamate/README.md`。
  - 配对码一并改为 `kilowise://pair`；App 同时接受 kilowise 与 tessalytics，方便回退到上游后端时仍能扫码。
  - 首版（d17b630e）上线后 6 个接口哈希与旧服务一致，纠偏脚本通过。实测抽样只把体积从 73 KB 降到 21 KB，服务端耗时几乎不变（约 120 ms，瓶颈在逐行转字典，数据库只占 6 ms）。
  - 追加 6e976d97：先在原始行上抽样，只转换被选中的行，抽样前先按 5 米半径预过滤。上线后 drive 26 的两个哈希仍一致（列表哈希变化来自基线后新增的 29–32 号行程，该提交未改列表代码）。
  - 验收：抽样耗时 120 → 约 70 ms（降约 42%，达标）。默认 10% 抽样压缩后 21 KB，未达 ≤15 KB 目标；`rate=0.05` 为 15 KB。12 条批量采样 194 KB、0.9 s（部署前 10 条 1.42 s），保留比例 14.6%。
  - 用户选定默认采样率降到 5%（5cbcf60e 上线）：drive 26 默认抽样 15 KB、505 点，达标；12 条批量 136 KB、0.84 s。App 不传 rate，无需改动。
